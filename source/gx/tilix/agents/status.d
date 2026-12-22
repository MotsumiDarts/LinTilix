/*
 * This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
 * distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */
module gx.tilix.agents.status;

import std.algorithm;
import std.array;
import std.conv;
import std.file;
import std.json;
import std.path;
import std.string;

/// Claude Code finished its turn and is not asking the user anything.
bool isIdleStatus(string status) {
    return icmp(status, "idle") == 0;
}

/// Claude Code is blocked on the user, for input or a permission question.
bool isWaitingStatus(string status) {
    return icmp(status, "waiting") == 0;
}

/// One entry of the Claude Code session registry, ~/.claude/sessions/<pid>.json.
struct AgentSession {
    string name;
    string status;
    string waitingFor;
}

@property string agentSessionsDirectory() {
    return expandTilde("~/.claude/sessions");
}

/**
 * Finds the Claude Code agent running inside a pane by walking the process tree
 * from the pane's own process.
 *
 * Returns: true and fills in session when there is one.
 */
bool findAgent(int rootPid, out AgentSession session) {
    if (rootPid <= 0) return false;
    AgentSession[int] sessions = readAgentSessions(agentSessionsDirectory);
    if (sessions.length == 0) return false;
    int pid = findSessionPid(rootPid, sessions, recentProcessChildren());
    if (pid <= 0) return false;
    session = sessions[pid];
    return true;
}

/// Breadth first, so the agent nearest the pane's shell wins. Returns 0 when there is none.
int findSessionPid(int rootPid, AgentSession[int] sessions, int[][int] children) {
    int[] queue = [rootPid];
    bool[int] seen;
    while (queue.length > 0) {
        int pid = queue[0];
        queue = queue[1 .. $];
        if (pid in seen) continue;
        seen[pid] = true;
        if (pid in sessions) return pid;
        if (int[]* kids = pid in children) queue ~= *kids;
    }
    return 0;
}

AgentSession[int] readAgentSessions(string directory) {
    AgentSession[int] result;
    string[] files;
    try {
        files = dirEntries(directory, "*.json", SpanMode.shallow).map!(e => e.name).array;
    } catch (Exception e) {
        // No registry directory means no agents
        return result;
    }
    foreach (file; files) {
        try {
            JSONValue root = parseJSON(readText(file));
            string name = optionalString(root, "name");
            if (name.length == 0) continue;
            result[to!int(root["pid"].integer)] = AgentSession(name, optionalString(root, "status"), optionalString(root, "waitingFor"));
        } catch (Exception e) {
            // A session file can be mid-write or stale, skip it
        }
    }
    return result;
}

private:

string optionalString(JSONValue root, string key) {
    if (const(JSONValue)* value = key in root) {
        if (value.type == JSONType.string) return value.str;
    }
    return null;
}

/// The parent pid from the content of /proc/<pid>/stat, or 0.
int parseParentPid(string stat) {
    // The command name is in brackets and can itself contain spaces and brackets
    ptrdiff_t end = stat.lastIndexOf(')');
    if (end < 0) return 0;
    string[] fields = stat[end + 1 .. $].split();
    try {
        return fields.length > 1 ? to!int(fields[1]) : 0;
    } catch (ConvException e) {
        return 0;
    }
}

/// Every terminal asks at about the same time, so one reading serves them all
int[][int] recentProcessChildren() {
    import core.time : MonoTime, seconds;
    static int[][int] children;
    static MonoTime readAt;
    if (children.length == 0 || MonoTime.currTime - readAt > 1.seconds) {
        children = readProcessChildren();
        readAt = MonoTime.currTime;
    }
    return children;
}

int[][int] readProcessChildren() {
    int[][int] result;
    try {
        foreach (entry; dirEntries("/proc", SpanMode.shallow)) {
            string name = baseName(entry.name);
            if (!name.isNumeric) continue;
            try {
                int parent = parseParentPid(cast(string) read(buildPath(entry.name, "stat")));
                if (parent > 0) result[parent] ~= to!int(name);
            } catch (Exception e) {
                // The process ended while the list was being read
            }
        }
    } catch (Exception e) {
        // Return what was read so far
    }
    return result;
}

unittest {
    assert(isIdleStatus("idle") && isIdleStatus("Idle") && !isIdleStatus(null) && !isIdleStatus("busy"));
    assert(isWaitingStatus("waiting") && !isWaitingStatus("idle"));
    assert(parseParentPid("42 (odd ) name) S 7 42 42 0") == 7);
    assert(parseParentPid("garbage") == 0);
}

unittest {
    AgentSession[int] sessions = [30 : AgentSession("near"), 40 : AgentSession("deep"), 99 : AgentSession("elsewhere")];
    int[][int] children = [10 : [20, 30], 20 : [40], 40 : [10]];
    assert(findSessionPid(10, sessions, children) == 30);
    assert(findSessionPid(20, sessions, children) == 40);
    assert(findSessionPid(50, sessions, children) == 0);
}

// This process is a child of its parent
unittest {
    import std.process : thisProcessID;
    import core.sys.posix.unistd : getppid;
    int[][int] children = readProcessChildren();
    assert(children[getppid()].canFind(thisProcessID));
}

unittest {
    import std.uuid : randomUUID;
    string dir = buildPath(tempDir(), "lintilix-test-" ~ randomUUID().toString());
    mkdir(dir);
    scope (exit) rmdirRecurse(dir);
    std.file.write(buildPath(dir, "5.json"), `{"pid":5,"name":"qa","status":"idle"}`);
    std.file.write(buildPath(dir, "6.json"), `{"pid":6,"na`);
    std.file.write(buildPath(dir, "7.json"), `{"pid":7}`);
    AgentSession[int] sessions = readAgentSessions(dir);
    assert(sessions.length == 1);
    assert(sessions[5].name == "qa" && sessions[5].status == "idle" && sessions[5].waitingFor is null);
    assert(readAgentSessions(buildPath(dir, "missing")).length == 0);
}
