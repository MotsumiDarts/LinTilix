/*
 * This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
 * distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */
module gx.tilix.agents.group;

import std.algorithm;
import std.array;
import std.conv;
import std.file;
import std.json;
import std.path;
import std.process;
import std.regex;
import std.string;
import std.uuid;

import glib.ShellUtils;

import gx.tilix.agents.role;

/// The default models for new agents, change them here and in the templates
enum MODEL_OPUS = "claude-opus-5-6";
enum MODEL_SONNET = "claude-sonnet-5-6";

struct AgentLaunchSpec {
    /// Session name passed as claude -n, also the key for the role badge
    string name;
    /// One of the AgentRoleKind names, picks the badge colour
    string role = AgentRoleKind.BUILDER;
    string model = MODEL_SONNET;
    string folder;
    /// Appended to Claude's system prompt, so the role holds for the whole session
    string prompt;
    /// Optional opening message, empty leaves the agent waiting for input
    string firstMessage;
    /// Lets the agent ask for /compact with "lintilix compact"
    bool autoCompact;
    /// Starts with Remote Control on, so the session can be followed and answered in the Claude mobile app
    bool mobile;
}

/// The seats that talk to the user are on the phone unless the group says otherwise
bool isMobileByDefault(string name, string role) {
    return role == AgentRoleKind.COORDINATOR || name.toLower().replace("-", "").canFind("sidekick");
}

struct AgentGroup {
    string id;
    string name;
    string fallbackModel;
    bool useWorktrees;
    AgentLaunchSpec[] agents;
}

@property string groupStorePath() {
    return buildPath(agentDataFolder, "agent-groups.json");
}

AgentGroup defaultGroup() {
    AgentLaunchSpec spec(string name, string role, string model, string prompt) {
        return AgentLaunchSpec(name, role, model, "", prompt, null, false, isMobileByDefault(name, role));
    }
    return AgentGroup(newGroupID(), "Dev group", "", false, [
        spec("coordinator", AgentRoleKind.COORDINATOR, MODEL_OPUS,
            "You are the swarm coordinator. Own the task board, assign work to the other agents and keep everyone unblocked."),
        spec("backend", AgentRoleKind.BACKEND, MODEL_SONNET,
            "You are the backend builder. Work only on tasks the coordinator assigns you."),
        spec("ui", AgentRoleKind.UI, MODEL_SONNET,
            "You are the UI builder. Work only on tasks the coordinator assigns you."),
        spec("reviewer", AgentRoleKind.REVIEWER, MODEL_OPUS,
            "You are the reviewer. You are read-only: review branches the coordinator names and report findings; never edit, commit or push."),
        spec("qa", AgentRoleKind.QA, MODEL_SONNET,
            "You are the QA tester. Check the branches the coordinator names and report what you find; do not edit code.")
    ]);
}

string newGroupID() {
    return randomUUID().toString().replace("-", "");
}

AgentGroup parseGroup(JSONValue value) {
    static string text(JSONValue item, string key, string missing = "") {
        const(JSONValue)* found = key in item;
        return found !is null && found.type == JSONType.string ? found.str : missing;
    }
    static bool flag(JSONValue item, string key) {
        const(JSONValue)* found = key in item;
        return found !is null && found.type == JSONType.true_;
    }
    AgentGroup group = AgentGroup(text(value, "id"), text(value, "name"), text(value, "fallbackModel"), flag(value, "useWorktrees"));
    if (group.id.length == 0) group.id = newGroupID();
    foreach (item; value["agents"].array) {
        group.agents ~= AgentLaunchSpec(text(item, "name"), text(item, "role", AgentRoleKind.BUILDER), text(item, "model", MODEL_SONNET),
            text(item, "folder"), text(item, "prompt"), text(item, "firstMessage"), flag(item, "autoCompact"));
        AgentLaunchSpec* added = &group.agents[$ - 1];
        added.mobile = "mobile" in item ? flag(item, "mobile") : isMobileByDefault(added.name, added.role);
    }
    return group;
}

private JSONValue toJSON(const AgentGroup group) {
    JSONValue value = ["id" : group.id, "name" : group.name, "fallbackModel" : group.fallbackModel];
    value["useWorktrees"] = JSONValue(group.useWorktrees);
    JSONValue[] agents;
    foreach (spec; group.agents) {
        JSONValue item = ["name" : spec.name, "role" : spec.role, "model" : spec.model, "folder" : spec.folder,
            "prompt" : spec.prompt, "firstMessage" : spec.firstMessage];
        item["autoCompact"] = JSONValue(spec.autoCompact);
        item["mobile"] = JSONValue(spec.mobile);
        agents ~= item;
    }
    value["agents"] = JSONValue(agents);
    return value;
}

