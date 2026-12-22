/*
 * This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
 * distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */
module gx.tilix.ssh.configdialog;

import std.algorithm;
import std.array;
import std.conv;
import std.path;
import std.string;

import gtk.Box;
import gtk.Button;
import gtk.ComboBoxText;
import gtk.Dialog;
import gtk.Entry;
import gtk.Grid;
import gtk.Label;
import gtk.ListBox;
import gtk.ListBoxRow;
import gtk.MessageDialog;
import gtk.ScrolledWindow;
import gtk.TextView;
import gtk.Widget;
import gtk.Window;

import gx.gtk.dialog;
import gx.gtk.util;
import gx.i18n.l10n;

import gx.tilix.ssh.config;

/**
 * Edits the hosts in the user's SSH config and the files it includes.
 */
class SshConfigDialog : Dialog {

private:
    enum RESPONSE_SAVE = 1;
    enum RESPONSE_RELOAD = 2;

    SshConfigDocument document;
    SshConfigSection selected;
    SshConfigSection[] rows;
    string[] files;
    bool loading = false;

    ComboBoxText cbFile;
    ListBox lbHosts;
    Grid form;
    Entry eAlias, eHostName, eUser, ePort, eProxyJump, eAliveInterval, eAliveCount;
    TextView tvIdentity, tvAdvanced;
    Label lblStatus;

    ScrolledWindow scrolled(Widget child, int width, int height) {
        ScrolledWindow sw = new ScrolledWindow(child);
        sw.setShadowType(ShadowType.ETCHED_IN);
        sw.setPolicy(PolicyType.AUTOMATIC, PolicyType.AUTOMATIC);
        sw.setSizeRequest(width, height);
        return sw;
    }

    void addField(int row, string text, Widget field) {
        Label label = new Label(text);
        label.setHalign(GtkAlign.END);
        label.setValign(cast(Entry) field is null ? GtkAlign.START : GtkAlign.CENTER);
        form.attach(label, 0, row, 1, 1);
        field.setHexpand(true);
        form.attach(field, 1, row, 1, 1);
    }

    void createUI() {
        cbFile = new ComboBoxText(false);
        foreach (file; files) cbFile.appendText(file);
        cbFile.setActive(0);
        cbFile.addOnChanged(delegate(ComboBox) {
            if (loading) return;
            if (!leaveDocument()) {
                loading = true;
                cbFile.setActive(to!int(files.countUntil(document.path)));
                loading = false;
                return;
            }
            load(files[cbFile.getActive()]);
        });

        Box left = new Box(Orientation.VERTICAL, 6);
        lbHosts = new ListBox();
        lbHosts.addOnRowSelected(delegate(ListBoxRow row, ListBox) {
            if (loading) return;
            SshConfigSection target = row is null ? null : rows[row.getIndex()];
            if (target is selected) return;
            // Keep the current host selected when its fields are not valid
            if (applyEditor()) showHost(target);
            loadList();
        });
        ScrolledWindow sw = scrolled(lbHosts, 200, 380);
        sw.setVexpand(true);
        left.add(sw);
        Box buttons = new Box(Orientation.HORIZONTAL, 6);
        Button btnAdd = new Button(_("Add Host"));
        btnAdd.addOnClicked(delegate(Button) { addHost(); });
        buttons.add(btnAdd);
        Button btnDelete = new Button(_("Delete"));
        btnDelete.addOnClicked(delegate(Button) { deleteHost(); });
        buttons.add(btnDelete);
        left.add(buttons);

        form = new Grid();
        form.setColumnSpacing(12);
        form.setRowSpacing(6);
        form.setHexpand(true);
        eAlias = new Entry();
        eHostName = new Entry();
        eUser = new Entry();
        ePort = new Entry();
        eProxyJump = new Entry();
        eProxyJump.setPlaceholderText(_("Comma separated, first jump first"));
        eAliveInterval = new Entry();
        eAliveCount = new Entry();
        tvIdentity = new TextView();
        tvAdvanced = new TextView();
        tvAdvanced.setMonospace(true);
        addField(0, _("Alias"), eAlias);
        addField(1, _("Host name"), eHostName);
        addField(2, _("User"), eUser);
        addField(3, _("Port"), ePort);
        addField(4, _("Identity files"), scrolled(tvIdentity, 340, 60));
        addField(5, _("Jump hosts"), eProxyJump);
        addField(6, _("Keepalive interval (s)"), eAliveInterval);
        addField(7, _("Keepalive count"), eAliveCount);
        addField(8, _("Other settings"), scrolled(tvAdvanced, 340, 110));

        Box columns = new Box(Orientation.HORIZONTAL, 12);
        columns.add(left);
        columns.add(form);
        lblStatus = new Label("");
        lblStatus.setHalign(GtkAlign.START);

        Box content = getContentArea();
        setAllMargins(content, 12);
        content.setSpacing(12);
        content.add(cbFile);
        content.add(columns);
        content.add(lblStatus);
    }

    void load(string path) {
        try {
            document = SshConfigDocument.load(path);
        } catch (Exception e) {
            // Never edit a file that could not be read, it would be overwritten
            showErrorDialog(this, e.msg, _("Could not read the SSH config"));
            if (document is null) document = new SshConfigDocument(path, "");
            loading = true;
            cbFile.setActive(to!int(files.countUntil(document.path)));
            loading = false;
            return;
        }
        lblStatus.setText("");
        SshConfigSection[] hosts = document.hosts;
        showHost(hosts.length > 0 ? hosts[0] : null);
        loadList();
    }

