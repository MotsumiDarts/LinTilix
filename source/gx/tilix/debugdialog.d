/*
 * This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
 * distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */
module gx.tilix.debugdialog;

import std.path : dirName;

import gdk.Atom;

import glib.URI;

import gtk.Box;
import gtk.Clipboard;
import gtk.Dialog;
import gtk.Entry;
import gtk.Label;
import gtk.Main;
import gtk.MountOperation;
import gtk.ScrolledWindow;
import gtk.TextView;
import gtk.Widget;
import gtk.Window;

import gx.gtk.clipboard;
import gx.gtk.dialog;
import gx.gtk.util;
import gx.i18n.l10n;

import gx.tilix.debuglog;

/// Saves a debug report and shows it, with a button that opens a GitHub issue
class DebugReportDialog : Dialog {
private:
    enum RESPONSE_COPY = 1;
    enum RESPONSE_FOLDER = 2;
    enum RESPONSE_ISSUE = 3;

    string path;

public:
    /// Throws: when the report cannot be written
    this(Window parent, string report) {
        path = writeReport(report);
        super(_("Send debug report"), parent, GtkDialogFlags.MODAL | GtkDialogFlags.USE_HEADER_BAR,
            [_("Copy Path"), _("Open Folder"), _("Close"), _("Open GitHub Issue")],
            [cast(GtkResponseType) RESPONSE_COPY, cast(GtkResponseType) RESPONSE_FOLDER, GtkResponseType.CLOSE,
             cast(GtkResponseType) RESPONSE_ISSUE]);
        Label intro = new Label(_("This report is only on this computer. It has the version, the system and recent errors. Read it before you share it: open a GitHub issue and attach the file. Issues on GitHub are public."));
        intro.setLineWrap(true);
        intro.setXalign(0);
        Entry ePath = new Entry();
        ePath.setText(path);
        ePath.setEditable(false);
        TextView preview = new TextView();
        preview.setEditable(false);
        preview.setMonospace(true);
        preview.getBuffer().setText(report);
        ScrolledWindow sw = new ScrolledWindow(preview);
        sw.setShadowType(ShadowType.ETCHED_IN);
        sw.setVexpand(true);
        Box content = getContentArea();
        content.setSpacing(10);
        setAllMargins(content, 12);
        foreach (Widget widget; [cast(Widget) intro, ePath, sw]) content.add(widget);
        setDefaultSize(840, 460);
        showAll();
    }

    void showReport() {
        while (true) {
            int response = run();
            try {
                if (response == RESPONSE_COPY) Clipboard.get(GDK_SELECTION_CLIPBOARD).setText(path, cast(int) path.length);
                else if (response == RESPONSE_FOLDER) MountOperation.showUri(null, URI.filenameToUri(dirName(path), null), Main.getCurrentEventTime());
                else if (response == RESPONSE_ISSUE) MountOperation.showUri(null, issueAddress(path), Main.getCurrentEventTime());
                else return;
            } catch (Exception e) {
                showErrorDialog(this, e.msg);
            }
        }
    }
}