/**
 * The saved groups, sorted by name, in the format WinTilix uses.
 *
 * Throws: when the file exists but cannot be read, so it is never overwritten by mistake.
 */
AgentGroup[] loadGroups(string path) {
    if (!exists(path)) return [];
    AgentGroup[] groups = parseJSON(readText(path).chompPrefix("\uFEFF")).array.map!(v => parseGroup(v)).array;
    groups.sort!((a, b) => icmp(a.name, b.name) < 0);
    return groups;
}

/// Adds the group, or replaces the saved one with the same id
void saveGroup(string path, AgentGroup group) {
    writeGroups(path, loadGroups(path).filter!(g => g.id != group.id).array ~ group);
}

void deleteGroup(string path, string id) {
    AgentGroup[] groups = loadGroups(path);
    AgentGroup[] kept = groups.filter!(g => g.id != id).array;
    if (kept.length != groups.length) writeGroups(path, kept);
}

private void writeGroups(string path, AgentGroup[] groups) {
    groups.sort!((a, b) => icmp(a.name, b.name) < 0);
    mkdirRecurse(dirName(path));
    std.file.write(path ~ ".tmp", JSONValue(groups.map!(g => toJSON(g)).array).toPrettyString() ~ "\n");
    rename(path ~ ".tmp", path);
}

/// Names must be unique in a group so each badge maps to one agent: builder, builder-2, ...
AgentLaunchSpec[] withUniqueNames(const(AgentLaunchSpec)[] specs) {
    bool[string] used;
    AgentLaunchSpec[] result;
    foreach (spec; specs) {
        string base = spec.name.strip().replaceAll(regex(`[^\w.-]+`), "-").strip("-");
        if (base.length == 0) base = spec.role.toLower();
        string name = base;
        for (int n = 2; name.toLower() in used; n++) name = base ~ "-" ~ to!string(n);
        used[name.toLower()] = true;
        AgentLaunchSpec copy = spec;
        copy.name = name;
        result ~= copy;
    }
    return result;
}

/// The shell script that enters the folder and starts Claude Code, then leaves a shell behind
string buildAgentScript(const AgentLaunchSpec spec, string folder, string fallbackModel, string shell) {
    string script = "cd -- " ~ ShellUtils.shellQuote(folder) ~ " && claude -n " ~ ShellUtils.shellQuote(spec.name);
    void option(string flag, string value) {
        if (value.strip().length > 0) script ~= flag ~ ShellUtils.shellQuote(value.strip());
    }
    // Named, or a first message without other options after it would be taken as the name
    if (spec.mobile) option(" --remote-control ", spec.name);
    option(" --model ", spec.model);
    option(" --fallback-model ", fallbackModel);
    option(" --append-system-prompt ", spec.prompt);
    option(" ", spec.firstMessage);
    return script ~ "; exec " ~ ShellUtils.shellQuote(shell);
}

/**
 * The command line for an agent's terminal. It goes through the user's own interactive shell so
 * claude is found on the same PATH as in a normal terminal.
 */
string buildAgentCommand(const AgentLaunchSpec spec, string folder, string fallbackModel, string userShell) {
    // The script is written for sh style shells, others only get to run afterwards
    string runner = ["bash", "zsh"].canFind(baseName(userShell)) ? userShell : "bash";
    return ShellUtils.shellQuote(runner) ~ " -l -i -c " ~ ShellUtils.shellQuote(buildAgentScript(spec, folder, fallbackModel, userShell));
}

/**
 * Adds a git worktree beside the repository so agents never share a checkout, or finds the existing one.
 *
 * Returns: the folder, or null with the reason in problem
 */
