/*
 * This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
 * distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */
module gx.tilix.agents.groupdialog;

import std.algorithm;
import std.array;
import std.conv;
import std.string;
import std.traits : EnumMembers;

import gtk.Box;
import gtk.Button;
import gtk.CheckButton;
import gtk.ComboBoxText;
import gtk.Dialog;
import gtk.Entry;
import gtk.FileChooserDialog;
import gtk.Frame;
import gtk.Label;
import gtk.ScrolledWindow;
import gtk.Widget;
import gtk.Window;

import gx.gtk.dialog;
import gx.gtk.resource;
import gx.gtk.util;
import gx.i18n.l10n;

import gx.tilix.agents.group;
import gx.tilix.agents.role;
import gx.tilix.constants;
import gx.tilix.debuglog;

private immutable string[] MODELS = [MODEL_OPUS, MODEL_SONNET, "opus", "sonnet", "fable"];

private immutable string[] TEMPLATE_FILES = [
    "mechanical-mechatronic-engineering-core", "mechanical-mechatronic-engineering",
    "scientific-veterinary-review-core", "scientific-veterinary-review",
    "software-dev-team-core", "software-dev-team"
];

/// The ready-made groups that ship inside the app, sorted by name
AgentGroup[] loadTemplates() {
    import std.json : parseJSON;
    AgentGroup[] result;
    foreach (file; TEMPLATE_FILES) {
        try {
            result ~= parseGroup(parseJSON(getResource(APPLICATION_RESOURCE_ROOT ~ "/agent-templates/" ~ file ~ ".json").chompPrefix("\uFEFF")));
        } catch (Exception e) {
            logWarning("Agent group template " ~ file ~ " could not be read: " ~ e.msg);
        }
    }
    result.sort!((a, b) => icmp(a.name, b.name) < 0);
    return result;
}

/// One agent's card: name, role, model, folder, system prompt, first message and auto-compact
private class AgentCard : Frame {
private:
    AgentLaunchSpec original;
    Entry eName, eFolder, ePrompt, eFirst;
    ComboBoxText cbRole, cbModel;
    CheckButton cbCompact, cbMobile;

    static Entry entry(string text, string tooltip) {
        Entry e = new Entry();
        // An entry holds one line, so line breaks in a prompt are shown as spaces
        e.setText(text.length > 0 ? text.replace("\n", " ") : "");
        e.setTooltipText(tooltip);
        e.setHexpand(true);
        return e;
    }

    static Box labelled(string text, Widget[] widgets...) {
        Box row = new Box(Orientation.HORIZONTAL, 6);
        Label label = new Label(text);
        label.setXalign(0);
        label.setSizeRequest(100, -1);
        row.add(label);
        foreach (widget; widgets) row.add(widget);
        return row;
    }