    void loadList() {
        loading = true;
        rows = document.hosts;
        lbHosts.removeAll();
        foreach (section; rows) {
            Label label = new Label(section.displayName, false);
            label.setHalign(GtkAlign.START);
            setAllMargins(label, 6);
            lbHosts.add(label);
        }
        lbHosts.showAll();
        ptrdiff_t index = rows.countUntil!(s => s is selected);
        if (index >= 0) lbHosts.selectRow(lbHosts.getRowAtIndex(to!int(index)));
        loading = false;
    }

    void showHost(SshConfigSection section) {
        selected = section;
        SshHostEdit edit;
        if (section !is null) edit = readHost(section);
        eAlias.setText(edit.aliases);
        eHostName.setText(edit.hostName);
        eUser.setText(edit.user);
        ePort.setText(edit.port);
        eProxyJump.setText(edit.proxyJump);
        eAliveInterval.setText(edit.aliveInterval);
        eAliveCount.setText(edit.aliveCountMax);
        tvIdentity.getBuffer().setText(edit.identityFiles.length > 0 ? edit.identityFiles.join("\n") : "");
        tvAdvanced.getBuffer().setText(edit.advanced.length > 0 ? edit.advanced : "");
        form.setSensitive(section !is null);
    }

    /// Moves the fields into the document. Returns false, after telling the user why, when they are not valid.
    bool applyEditor() {
        if (selected is null) return true;
        SshHostEdit edit = SshHostEdit(eAlias.getText(), eHostName.getText(), eUser.getText(), ePort.getText(),
            tvIdentity.getBuffer().getText().splitLines(), eProxyJump.getText(), eAliveInterval.getText(),
            eAliveCount.getText(), tvAdvanced.getBuffer().getText());
        string[] errors = document.validate(selected, edit);
        if (errors.length > 0) {
            showErrorDialog(this, errors.join("\n"), _("Check the host settings"));
            return false;
        }
        applyHost(selected, edit);
        return true;
    }

    void addHost() {
        if (!applyEditor()) return;
        string name = "new-host";
        for (int i = 2; document.sections.any!(s => s.aliases.canFind(name)); i++) name = "new-host-" ~ to!string(i);
        showHost(document.addHost(name));
        loadList();
        eAlias.grabFocus();
    }

    void deleteHost() {
        if (selected is null || !confirm(format(_("Delete host '%s'?"), selected.displayName))) return;
        document.removeHost(selected);
        SshConfigSection[] hosts = document.hosts;
        showHost(hosts.length > 0 ? hosts[0] : null);
        loadList();
    }

    bool save() {
        if (!applyEditor()) return false;
        try {
            document.save();
        } catch (Exception e) {
            showErrorDialog(this, e.msg, _("Could not save the SSH config"));
            return false;
        }
        lblStatus.setText(_("Saved. The previous version is kept beside it with the ending .bak"));
        loadList();
        return true;
    }

    /// True when the document can be left: nothing changed, or the user agrees to lose the changes.
    bool leaveDocument() {
        SshConfigSection section = selected;
        bool changed = document.isChanged;
        if (!changed && section !is null) {
            // Compare the fields too, they may not have been applied yet
            SshHostEdit edit = readHost(section);
            changed = [eAlias.getText(), eHostName.getText(), eUser.getText(), ePort.getText(), eProxyJump.getText(),
                eAliveInterval.getText(), eAliveCount.getText(), tvIdentity.getBuffer().getText(), tvAdvanced.getBuffer().getText()]
                != [edit.aliases, edit.hostName, edit.user, edit.port, edit.proxyJump,
                edit.aliveInterval, edit.aliveCountMax, edit.identityFiles.join("\n"), edit.advanced];
        }
        return !changed || confirm(_("Discard the unsaved SSH config changes?"));
    }

    bool confirm(string message) {
        MessageDialog dialog = new MessageDialog(this, GtkDialogFlags.MODAL, GtkMessageType.QUESTION, GtkButtonsType.YES_NO, "%s", message);
        scope (exit) dialog.destroy();
        return dialog.run() == GtkResponseType.YES;
    }

public:
    this(Window parent) {
        super(_("SSH Config"), parent, GtkDialogFlags.MODAL | GtkDialogFlags.USE_HEADER_BAR,
            [_("Close"), _("Reload"), _("Save")],
            [GtkResponseType.CLOSE, cast(GtkResponseType) RESPONSE_RELOAD, cast(GtkResponseType) RESPONSE_SAVE]);
        files = listSshConfigFiles(userSshConfigPath, dirName(userSshConfigPath));
        createUI();
        load(files[0]);
        showAll();
    }

    /// Whether anything was saved while the window was open
    bool saved;

    void edit() {
        while (true) {
            int response = run();
            if (response == RESPONSE_SAVE) {
                if (save()) saved = true;
            } else if (response == RESPONSE_RELOAD) {
                if (leaveDocument()) load(document.path);
            } else if (leaveDocument()) {
                return;
            }
        }
    }
}
