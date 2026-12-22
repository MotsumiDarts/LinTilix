/*
 * This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
 * distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */
module gx.tilix.updatedialog;

import core.time;

import std.datetime.systime : Clock, SysTime;
import std.format : format;

import gio.AppInfoIF;
import gio.AppInfoT;
import glib.URI;

import gtk.Box;
import gtk.Button;
import gtk.Dialog;
import gtk.Grid;
import gtk.Label;
import gtk.Main;
import gtk.MountOperation;
import gtk.Spinner;
import gtk.Widget;
import gtk.Window;

import gx.gtk.util;
import gx.i18n.l10n;

import gx.tilix.constants;
import gx.tilix.debuglog;
import gx.tilix.updates;

/**
 * Remembers the last answer for a while, so a window that stays open for days keeps noticing
 * new releases without asking GitHub all the time. Only used on the GTK thread.
 */
class UpdateChecker {
private:
    enum FRESHNESS = 15.minutes;

    MonoTime answeredAt;
    bool busy;
    void delegate(string)[] waiting;

public:
    bool hasResult;
    UpdateResult last;
    SysTime checkedAt;

    /// Calls done with null, or with the reason the check failed
    void check(bool force, void delegate(string) done) {
        if (!force && hasResult && MonoTime.currTime - answeredAt < FRESHNESS) {
            done(null);
            return;
        }
        waiting ~= done;
        if (busy) return;
        busy = true;
        runInBackground!UpdateResult(() => checkForUpdate(), delegate(UpdateResult result, string problem) {
            busy = false;
            hasResult = problem is null;
            if (hasResult) {
                last = result;
                answeredAt = MonoTime.currTime;
                checkedAt = Clock.currTime();
            } else {
                logWarning("Update check failed: " ~ problem);
            }
            auto callbacks = waiting;
            waiting = [];
            foreach (callback; callbacks) callback(problem);
        });
    }
}

private UpdateChecker _checker;

@property UpdateChecker updateChecker() {
    if (_checker is null) _checker = new UpdateChecker();
    return _checker;
}

/// Shows the installed and the latest version, and downloads a new package when there is one
class UpdateDialog : Dialog {
private:
    Label lblLatest, lblMessage, lblChecked;
    Button btnCheck, btnRelease, btnInstall;
    Spinner spinner;
    bool closed;

    void check() {
        btnCheck.setSensitive(false);
        btnRelease.hide();
        btnInstall.hide();
        spinner.start();
        lblMessage.setText(_("Checking GitHub for the latest release…"));
        lblChecked.setText("");
        updateChecker.check(true, delegate(string problem) {
            if (closed) return;
            spinner.stop();
            btnCheck.setSensitive(true);
            showResult(problem);
        });
    }

    void showResult(string problem) {
        if (problem !is null) {
            lblLatest.setText(_("Unavailable"));
            lblMessage.setText(_("LinTilix could not check for updates. Check your connection, then use Check Now to try again.") ~ "\n" ~ problem);
            return;
        }
        UpdateResult result = updateChecker.last;
        SysTime at = updateChecker.checkedAt;
        lblChecked.setText(format(_("Last checked %02d:%02d:%02d"), at.hour, at.minute, at.second));
        if (result.noReleases) {
            lblLatest.setText(_("None"));
            lblMessage.setText(_("No release of LinTilix has been published yet."));
            return;
        }
        lblLatest.setText(result.latestVersion);
        if (!result.available) {
            lblMessage.setText(format(_("You are on the latest published version (%s)."), APPLICATION_VERSION));
            return;
        }
        btnRelease.show();
        if (result.hasPackage) {
            btnInstall.show();
            lblMessage.setText(format(_("%s is available. LinTilix can download the package and open it in your software installer."), result.releaseName));
        } else {
            lblMessage.setText(format(_("%s is available, but it has no package for this system. View the release to download it manually."), result.releaseName));
        }
    }

    void install() {
        btnInstall.setSensitive(false);
        btnCheck.setSensitive(false);
        spinner.start();
        UpdatePackage pack = updateChecker.last.pack;
        lblMessage.setText(format(_("Downloading %s…"), pack.name));
        runInBackground!string(() => downloadUpdate(pack), delegate(string path, string problem) {
            if (closed) return;
            spinner.stop();
            btnInstall.setSensitive(true);
            btnCheck.setSensitive(true);
            if (problem is null) {
                try {
                    MountOperation.showUri(null, URI.filenameToUri(path, null), Main.getCurrentEventTime());
                    lblMessage.setText(format(_("Downloaded. Finish in the software installer, then restart LinTilix.\n%s"), path));
                    return;
                } catch (Exception e) {
                    problem = e.msg;
                }
            }
            logError("Update failed: " ~ problem);
            lblMessage.setText(problem ~ "\n" ~ _("Use View Release to download it manually."));
        });
    }

public:
    this(Window parent) {
        super(_("LinTilix updates"), parent, GtkDialogFlags.MODAL | GtkDialogFlags.USE_HEADER_BAR, [_("Close")], [GtkResponseType.CLOSE]);
        Grid grid = new Grid();
        grid.setColumnSpacing(18);
        grid.setRowSpacing(6);
        lblLatest = new Label("");
        grid.attach(new Label(_("Installed version")), 0, 0, 1, 1);
        grid.attach(new Label(APPLICATION_VERSION), 1, 0, 1, 1);
        grid.attach(new Label(_("Latest release")), 0, 1, 1, 1);
        grid.attach(lblLatest, 1, 1, 1, 1);
        lblMessage = new Label("");
        lblMessage.setLineWrap(true);
        lblMessage.setMaxWidthChars(60);
        lblMessage.setSelectable(true);
        lblMessage.setCanFocus(false);
        lblMessage.setXalign(0);
        lblMessage.setVexpand(true);
        lblChecked = new Label("");
        lblChecked.setXalign(0);
        spinner = new Spinner();
        btnCheck = new Button(_("Check Now"));
        btnCheck.addOnClicked(delegate(Button) { check(); });
        btnRelease = new Button(_("View Release"));
        btnRelease.addOnClicked(delegate(Button) {
            MountOperation.showUri(null, updateChecker.last.releaseAddress, Main.getCurrentEventTime());
        });
        btnInstall = new Button(_("Download and Install"));
        btnInstall.addOnClicked(delegate(Button) { install(); });
        Box buttons = new Box(Orientation.HORIZONTAL, 6);
        foreach (Widget widget; [cast(Widget) btnCheck, btnRelease, btnInstall, spinner]) buttons.add(widget);
        Box content = getContentArea();
        content.setSpacing(12);
        setAllMargins(content, 12);
        foreach (Widget widget; [cast(Widget) grid, lblMessage, lblChecked, buttons]) content.add(widget);
        setDefaultSize(520, 260);
        addOnDestroy(delegate(Widget) { closed = true; });
        showAll();
        check();
    }
}