    /// The typed text, or the untouched original when only its line breaks were flattened
    static string value(Entry e, string was) {
        string text = e.getText();
        return text == was.replace("\n", " ") ? was : text;
    }

public:
    this(Window owner, AgentLaunchSpec spec, void delegate(AgentCard) onRemove) {
        super(cast(string) null);
        original = spec;
        eName = entry(spec.name, _("Session name (claude -n)"));
        cbRole = new ComboBoxText(false);
        foreach (kind; EnumMembers!AgentRoleKind) {
            if (kind != AgentRoleKind.UNKNOWN) cbRole.append(kind, kind);
        }
        cbRole.setActiveId(spec.role);
        cbRole.setTooltipText(_("Role: sets the badge colour"));
        cbModel = new ComboBoxText(true);
        foreach (model; MODELS) cbModel.appendText(model);
        (cast(Entry) cbModel.getChild()).setText(spec.model.length > 0 ? spec.model : "");
        cbModel.setTooltipText(_("claude --model: a full model name, or an alias (opus, sonnet, fable) for the latest version"));
        Button btnRemove = new Button("window-close-symbolic", IconSize.MENU);
        btnRemove.setTooltipText(_("Remove this agent"));
        btnRemove.addOnClicked(delegate(Button) { onRemove(this); });
        Box top = new Box(Orientation.HORIZONTAL, 6);
        foreach (Widget widget; [cast(Widget) eName, cbRole, cbModel, btnRemove]) top.add(widget);

        eFolder = entry(spec.folder, _("Working folder (empty = your home folder)"));
        Button btnBrowse = new Button("…");
        btnBrowse.setTooltipText(_("Choose a folder"));
        btnBrowse.addOnClicked(delegate(Button) {
            FileChooserDialog dialog = new FileChooserDialog(_("Working folder for this agent"), owner, FileChooserAction.SELECT_FOLDER,
                [_("Cancel"), _("Select")], [ResponseType.CANCEL, ResponseType.OK]);
            scope (exit) dialog.destroy();
            if (eFolder.getText().length > 0) dialog.setCurrentFolder(eFolder.getText());
            if (dialog.run() == ResponseType.OK) eFolder.setText(dialog.getFilename());
        });
        ePrompt = entry(spec.prompt, _("Role prompt, appended to Claude's system prompt"));
        eFirst = entry(spec.firstMessage, _("Optional first message; empty leaves the agent waiting"));
        cbCompact = new CheckButton(_("Auto-compact when the agent asks"));
        cbCompact.setActive(spec.autoCompact);
        cbCompact.setTooltipText(_("When the agent runs 'lintilix compact', LinTilix types /compact once the agent has been idle for 5 s (at most once per 10 minutes)"));

        Box rows = new Box(Orientation.VERTICAL, 6);
        setAllMargins(rows, 10);
        rows.add(top);
        rows.add(labelled(_("Folder"), eFolder, btnBrowse));
        rows.add(labelled(_("Role prompt"), ePrompt));
        rows.add(labelled(_("First message"), eFirst));
        cbMobile = new CheckButton(_("Claude mobile"));
        cbMobile.setActive(spec.mobile);
        cbMobile.setTooltipText(_("Starts with Remote Control on (claude --remote-control), so you can follow and answer this agent in the Claude mobile app or on claude.ai/code"));
        Box options = new Box(Orientation.HORIZONTAL, 18);
        options.add(cbCompact);
        options.add(cbMobile);
        rows.add(options);
        add(rows);
    }

    AgentLaunchSpec spec() {
        string role = cbRole.getActiveId();
        return AgentLaunchSpec(eName.getText(), role.length > 0 ? role : cast(string) AgentRoleKind.BUILDER,
            cbModel.getActiveText().strip(), eFolder.getText().strip(), value(ePrompt, original.prompt),
            value(eFirst, original.firstMessage), cbCompact.getActive(), cbMobile.getActive());
    }
}

/**
 * Puts together a group of Claude Code agents, from a saved group or a ready-made template.
 */
class AgentGroupDialog : Dialog {

private:
    enum RESPONSE_SAVE = 1;
    enum RESPONSE_DELETE = 2;

    AgentGroup[] saved;
    AgentGroup[] templates;
    string groupID;
    bool loading;
    AgentCard[] cards;

    ComboBoxText cbSaved, cbTemplates;
    Entry eName, eFallback;
    CheckButton cbWorktrees;
    Box bCards;

    void createUI() {
        Label intro = new Label(_("One tile per agent, all started together in a new tab. Each runs claude -n NAME --model MODEL --append-system-prompt ROLE in its folder."));
        intro.setLineWrap(true);
        intro.setXalign(0);

        cbSaved = new ComboBoxText(false);
        cbSaved.setTooltipText(_("Your saved groups. Pick one to load it, then Open."));
        cbSaved.addOnChanged(delegate(ComboBoxText) {
            int index = cbSaved.getActive();
            if (!loading && index > 0) load(saved[index - 1]);
        });
        cbTemplates = new ComboBoxText(false);
        cbTemplates.setTooltipText(_("Start from a ready-made team. Edit it, then Open or Save."));
        cbTemplates.appendText(_("Templates…"));
        foreach (group; templates) cbTemplates.appendText(group.name);
        cbTemplates.setActive(0);
        cbTemplates.addOnChanged(delegate(ComboBoxText) {
            int index = cbTemplates.getActive();
            if (loading || index <= 0) return;
            load(templates[index - 1]);
            loading = true;
            cbTemplates.setActive(0);
            cbSaved.setActive(0);
            loading = false;
        });
        eName = new Entry();
        eName.setHexpand(true);
        eName.setPlaceholderText(_("Group name"));
        eName.setTooltipText(_("Group name (also the tab title)"));
        eFallback = new Entry();
        eFallback.setWidthChars(10);
        eFallback.setTooltipText(_("Optional --fallback-model, used if a model is overloaded (e.g. sonnet)"));
        Box top = new Box(Orientation.HORIZONTAL, 6);
        foreach (Widget widget; [cast(Widget) cbSaved, cbTemplates, eName, new Label(_("Fallback model")), eFallback]) top.add(widget);

        bCards = new Box(Orientation.VERTICAL, 8);
        ScrolledWindow sw = new ScrolledWindow(bCards);
        sw.setPolicy(PolicyType.AUTOMATIC, PolicyType.AUTOMATIC);
        sw.setVexpand(true);

        Button btnAdd = new Button(_("+ Add agent"));
        btnAdd.addOnClicked(delegate(Button) {
            addCard(AgentLaunchSpec("builder"));
        });
        cbWorktrees = new CheckButton(_("Separate git worktree per agent"));
        cbWorktrees.setTooltipText(_("Folders that are git repositories get a worktree and branch agent/NAME so agents never share a checkout"));
        Box bottom = new Box(Orientation.HORIZONTAL, 12);
        bottom.add(btnAdd);
        bottom.add(cbWorktrees);

        Box content = getContentArea();
        content.setSpacing(10);
        setAllMargins(content, 12);
        foreach (Widget widget; [cast(Widget) intro, top, sw, bottom]) content.add(widget);
        setDefaultSize(860, 640);
    }