string createWorktree(string folder, string name, out string problem) {
    auto top = runGit(folder, ["rev-parse", "--show-toplevel"]);
    if (top.status != 0) {
        problem = folder ~ " is not a git repository";
        return null;
    }
    string root = top.output.strip();
    string path = root ~ "-" ~ name;
    if (exists(path)) {
        // Only reuse a folder that really is a checkout of this repository
        auto own = runGit(root, ["rev-parse", "--path-format=absolute", "--git-common-dir"]);
        auto other = runGit(path, ["rev-parse", "--path-format=absolute", "--git-common-dir"]);
        if (isDir(path) && own.status == 0 && other.status == 0 && own.output == other.output) return path;
        problem = path ~ " already exists and is not a worktree of this repository";
        return null;
    }
    string branch = "agent/" ~ name;
    bool branchExists = runGit(root, ["show-ref", "--verify", "--quiet", "refs/heads/" ~ branch]).status == 0;
    auto added = runGit(root, branchExists ? ["worktree", "add", path, branch] : ["worktree", "add", "-b", branch, path]);
    if (added.status == 0) return path;
    problem = added.output.strip();
    return null;
}

private auto runGit(string folder, string[] arguments) {
    // timeout keeps a repository on a dead network share from freezing the window
    return execute(["timeout", "30", "git", "-C", folder] ~ arguments);
}

unittest {
    AgentLaunchSpec[] unique = withUniqueNames([AgentLaunchSpec("a b"), AgentLaunchSpec("A-b"), AgentLaunchSpec(" "), AgentLaunchSpec("x.y_z")]);
    assert(unique.map!(s => s.name).array == ["a-b", "A-b-2", "builder", "x.y_z"]);
}

// The nested quoting survives the trip through GLib and a real shell
unittest {
    string dir = buildPath(tempDir(), "lintilix test " ~ randomUUID().toString());
    mkdir(dir);
    scope (exit) rmdirRecurse(dir);
    std.file.write(buildPath(dir, "claude"), "#!/bin/sh\npwd\nfor a in \"$@\"; do printf '[%s]' \"$a\"; done\n");
    setAttributes(buildPath(dir, "claude"), octal!700);
    AgentLaunchSpec spec = AgentLaunchSpec("qa", "Qa", "opus", "", "It's \"quoted\" $HOME `x`\nline two", "go; now");
    string script = buildAgentScript(spec, dir, "sonnet", "true");
    string[] args;
    ShellUtils.shellParseArgv("sh -c " ~ ShellUtils.shellQuote(script), args);
    auto run = execute(args, ["PATH" : dir ~ ":" ~ environment["PATH"]]);
    assert(run.output == dir ~ "\n[-n][qa][--model][opus][--fallback-model][sonnet][--append-system-prompt]"
        ~ "[It's \"quoted\" $HOME `x`\nline two][go; now]", run.output);
    spec.mobile = true;
    assert(buildAgentScript(spec, dir, "", "true").canFind("-n 'qa' --remote-control 'qa' --model 'opus'"));
    assert(isMobileByDefault("lims-side-kick", "Builder") && !isMobileByDefault("qa", "Qa"));
}

unittest {
    import std.exception : assertThrown;
    string dir = buildPath(tempDir(), "lintilix-test-" ~ randomUUID().toString());
    scope (exit) rmdirRecurse(dir);
    string path = buildPath(dir, "groups.json");
    AgentGroup group = defaultGroup();
    group.agents[0].autoCompact = true;
    saveGroup(path, group);
    saveGroup(path, AgentGroup("2", "Alpha", "", true, [AgentLaunchSpec("x")]));
    assert(loadGroups(path).map!(g => g.name).array == ["Alpha", "Dev group"]);
    assert(loadGroups(path)[1] == group);
    group.name = "Renamed";
    saveGroup(path, group);
    assert(loadGroups(path).length == 2);
    deleteGroup(path, "2");
    assert(loadGroups(path) == [group]);
    // Groups saved before the setting existed, or by WinTilix
    std.file.write(path, `[{"id":"1","name":"old","agents":[{"name":"lead","role":"Coordinator"},{"name":"qa","role":"Qa"},{"name":"c","role":"Coordinator","mobile":false}]}]`);
    assert(loadGroups(path)[0].agents.map!(a => a.mobile).array == [true, false, false]);
    std.file.write(path, "[");
    assertThrown(saveGroup(path, group));

    string repo = buildPath(dir, "repo"), problem;
    mkdir(repo);
    assert(createWorktree(dir, "qa", problem) is null && problem.canFind("not a git repository"));
    runGit(repo, ["init", "-q"]);
    execute(["git", "-C", repo, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "x"]);
    assert(createWorktree(repo, "qa", problem) == repo ~ "-qa", problem);
    assert(createWorktree(repo, "qa", problem) == repo ~ "-qa", problem);
    mkdir(repo ~ "-ui");
    assert(createWorktree(repo, "ui", problem) is null);
}
