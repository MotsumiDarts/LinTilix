/*
 * This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
 * distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */
module gx.tilix.ssh.cluster;

import std.algorithm;
import std.array;
import std.file;
import std.json;
import std.path;
import std.string;
import std.uuid;

import glib.ShellUtils;
import glib.Util;

import gx.tilix.constants;

/// A named list of SSH hosts that open together in one tab.
struct SshCluster {
    string id;
    string name;
    string[] hosts;
}

@property string clusterStorePath() {
    return buildPath(Util.getUserConfigDir(), APPLICATION_CONFIG_FOLDER, "ssh-clusters.json");
}

/**
 * Reads the saved clusters, sorted by name. The format is the one WinTilix uses, so
 * the file can be copied between the two.
 *
 * Throws: when the file exists but cannot be read, so it is never mistaken for an empty
 * list and overwritten.
 */
SshCluster[] loadClusters(string path) {
    if (!exists(path)) return [];
    // WinTilix may have written a byte order mark
    string text = readText(path).chompPrefix("\uFEFF");
    SshCluster[] result;
    foreach (item; parseJSON(text)["clusters"].array) {
        SshCluster cluster;
        if (const(JSONValue)* id = "id" in item) cluster.id = id.str;
        cluster.name = item["name"].str.strip();
        cluster.hosts = cleanHosts(item["hosts"].array.map!(h => h.str).array);
        if (cluster.id.length == 0) cluster.id = newClusterID();
        result ~= cluster;
    }
    result.sort!((a, b) => icmp(a.name, b.name) < 0);
    return result;
}

void saveClusters(string path, const(SshCluster)[] clusters) {
    JSONValue[] items;
    foreach (cluster; clusters) {
        JSONValue item = ["id" : cluster.id, "name" : cluster.name.strip()];
        item["hosts"] = JSONValue(cleanHosts(cluster.hosts));
        items ~= item;
    }
    JSONValue root = ["version" : 1];
    root["clusters"] = JSONValue(items);
    mkdirRecurse(dirName(path));
    string temporary = path ~ ".tmp";
    std.file.write(temporary, root.toPrettyString() ~ "\n");
    rename(temporary, path);
}

string newClusterID() {
    return randomUUID().toString().replace("-", "");
}

/// Trimmed, without blanks and repeats.
string[] cleanHosts(const(string)[] hosts) {
    string[] result;
    foreach (host; hosts) {
        string text = host.strip();
        if (text.length > 0 && !result.canFind!(h => icmp(h, text) == 0)) result ~= text;
    }
    return result;
}

/// The reason a host cannot be used, or null when it is fine.
string hostProblem(string host) {
    if (host.strip().length == 0) return "Type a host first.";
    // ssh would read a leading dash as an option, some of which run commands
    if (host.strip().startsWith("-")) return "A host cannot start with a dash.";
    foreach (dchar c; host.strip()) {
        if (c <= ' ' || c == 0x7f) return "A host cannot contain spaces.";
    }
    return null;
}

/// The reason the clusters cannot be saved, or null when they are fine.
string clusterProblem(const(SshCluster)[] clusters) {
    foreach (i, cluster; clusters) {
        string name = cluster.name.strip();
        if (name.length == 0) return "Every cluster needs a name.";
        if (cluster.hosts.length == 0) return "Add at least one host to '" ~ name ~ "'.";
        foreach (host; cluster.hosts) {
            if (string problem = hostProblem(host)) return "'" ~ name ~ "', host '" ~ host ~ "': " ~ problem;
        }
        foreach (other; clusters[0 .. i]) {
            if (icmp(other.name.strip(), name) == 0) return "Two clusters are named '" ~ name ~ "'.";
        }
    }
    return null;
}

string sshCommand(string host) {
    return "ssh -- " ~ ShellUtils.shellQuote(host);
}

/// True for a command made by sshCommand
bool isSshCommand(string command) {
    return command.startsWith("ssh -- ");
}

/// The host an ssh command connects to, or null for any other command
string sshHost(string command) {
    if (!isSshCommand(command)) return null;
    string last = command.strip().split(" ")[$ - 1];
    return last.length > 2 && last[0] == '\'' && last[$ - 1] == '\'' ? last[1 .. $ - 1] : last;
}

unittest {
    assert(sshHost(sshCommand("me@h")) == "me@h" && sshHost("ssh web1") is null && sshHost("bash") is null);
    assert(cleanHosts([" a ", "", "b", "A"]) == ["a", "b"]);
    assert(hostProblem("deploy@web1") is null && hostProblem("::1") is null);
    assert(hostProblem("-oProxyCommand=x") !is null && hostProblem("a b") !is null && hostProblem(" ") !is null);
    assert(clusterProblem([SshCluster("1", "web", ["a"]), SshCluster("2", "db", ["a"])]) is null);
    assert(clusterProblem([SshCluster("1", "web", ["a"]), SshCluster("2", "Web", ["b"])]) !is null);
    assert(clusterProblem([SshCluster("1", "web", [])]) !is null);
    assert(clusterProblem([SshCluster("1", " ", ["a"])]) !is null);
    assert(sshCommand("me@h") == "ssh -- 'me@h'");
    assert(isSshCommand(sshCommand("x")) && !isSshCommand("sshfs x"));
}

unittest {
    import std.exception : assertThrown;
    string dir = buildPath(tempDir(), "lintilix-test-" ~ randomUUID().toString());
    scope (exit) rmdirRecurse(dir);
    string path = buildPath(dir, "sub", "ssh-clusters.json");
    assert(loadClusters(path).length == 0);
    saveClusters(path, [SshCluster("1", "web", ["a", "b"]), SshCluster("2", "DB", ["c"])]);
    SshCluster[] loaded = loadClusters(path);
    assert(loaded == [SshCluster("2", "DB", ["c"]), SshCluster("1", "web", ["a", "b"])]);
    std.file.write(path, "\uFEFF" ~ `{"version":1,"clusters":[{"id":"x","name":"w","hosts":["h"]}]}`);
    assert(loadClusters(path) == [SshCluster("x", "w", ["h"])]);
    std.file.write(path, "{broken");
    assertThrown(loadClusters(path));
}
