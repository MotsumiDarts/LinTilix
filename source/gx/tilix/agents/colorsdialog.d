/*
 * This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
 * distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */
module gx.tilix.agents.colorsdialog;

import std.array;
import std.string;
import std.traits : EnumMembers;

import gdk.RGBA;

import gtk.ColorButton;
import gtk.Dialog;
import gtk.EditableIF;
import gtk.Entry;
import gtk.Grid;
import gtk.Label;
import gtk.Window;

import gx.gtk.color;
import gx.gtk.dialog;
import gx.gtk.util;
import gx.i18n.l10n;

import gx.tilix.agents.role;

/// Edits the badge colour of each agent role
class AgentColorsDialog : Dialog {

private:
    enum RESPONSE_DEFAULTS = 1;

    Entry[AgentRoleKind] entries;

    static string labelFor(AgentRoleKind kind) {
        if (kind == AgentRoleKind.UNKNOWN) return _("No role set");
        if (kind == AgentRoleKind.QA || kind == AgentRoleKind.UI) return (cast(string) kind).toUpper();
        return kind;
    }

    void addRow(Grid grid, int row, AgentRoleKind kind, string color) {
        Label label = new Label(labelFor(kind));
        label.setXalign(0);
        label.setHexpand(true);
        ColorButton button = new ColorButton();
        Entry entry = new Entry();
        entry.setWidthChars(9);
        button.addOnColorSet(delegate(ColorButton) {
            RGBA rgba;
            button.getRgba(rgba);
            entry.setText(rgbaTo8bitHex(rgba, false, true).toUpper());
        });
        void updateButton() {
            string hex = normalizeHex(entry.getText());
            if (hex is null) {
                entry.getStyleContext().addClass("error");
                return;
            }
            entry.getStyleContext().removeClass("error");
            RGBA rgba = new RGBA();
            rgba.parse(hex);
            button.setRgba(rgba);
        }
        entry.addOnChanged(delegate(EditableIF) { updateButton(); });
        entry.setText(color);
        grid.attach(button, 0, row, 1, 1);
        grid.attach(label, 1, row, 1, 1);
        grid.attach(entry, 2, row, 1, 1);
        entries[kind] = entry;
    }

public:
    this(Window parent) {
        super(_("Agent colours"), parent, GtkDialogFlags.MODAL | GtkDialogFlags.USE_HEADER_BAR, [_("Defaults"), _("Cancel"), _("Save")],
            [cast(GtkResponseType) RESPONSE_DEFAULTS, GtkResponseType.CANCEL, GtkResponseType.OK]);
        setDefaultResponse(GtkResponseType.OK);
        Grid grid = new Grid();
        grid.setRowSpacing(6);
        grid.setColumnSpacing(12);
        setAllMargins(grid, 12);
        string[AgentRoleKind] colors = loadColors(colorsPath);
        foreach (i, kind; [EnumMembers!AgentRoleKind]) addRow(grid, cast(int) i, kind, colors[kind]);
        getContentArea().add(grid);
        showAll();
    }

    /// Runs the window. Returns true when new colours were saved.
    bool edit() {
        while (true) {
            int response = run();
            if (response == RESPONSE_DEFAULTS) {
                foreach (kind, entry; entries) entry.setText(defaultColor(kind));
            } else if (response == GtkResponseType.OK) {
                string[] invalid;
                string[AgentRoleKind] colors;
                foreach (kind, entry; entries) {
                    colors[kind] = entry.getText();
                    if (normalizeHex(entry.getText()) is null) invalid ~= labelFor(kind);
                }
                string problem;
                if (invalid.length > 0) {
                    problem = _("These colours are not valid hex values (use six digits, e.g. #E3B341): ") ~ invalid.join(", ");
                } else {
                    try {
                        saveColors(colorsPath, colors);
                        return true;
                    } catch (Exception e) {
                        problem = e.msg;
                    }
                }
                showErrorDialog(this, problem, _("Agent colours"));
            } else {
                return false;
            }
        }
    }
}