    void refreshSaved(string selectID = null) {
        saved = loadGroups(groupStorePath);
        loading = true;
        cbSaved.removeAll();
        cbSaved.appendText(_("Saved groups…"));
        foreach (group; saved) cbSaved.appendText(group.name);
        cbSaved.setActive(to!int(saved.countUntil!(g => g.id == selectID) + 1));
        loading = false;
    }

    void load(AgentGroup group) {
        groupID = group.id;
        eName.setText(group.name.length > 0 ? group.name : "");
        eFallback.setText(group.fallbackModel.length > 0 ? group.fallbackModel : "");
        cbWorktrees.setActive(group.useWorktrees);
        foreach (card; cards) card.destroy();
        cards = [];
        foreach (spec; group.agents) addCard(spec);
    }

    void addCard(AgentLaunchSpec spec) {
        AgentCard card = new AgentCard(this, spec, delegate(AgentCard remove) {
            cards = cards.filter!(c => c !is remove).array;
            remove.destroy();
        });
        cards ~= card;
        bCards.add(card);
        card.showAll();
    }

    AgentGroup collect() {
        return AgentGroup(groupID, eName.getText().strip(), eFallback.getText().strip(), cbWorktrees.getActive(),
            cards.map!(c => c.spec()).array);
    }

    /// Returns false, after telling the user why, when the group cannot be saved
    bool save(AgentGroup group) {
        string problem;
        if (group.name.length == 0) problem = _("Group name is required.");
        else if (group.agents.length == 0) problem = _("Add at least one agent.");
        else {
            try {
                saveGroup(groupStorePath, group);
                refreshSaved(group.id);
                return true;
            } catch (Exception e) {
                problem = e.msg;
            }
        }
        showErrorDialog(this, problem, _("Could not save the group"));
        return false;
    }

public:
    /// Throws: when the saved groups cannot be read
    this(Window parent) {
        saved = loadGroups(groupStorePath);
        templates = loadTemplates();
        super(_("Open Claude Dev Group"), parent, GtkDialogFlags.MODAL | GtkDialogFlags.USE_HEADER_BAR,
            [_("Delete Group"), _("Save Group"), _("Cancel"), _("Open Group")],
            [cast(GtkResponseType) RESPONSE_DELETE, cast(GtkResponseType) RESPONSE_SAVE, GtkResponseType.CANCEL, GtkResponseType.OK]);
        setDefaultResponse(GtkResponseType.OK);
        createUI();
        refreshSaved();
        load(defaultGroup());
        showAll();
    }

    /// Runs the window. Returns true and fills in the group when it should be opened.
    bool choose(out AgentGroup group) {
        while (true) {
            int response = run();
            if (response == RESPONSE_SAVE) {
                save(collect());
            } else if (response == RESPONSE_DELETE) {
                try {
                    deleteGroup(groupStorePath, groupID);
                    refreshSaved();
                    load(defaultGroup());
                } catch (Exception e) {
                    showErrorDialog(this, e.msg, _("Could not delete the group"));
                }
            } else if (response == GtkResponseType.OK) {
                group = collect();
                if (save(group)) return true;
            } else {
                return false;
            }
        }
    }
}
