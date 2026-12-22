/*
 * This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
 * distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */
module gx.tilix.sessionend;

import core.sys.posix.unistd : close;

import std.experimental.logger;
import std.string;

import gio.c.functions;
import gio.c.types;
import glib.c.functions;
import glib.c.types;
import gobject.c.functions : g_object_unref;

/**
 * Tells when the computer shuts down or the user logs out, so agents can save their work first.
 *
 * There are two ways in. A logout, restart or shutdown from the KDE menu asks every window to close and
 * waits for it, isSessionEnding is true by then. Any other shutdown (systemctl poweroff) only passes
 * systemd-logind, which waits for programs holding a delay lock, up to its InhibitDelayMaxSec.
 */
class SessionEndWatcher {
private:
    GDBusConnection* bus;
    uint subscription;
    int lock = -1;
    bool shuttingDown;
    void delegate() onShutdown;
    void delegate() onCancelled;

    void takeLock() {
        if (bus is null || lock >= 0) return;
        GVariant*[4] parts;
        foreach (i, text; ["shutdown", "LinTilix", "Claude agents save their work", "delay"]) parts[i] = g_variant_new_string(text.toStringz());
        GUnixFDList* fds;
        GError* err;
        GVariant* reply = g_dbus_connection_call_with_unix_fd_list_sync(bus, LOGIN_NAME, LOGIN_PATH, LOGIN_INTERFACE, "Inhibit",
            g_variant_new_tuple(parts.ptr, parts.length), null, GDBusCallFlags.NONE, 2000, null, &fds, null, &err);
        if (reply is null) {
            warning("No shutdown lock: " ~ takeMessage(err));
            return;
        }
        g_variant_unref(reply);
        if (fds is null) return;
        // The copy is close-on-exec, so shells in the terminals do not hold the lock as well
        lock = g_unix_fd_list_get(fds, 0, null);
        g_object_unref(fds);
    }

    extern (C) static void onPrepare(GDBusConnection*, const(char)*, const(char)*, const(char)*, const(char)*, GVariant* parameters, void* data) {
        auto self = cast(SessionEndWatcher) data;
        try {
            GVariant* value = g_variant_get_child_value(parameters, 0);
            self.shuttingDown = g_variant_get_boolean(value) != 0;
            g_variant_unref(value);
            info(self.shuttingDown ? "The computer is shutting down" : "The shutdown was cancelled");
            if (self.shuttingDown) self.onShutdown();
            else {
                self.takeLock();
                self.onCancelled();
            }
        } catch (Exception e) {
            error(e.msg);
            self.release();
        }
    }

public:
    /// Calls onShutdown when logind shuts down. The caller must call release once everything is saved.
    this(void delegate() onShutdown, void delegate() onCancelled) {
        this.onShutdown = onShutdown;
        this.onCancelled = onCancelled;
        GError* err;
        bus = g_bus_get_sync(GBusType.SYSTEM, null, &err);
        if (bus is null) {
            warning("No system bus: " ~ takeMessage(err));
            return;
        }
        subscription = g_dbus_connection_signal_subscribe(bus, LOGIN_NAME, LOGIN_INTERFACE, "PrepareForShutdown", LOGIN_PATH, null,
            GDBusSignalFlags.NONE, cast(GDBusSignalCallback) &onPrepare, cast(void*) this, null);
        takeLock();
    }

    /// Lets the shutdown go on
    void release() {
        if (lock >= 0) close(lock);
        lock = -1;
    }

    /// True while the desktop is logging out or the computer is shutting down, false again when that is cancelled
    @property bool isSessionEnding() {
        if (shuttingDown) return true;
        GDBusConnection* session = g_bus_get_sync(GBusType.SESSION, null, null);
        if (session is null) return false;
        scope (exit) g_object_unref(session);
        GVariant* reply = g_dbus_connection_call_sync(session, "org.kde.ksmserver", "/KSMServer", "org.kde.KSMServerInterface",
            "isShuttingDown", null, null, GDBusCallFlags.NO_AUTO_START, 1000, null, null);
        // Other desktops have no such service
        if (reply is null) return false;
        scope (exit) g_variant_unref(reply);
        if (fromStringz(g_variant_get_type_string(reply)) != "(b)") return false;
        GVariant* value = g_variant_get_child_value(reply, 0);
        scope (exit) g_variant_unref(value);
        return g_variant_get_boolean(value) != 0;
    }
}

private:

enum LOGIN_NAME = "org.freedesktop.login1";
enum LOGIN_PATH = "/org/freedesktop/login1";
enum LOGIN_INTERFACE = "org.freedesktop.login1.Manager";

string takeMessage(GError* err) {
    if (err is null) return "unknown error";
    string message = fromStringz(err.message).idup;
    g_error_free(err);
    return message;
}
