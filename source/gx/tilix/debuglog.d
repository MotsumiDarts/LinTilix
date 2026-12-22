/*
 * This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
 * distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */
/// A small log of what went wrong, kept for the debug report
module gx.tilix.debuglog;

import std.algorithm;
import std.array;
import std.datetime;
import std.experimental.logger;
import std.file;
import std.path;
import std.process : environment;
import std.stdio : stderr;
import std.string;
import std.uri : encodeComponent;

import gx.tilix.constants;

private enum MEMORY_LINES = 300;
private enum MAX_LOG_BYTES = 1_000_000;
private __gshared string[] recent;

@property string debugFolder() {
    string state = environment.get("XDG_STATE_HOME", "");
    if (!state.isAbsolute) state = expandTilde("~/.local/state");
    return buildPath(state, APPLICATION_CONFIG_FOLDER);
}

void logInfo(string message) {
    record("info", message);
}

void logWarning(string message) {
    record("warn", message);
}

void logError(string message) {
    record("error", message);
}

private void record(string level, string message) {
    string line = Clock.currTime(UTC()).toISOExtString() ~ " [" ~ level ~ "] " ~ message;
    synchronized {
        recent ~= line;
        if (recent.length > MEMORY_LINES) recent = recent[$ - MEMORY_LINES .. $];
        try {
            string path = buildPath(debugFolder, "debug.log");
            mkdirRecurse(debugFolder);
            if (exists(path) && getSize(path) > MAX_LOG_BYTES) rename(path, path ~ ".old");
            append(path, line ~ "\n");
        } catch (Exception e) {
            // Logging must never be the thing that fails
        }
    }
}

/// Sends the application's own warnings and errors to the debug log as well as to the console
class DebugLogger : Logger {
    this() shared {
        // Trace lines hold commands and role prompts, which do not belong in the system journal
        super(environment.get("LINTILIX_TRACE", "").length > 0 ? LogLevel.all : LogLevel.info);
    }

    override protected void writeLogMsg(ref LogEntry entry) @trusted {
        try {
            stderr.writefln("%s: %s:%d %s", entry.logLevel, baseName(entry.file), entry.line, entry.msg);
        } catch (Exception e) {
            // No console
        }
        if (entry.logLevel >= LogLevel.error) logError(entry.msg);
        else if (entry.logLevel >= LogLevel.warning) logWarning(entry.msg);
    }
}

string formatReport(string details, string notes) {
    string osName;
    try {
        foreach (line; readText("/etc/os-release").splitLines()) {
            if (line.startsWith("PRETTY_NAME=")) osName = line["PRETTY_NAME=".length .. $].strip("\"");
        }
    } catch (Exception e) {
        osName = "unknown";
    }
    string[] lines = [APPLICATION_NAME ~ " debug report", "GeneratedUtc: " ~ Clock.currTime(UTC()).toISOExtString(),
        "Version: " ~ APPLICATION_VERSION, "OS: " ~ osName, "Session: " ~ environment.get("XDG_SESSION_TYPE", "unknown"),
        "Desktop: " ~ environment.get("XDG_CURRENT_DESKTOP", "unknown"), "Program: " ~ thisExePath()];
    if (details.length > 0) lines ~= details;
    if (notes.strip().length > 0) lines ~= "Notes: " ~ notes.strip();
    lines ~= "Recent log:";
    synchronized lines ~= recent.length > 0 ? recent : ["(empty)"];
    return lines.join("\n") ~ "\n";
}

/// Saves the report in a new file and returns its path
string writeReport(string text) {
    import std.uuid : randomUUID;
    string folder = buildPath(debugFolder, "debug-reports");
    mkdirRecurse(folder);
    string stamp = (cast(DateTime) Clock.currTime(UTC())).toISOString().replace("T", "-");
    string path = buildPath(folder, "lintilix-debug-" ~ stamp ~ "-" ~ randomUUID().toString()[0 .. 8] ~ ".txt");
    std.file.write(path, text);
    return path;
}

string issueAddress(string reportPath) {
    string text = "## What happened\n\n\n## Steps to reproduce\n1.\n2.\n\n## Debug report\n"
        ~ "Please attach the generated report file (it is already on this PC):\n\n" ~ reportPath
        ~ "\n\nDo not paste SSH private keys or passwords.\n";
    return "https://github.com/" ~ APPLICATION_REPOSITORY ~ "/issues/new?labels=bug&title="
        ~ encodeComponent(APPLICATION_NAME ~ " debug report") ~ "&body=" ~ encodeComponent(text);
}

unittest {
    assert(formatReport("", "some notes").canFind("Notes: some notes"));
    string address = issueAddress("/tmp/a b.txt");
    assert(address.canFind("%2Ftmp%2Fa%20b.txt") && !address.canFind(" ") && !address.canFind("\n"));
}
