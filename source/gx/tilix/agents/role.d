/*
 * This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
 * distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */
module gx.tilix.agents.role;

import std.algorithm;
import std.array;
import std.ascii : isHexDigit;
import std.file;
import std.json;
import std.path;
import std.regex;
import std.string;
import std.traits : EnumMembers;

import glib.Util;

import gx.tilix.constants;

enum AgentRoleKind : string {
    UNKNOWN = "Unknown",
    COORDINATOR = "Coordinator",
    REVIEWER = "Reviewer",
    BACKEND = "Backend",
    UI = "Ui",
    BUILDER = "Builder",
    QA = "Qa"
}

private immutable string[AgentRoleKind] DEFAULT_COLORS;

shared static this() {
    DEFAULT_COLORS = [
        AgentRoleKind.UNKNOWN : "#8B949E", AgentRoleKind.COORDINATOR : "#E3B341", AgentRoleKind.REVIEWER : "#B392F0",
        AgentRoleKind.BACKEND : "#58A6FF", AgentRoleKind.UI : "#F778BA", AgentRoleKind.BUILDER : "#7EE787",
        AgentRoleKind.QA : "#FFA657"
    ];
}

/// The folder for the files LinTilix shares with the group skill, the same names as WinTilix uses
@property string agentDataFolder() {
    return buildPath(Util.getUserConfigDir(), APPLICATION_CONFIG_FOLDER);
}

@property string rolesPath() {
    return buildPath(agentDataFolder, "agent-roles.json");
}

@property string colorsPath() {
    return buildPath(agentDataFolder, "agent-colors.json");
}

string defaultColor(AgentRoleKind kind) {
    return DEFAULT_COLORS[kind];
}

/// Works out the kind from free text such as "GATE REVIEWER"
AgentRoleKind classifyRole(string role) {
    bool has(string word) {
        return !matchFirst(role, regex(`\b` ~ word ~ `\b`, "i")).empty;
    }
    if (role.strip().length == 0) return AgentRoleKind.UNKNOWN;
    if (has("coordinator")) return AgentRoleKind.COORDINATOR;
    if (has("qa")) return AgentRoleKind.QA;
    if (has("gate") || has("reviewer")) return AgentRoleKind.REVIEWER;
    if (has("backend")) return AgentRoleKind.BACKEND;
    if (has("ui")) return AgentRoleKind.UI;
    if (has("builder")) return AgentRoleKind.BUILDER;
    return AgentRoleKind.UNKNOWN;
}

/// Role by lower case agent name, empty when there is no usable file
string[string] loadRoles(string path) {
    string[string] result;
    foreach (name, role; readStringMap(path)) result[name.toLower()] = role;
    return result;
}

/// Records the roles of launched agents so their badges are coloured straight away
void addRoles(string path, string[string] additions) {
    string[string] roles = readStringMap(path);
    foreach (name, role; additions) {
        foreach (existing; roles.keys) {
            if (icmp(existing, name) == 0) roles.remove(existing);
        }
        roles[name] = role;
    }
    writeStringMap(path, roles);
}

/// The user's colours over the built-in ones
string[AgentRoleKind] loadColors(string path) {
    string[AgentRoleKind] result;
    foreach (kind; EnumMembers!AgentRoleKind) result[kind] = defaultColor(kind);
    foreach (name, value; readStringMap(path)) {
        string hex = normalizeHex(value);
        if (hex is null) continue;
        foreach (kind; EnumMembers!AgentRoleKind) {
            if (icmp(name, kind) == 0) result[kind] = hex;
        }
    }
    return result;
}

/// Stores only colours that differ from the defaults, without any the file is removed
void saveColors(string path, string[AgentRoleKind] colors) {
    string[string] changed;
    foreach (kind, value; colors) {
        string hex = normalizeHex(value);
        if (hex !is null && hex != defaultColor(kind)) changed[(cast(string) kind).toLower()] = hex;
    }
    if (changed.length > 0) writeStringMap(path, changed);
    else if (exists(path)) remove(path);
}

/// "#RRGGBB" in capitals, or null when the text is not a colour
string normalizeHex(string value) {
    string digits = value.strip().chompPrefix("#");
    return digits.length == 6 && digits.all!isHexDigit ? "#" ~ digits.toUpper() : null;
}

private string[string] readStringMap(string path) {
    string[string] result;
    try {
        if (exists(path)) {
            foreach (key, value; parseJSON(readText(path).chompPrefix("\uFEFF")).object) {
                if (value.type == JSONType.string) result[key] = value.str;
            }
        }
    } catch (Exception e) {
        // These files are edited by hand, a broken one falls back to the defaults
        return null;
    }
    return result;
}

private void writeStringMap(string path, string[string] values) {
    JSONValue root = parseJSON("{}");
    foreach (key, value; values) root[key] = JSONValue(value);
    mkdirRecurse(dirName(path));
    std.file.write(path ~ ".tmp", root.toPrettyString() ~ "\n");
    rename(path ~ ".tmp", path);
}

unittest {
    assert(classifyRole("COORDINATOR") == AgentRoleKind.COORDINATOR);
    assert(classifyRole("gate and review") == AgentRoleKind.REVIEWER);
    assert(classifyRole("QA tester") == AgentRoleKind.QA);
    assert(classifyRole("UI builder") == AgentRoleKind.UI);
    assert(classifyRole("Builder") == AgentRoleKind.BUILDER);
    assert(classifyRole("build") == AgentRoleKind.UNKNOWN && classifyRole(null) == AgentRoleKind.UNKNOWN);
    assert(normalizeHex(" e3b341 ") == "#E3B341" && normalizeHex("#12345") is null && normalizeHex("#GGGGGG") is null);
}

unittest {
    import std.uuid : randomUUID;
    string dir = buildPath(tempDir(), "lintilix-test-" ~ randomUUID().toString());
    scope (exit) rmdirRecurse(dir);
    string path = buildPath(dir, "roles.json");
    addRoles(path, ["qa" : "Qa", "Lead" : "Coordinator"]);
    addRoles(path, ["lead" : "Reviewer"]);
    assert(loadRoles(path) == ["qa" : "Qa", "lead" : "Reviewer"]);
    std.file.write(path, "{oops");
    assert(loadRoles(path).length == 0);

    string colorFile = buildPath(dir, "colors.json");
    string[AgentRoleKind] colors = loadColors(colorFile);
    assert(colors[AgentRoleKind.QA] == "#FFA657");
    colors[AgentRoleKind.QA] = "#010203";
    saveColors(colorFile, colors);
    assert(parseJSON(readText(colorFile)).object.length == 1);
    assert(loadColors(colorFile)[AgentRoleKind.QA] == "#010203");
    colors[AgentRoleKind.QA] = "#ffa657";
    saveColors(colorFile, colors);
    assert(!exists(colorFile));
}
