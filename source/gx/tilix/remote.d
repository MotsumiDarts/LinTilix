/*
 * This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
 * distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */

/**
 * The commands a program inside a pane can use on its own tab and pane:
 *
 *   lintilix tab get | tab rename "<name>" | compact | help
 *
 * They travel to the running instance over GApplication's command line channel on
 * the session bus. The pane is identified by the LINTILIX_ID in the caller's
 * environment, so a request never names another pane.
 */
module gx.tilix.remote;

import core.stdc.stdlib : _Exit;
import core.sys.posix.signal;
import core.sys.posix.unistd : alarm, write, STDERR_FILENO;

import std.array;
import std.process : environment;
import std.stdio;
import std.string;

import gio.Application : GApplication = Application;
import gio.c.types : GApplicationFlags;

import gx.tilix.constants;

/// Set in every pane: the pane's unique ID.
enum PANE_ID_VARIABLE = "LINTILIX_ID";
/// Set in every pane: the application ID of the instance that owns it.
enum PANE_APP_ID_VARIABLE = "LINTILIX_APP_ID";
/// Set in every pane: the full path of the lintilix binary.
enum PANE_CLI_VARIABLE = "LINTILIX_CLI";

/// First argument of a pane request once it reaches the running instance.
enum REMOTE_REQUEST_MARKER = "pane-request";

enum REMOTE_USAGE = "usage: lintilix tab get | tab rename \"<name>\" | compact | help";

enum RemoteVerb : string {
    TAB_GET = "tab-get",
    TAB_RENAME = "tab-rename",
    COMPACT = "compact"
}

/// Exit codes, the same as the wintilix command uses on Windows.
enum RemoteExitCode {
    OK = 0,
    REFUSED = 2,
    NOT_IN_PANE = 3,
    APP_NOT_RUNNING = 4
}

struct RemoteCommand {
    string verb;
    string argument;
    bool help;
    string error;
}

struct RemoteResponse {
    int exitCode;
    string message;
}

/// True when the arguments, without the program name, are a pane command and not a normal launch.
bool isRemoteCommand(string[] args) {
    return args.length > 0 && (args[0] == "tab" || args[0] == "compact" || args[0] == "help");
}

RemoteCommand parseRemoteCommand(string[] args) {
    RemoteCommand fail(string reason) {
        return RemoteCommand(null, null, false, reason ~ "; " ~ REMOTE_USAGE);
    }

    if (args.length == 0) return RemoteCommand(null, null, true);
    switch (args[0]) {
        case "help":
            return args.length == 1 ? RemoteCommand(null, null, true) : fail("help takes no arguments");
        case "compact":
            return args.length == 1 ? RemoteCommand(RemoteVerb.COMPACT) : fail("compact takes no arguments");
        case "tab":
            break;
        default:
            return fail("unknown command '" ~ args[0] ~ "'");
    }

    switch (args.length > 1 ? args[1] : "") {
        case "get":
            return args.length == 2 ? RemoteCommand(RemoteVerb.TAB_GET) : fail("tab get takes no arguments");
        case "rename":
            string name = cleanTitle(args[2 .. $].join(" "));
            return name.length > 0 ? RemoteCommand(RemoteVerb.TAB_RENAME, name) : fail("tab rename needs a name");
        default:
            return fail("tab needs 'get' or 'rename'");
    }
}

/// A title on one line: line breaks and tabs become single spaces.
string cleanTitle(string value) {
    import std.algorithm : filter, splitter;
    return value.splitter!(c => c == '\r' || c == '\n' || c == '\t').filter!(part => part.length > 0).join(" ").strip();
}

/// Runs a pane command from the shell and returns the process exit code.
int runRemoteCommand(string[] args) {
    RemoteCommand command = parseRemoteCommand(args);
    if (command.help) {
        writeln(REMOTE_USAGE);
        return RemoteExitCode.OK;
    }
    if (command.error.length > 0) return fail(RemoteExitCode.REFUSED, command.error);

    string appID = environment.get(PANE_APP_ID_VARIABLE, "");
    if (environment.get(PANE_ID_VARIABLE, "").length == 0 || !GApplication.idIsValid(appID)) {
        return fail(RemoteExitCode.NOT_IN_PANE, "not inside a LinTilix pane");
    }

    // The bus call has no timeout of its own, so a hung window must not hang the caller
    signal(SIGALRM, &onTimeout);
    alarm(15);

    auto app = new GApplication(appID, GApplicationFlags.HANDLES_COMMAND_LINE | GApplicationFlags.SEND_ENVIRONMENT);
    try {
        app.register(null);
    } catch (Exception e) {
        return fail(RemoteExitCode.APP_NOT_RUNNING, "LinTilix did not answer: " ~ e.msg);
    }
    if (!app.getIsRemote()) return fail(RemoteExitCode.APP_NOT_RUNNING, "LinTilix is not running");
    return app.run(["lintilix", REMOTE_REQUEST_MARKER, command.verb, command.argument]);
}

private int fail(int exitCode, string message) {
    stderr.writeln("lintilix: " ~ message);
    return exitCode;
}

private extern (C) void onTimeout(int) nothrow @nogc {
    static immutable string message = "lintilix: LinTilix did not answer in time\n";
    write(STDERR_FILENO, message.ptr, message.length);
    _Exit(RemoteExitCode.APP_NOT_RUNNING);
}

unittest {
    assert(isRemoteCommand(["tab", "get"]) && isRemoteCommand(["compact"]) && isRemoteCommand(["help"]));
    assert(!isRemoteCommand([]) && !isRemoteCommand(["--action=session-add-right"]) && !isRemoteCommand(["-e", "tab"]));

    assert(parseRemoteCommand(["tab", "get"]).verb == RemoteVerb.TAB_GET);
    assert(parseRemoteCommand(["compact"]).verb == RemoteVerb.COMPACT);
    assert(parseRemoteCommand(["help"]).help);

    RemoteCommand rename = parseRemoteCommand(["tab", "rename", "my", " new\nname "]);
    assert(rename.verb == RemoteVerb.TAB_RENAME && rename.argument == "my  new name", rename.argument);
    assert(cleanTitle(" a\r\n\tb  c ") == "a b  c");

    foreach (bad; [["tab"], ["tab", "close"], ["tab", "get", "x"], ["tab", "rename"], ["tab", "rename", " \t"], ["compact", "now"], ["help", "me"], ["nope"]]) {
        assert(parseRemoteCommand(bad).error.length > 0);
    }
}
