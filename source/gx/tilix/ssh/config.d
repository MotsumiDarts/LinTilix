/*
 * This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
 * distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */
module gx.tilix.ssh.config;

import core.sys.posix.fcntl : open, O_CREAT, O_EXCL, O_WRONLY;
import core.sys.posix.sys.stat : S_IRUSR, S_IWUSR, S_IRWXU;
import core.sys.posix.unistd : close;

import std.algorithm;
import std.array;
import std.conv;
import std.exception;
import std.file;
import std.path;
import std.stdio : File;
import std.string;

enum SshLineKind {
    BLANK,
    COMMENT,
    DIRECTIVE,
    HOST,
    MATCH
}

struct SshConfigLine {
    string raw;
    SshLineKind kind;
    string keyword;
    string[] values;

    bool isKeyword(string name) const {
        return kind == SshLineKind.DIRECTIVE && icmp(keyword, name) == 0;
    }

    @property bool isSpacing() const {
        return kind == SshLineKind.BLANK || kind == SshLineKind.COMMENT;
    }
}

/// A Host or Match line and everything up to the next one.
class SshConfigSection {
    SshConfigLine header;
    SshConfigLine[] content;

    this(SshConfigLine header) {
        this.header = header;
    }

    @property const(string)[] aliases() const {
        return header.kind == SshLineKind.HOST ? header.values : [];
    }

    /// Only plain hosts are offered for editing, not wildcards and Match blocks.
    @property bool isEditable() const {
        return aliases.length > 0 && aliases.all!isPlainAlias;
    }

    @property string displayName() const {
        return aliases.join(" ");
    }
}

/// The fields of the host editor, exactly as typed.
struct SshHostEdit {
    string aliases;
    string hostName;
    string user;
    string port;
    string[] identityFiles;
    /// Comma separated, in the order the jumps are made
    string proxyJump;
    string aliveInterval;
    string aliveCountMax;
    /// All other directives, one per line
    string advanced;
}

private immutable string[] KNOWN_DIRECTIVES = [
    "HostName", "User", "Port", "IdentityFile", "ProxyJump", "ServerAliveInterval", "ServerAliveCountMax"
];

bool isPlainAlias(const string value) {
    return value.length > 0 && !value.startsWith("!") && !value.canFind('*') && !value.canFind('?');
}

/// Splits one line of an SSH config into words, honouring quotes and comments.
string[] tokenizeSshLine(string line) {
    string[] result;
    string token;
    bool inToken = false;
    dchar quote = 0;
    foreach (dchar c; line) {
        if (quote != 0) {
            if (c == quote) quote = 0;
            else token ~= c;
        } else if (c == '"' || c == '\'') {
            quote = c;
            inToken = true;
        } else if (c == ' ' || c == '\t' || c == '\r') {
            if (inToken) result ~= token;
            token = null;
            inToken = false;
        } else if (c == '#' && !inToken) {
            // A # only starts a comment at the start of a word
            break;
        } else {
            token ~= c;
            inToken = true;
        }
    }
    if (inToken) result ~= token;
    return result;
}

SshConfigLine parseSshLine(string raw) {
    string text = raw.strip();
    if (text.length == 0) return SshConfigLine(raw, SshLineKind.BLANK);
    if (text[0] == '#') return SshConfigLine(raw, SshLineKind.COMMENT);
    // The keyword is followed by spaces, or by one = with optional spaces
    ptrdiff_t end = text.indexOfAny(" \t=");
    string keyword = end < 0 ? text : text[0 .. end];
    string rest = end < 0 ? "" : text[end .. $].stripLeft();
    if (rest.startsWith("=")) rest = rest[1 .. $];
    SshLineKind kind = SshLineKind.DIRECTIVE;
    if (icmp(keyword, "Host") == 0) kind = SshLineKind.HOST;
    else if (icmp(keyword, "Match") == 0) kind = SshLineKind.MATCH;
    return SshConfigLine(raw, kind, keyword, tokenizeSshLine(rest));
}

class SshConfigDocument {
private:
    string _path;
    string _loadedText;

public:
    SshConfigLine[] preamble;
    SshConfigSection[] sections;

    this(string path, string text) {
        _path = path;
        _loadedText = text;
        foreach (raw; text.splitLines()) {
            SshConfigLine line = parseSshLine(raw);
            if (line.kind == SshLineKind.HOST || line.kind == SshLineKind.MATCH) sections ~= new SshConfigSection(line);
            else if (sections.length == 0) preamble ~= line;
            else sections[$ - 1].content ~= line;
        }
    }

    static SshConfigDocument load(string path) {
        return new SshConfigDocument(path, exists(path) ? readText(path) : "");
    }

    @property string path() {
        return _path;
    }

    @property SshConfigSection[] hosts() {
        return sections.filter!(s => s.isEditable).array;
    }

    @property bool isChanged() {
        return serialize() != new SshConfigDocument(_path, _loadedText).serialize();
    }

    string serialize() {
        auto result = appender!string();
        foreach (line; preamble) result.put(line.raw ~ "\n");
        foreach (section; sections) {
            result.put(section.header.raw ~ "\n");
            foreach (line; section.content) result.put(line.raw ~ "\n");
        }
        return result.data;
    }

    /**
     * Writes the file, keeping the previous version as <name>.bak
     *
     * Throws: when the file was changed by something else since it was loaded.
     */
    void save() {
        // Dotfile managers link the config into place, write to the real file
        string target = _path;
        for (int i = 0; i < 16 && exists(target) && isSymlink(target); i++) {
            target = buildNormalizedPath(dirName(target), readLink(target));
        }
        string current = exists(target) ? readText(target) : "";
        enforce(current == _loadedText, "The file was changed by another program since it was opened. Reload it first.");

        string directory = dirName(target);
        if (!exists(directory)) {
            mkdirRecurse(directory);
            setAttributes(directory, S_IRWXU);
        }
        string text = serialize();
        string temporary = target ~ ".lintilix.tmp";
        if (exists(temporary)) remove(temporary);
        // Private from the start, ssh refuses a config others can write to
        int fd = open(temporary.toStringz(), O_CREAT | O_EXCL | O_WRONLY, S_IRUSR | S_IWUSR);
        errnoEnforce(fd >= 0, "Could not write " ~ temporary);
        close(fd);
        scope (failure) if (exists(temporary)) remove(temporary);
        std.file.write(temporary, text);
        if (exists(target)) {
            uint mode = getAttributes(target);
            copy(target, target ~ ".bak");
            setAttributes(target ~ ".bak", mode);
            setAttributes(temporary, mode);
        }
        rename(temporary, target);
        _loadedText = text;
    }

    SshConfigSection addHost(string aliases) {
        SshConfigLine[] last = sections.length > 0 ? sections[$ - 1].content : preamble;
        bool needsBlank = last.length > 0 ? last[$ - 1].kind != SshLineKind.BLANK : sections.length > 0;
        if (needsBlank) {
            if (sections.length > 0) sections[$ - 1].content ~= SshConfigLine("", SshLineKind.BLANK);
            else preamble ~= SshConfigLine("", SshLineKind.BLANK);
        }
        SshConfigSection section = new SshConfigSection(hostHeader(aliases.split()));
        sections ~= section;
        return section;
    }

    void removeHost(SshConfigSection section) {
        ptrdiff_t index = sections.countUntil!(s => s is section);
        if (index < 0) return;
        // Comments after the block's last directive and a blank line introduce the next block, keep them
        SshConfigLine[] tail = section.content[section.directivesEnd .. $];
        ptrdiff_t blank = tail.countUntil!(l => l.kind == SshLineKind.BLANK);
        SshConfigLine[] kept = blank < 0 ? [] : tail[blank + 1 .. $];
        if (index > 0) sections[index - 1].content ~= kept;
        else preamble ~= kept;
        sections = sections[0 .. index] ~ sections[index + 1 .. $];
    }

    /// The reasons an edit cannot be applied, empty when it is fine.
    string[] validate(SshConfigSection section, SshHostEdit edit) {
        string[] errors;
        string[] names = edit.aliases.split();
        if (names.length == 0) errors ~= "Host alias is required.";
        if (!names.all!isPlainAlias) errors ~= "Host aliases cannot contain wildcards (* ?) or start with !.";
        foreach (name; names) {
            // The same alias in two blocks is legal, so only object to one that is new here
            if (section !is null && section.aliases.canFind(name)) continue;
            if (sections.any!(s => s !is section && s.aliases.canFind(name))) {
                errors ~= "Another Host already uses the alias '" ~ name ~ "'.";
            }
        }
        void number(string label, string text, int low, int high) {
            if (text.strip().length == 0) return;
            try {
                int value = to!int(text.strip());
                if (value >= low && value <= high) return;
            } catch (ConvException e) {
                // Reported below
            }
            errors ~= high == int.max ? label ~ " must be a whole number, 0 or more."
                : label ~ " must be between " ~ to!string(low) ~ " and " ~ to!string(high) ~ ".";
        }
        number("Port", edit.port, 1, 65535);
        number("Keepalive interval", edit.aliveInterval, 0, int.max);
        number("Keepalive count", edit.aliveCountMax, 0, int.max);
        foreach (value; [edit.aliases, edit.hostName, edit.user, edit.proxyJump] ~ edit.identityFiles) {
            if (value.canFind('"') || value.canFind('\n')) errors ~= "Quotes are not allowed in: " ~ value;
        }
        foreach (line; edit.advanced.splitLines()) {
            SshConfigLine parsed = parseSshLine(line);
            if (parsed.kind == SshLineKind.HOST || parsed.kind == SshLineKind.MATCH) {
                errors ~= "Other settings cannot contain Host or Match lines.";
            } else if (parsed.kind == SshLineKind.DIRECTIVE && KNOWN_DIRECTIVES.canFind!(k => icmp(k, parsed.keyword) == 0)) {
                errors ~= parsed.keyword ~ " has its own field, remove it from the other settings.";
            }
        }
        return errors;
    }
}

SshHostEdit readHost(SshConfigSection section) {
    SshHostEdit edit;
    edit.aliases = section.displayName;
    // ssh uses the first value it finds
    string first(string keyword) {
        foreach (line; section.content) {
            if (line.isKeyword(keyword) && line.values.length > 0) return line.values[0];
        }
        return "";
    }
    edit.hostName = first("HostName");
    edit.user = first("User");
    edit.port = first("Port");
    edit.proxyJump = first("ProxyJump");
    edit.aliveInterval = first("ServerAliveInterval");
    edit.aliveCountMax = first("ServerAliveCountMax");
    edit.identityFiles = section.content.filter!(l => l.isKeyword("IdentityFile")).map!(l => l.values.join(" ")).array;
    edit.advanced = section.content.filter!isAdvanced.map!(l => l.raw.strip()).join("\n");
    return edit;
}

/// Writes the fields that differ from what the block says now, all other lines stay as they are.
void applyHost(SshConfigSection section, SshHostEdit edit) {
    SshHostEdit old = readHost(section);
    if (edit.aliases.split() != old.aliases.split()) section.header = hostHeader(edit.aliases.split());

    void single(string keyword, string before, string after) {
        after = after.strip();
        if (after == before) return;
        section.replaceLines(l => l.isKeyword(keyword), after.length > 0 ? [keyword ~ " " ~ quoteSshValue(after)] : []);
    }
    single("HostName", old.hostName, edit.hostName);
    single("User", old.user, edit.user);
    single("Port", old.port, edit.port);
    string[] files = edit.identityFiles.map!(f => f.strip()).filter!(f => f.length > 0).array;
    if (files != old.identityFiles) {
        section.replaceLines(l => l.isKeyword("IdentityFile"), files.map!(f => "IdentityFile " ~ quoteSshValue(f)).array);
    }
    // One line for the whole chain, ssh ignores any further ProxyJump lines
    single("ProxyJump", old.proxyJump, edit.proxyJump.split(",").map!(j => j.strip()).filter!(j => j.length > 0).join(","));
    single("ServerAliveInterval", old.aliveInterval, edit.aliveInterval);
    single("ServerAliveCountMax", old.aliveCountMax, edit.aliveCountMax);
    string[] advanced = edit.advanced.splitLines().map!(l => l.strip()).filter!(l => l.length > 0).array;
    if (advanced != old.advanced.splitLines()) section.replaceLines(l => isAdvanced(l), advanced);
}

private:

bool isAdvanced(const SshConfigLine line) {
    return line.kind == SshLineKind.DIRECTIVE && !KNOWN_DIRECTIVES.canFind!(k => icmp(k, line.keyword) == 0);
}

SshConfigLine hostHeader(string[] aliases) {
    return parseSshLine("Host " ~ aliases.join(" "));
}

string quoteSshValue(string value) {
    return value.canFind(' ') || value.canFind('\t') || value.startsWith("#") ? "\"" ~ value ~ "\"" : value;
}

/// The index just after the last directive
size_t directivesEnd(SshConfigSection section) {
    size_t end = section.content.length;
    while (end > 0 && section.content[end - 1].isSpacing) end--;
    return end;
}

/// Puts the new lines where the first matching line was, or after the last directive.
void replaceLines(SshConfigSection section, bool delegate(const SshConfigLine) matches, string[] lines) {
    string indent = "    ";
    foreach (line; section.content) {
        if (line.kind == SshLineKind.DIRECTIVE) {
            indent = line.raw[0 .. $ - line.raw.stripLeft().length];
            break;
        }
    }
    ptrdiff_t position = section.content.countUntil!(l => matches(l));
    if (position < 0) position = section.directivesEnd;
    SshConfigLine[] before = section.content[0 .. position];
    SshConfigLine[] after = section.content[position .. $].filter!(l => !matches(l)).array;
    section.content = before ~ lines.map!(l => parseSshLine(indent ~ l)).array ~ after;
}

public:

@property string userSshConfigPath() {
    return expandTilde("~/.ssh/config");
}

/// The user's config and the files it includes, the config itself first even when it does not exist yet.
string[] listSshConfigFiles(string configPath, string sshDirectory) {
    string[] files, aliases;
    scanConfig(configPath, sshDirectory, files, aliases);
    return files.length > 0 ? files : [configPath];
}

/// The hosts that can be picked by name, from the config and the files it includes.
string[] listSshHosts(string configPath, string sshDirectory) {
    string[] files, aliases;
    scanConfig(configPath, sshDirectory, files, aliases);
    aliases.sort!((a, b) => icmp(a, b) < 0);
    return aliases;
}

private void scanConfig(string path, string sshDirectory, ref string[] files, ref string[] aliases) {
    if (files.canFind(path)) return;
    string text;
    try {
        if (!exists(path) || !isFile(path)) return;
        text = readText(path);
    } catch (Exception e) {
        // Unreadable, ssh itself will report it
        return;
    }
    files ~= path;
    foreach (raw; text.splitLines()) {
        SshConfigLine line = parseSshLine(raw);
        if (line.kind == SshLineKind.HOST) {
            foreach (name; line.values) {
                if (isPlainAlias(name) && !aliases.canFind(name)) aliases ~= name;
            }
        } else if (line.isKeyword("Include")) {
            foreach (pattern; line.values) {
                foreach (included; expandInclude(pattern, sshDirectory)) scanConfig(included, sshDirectory, files, aliases);
            }
        }
    }
}

private string[] expandInclude(string pattern, string sshDirectory) {
    string full = buildNormalizedPath(sshDirectory, expandTilde(pattern.replace("%d", dirName(sshDirectory))));
    if (full.indexOfAny("*?[") < 0) return [full];
    try {
        string[] matches = dirEntries(dirName(full), SpanMode.shallow)
            .map!(e => e.name)
            .filter!(n => !baseName(n).startsWith(".") && globMatch(baseName(n), baseName(full)))
            .array;
        matches.sort();
        return matches;
    } catch (Exception e) {
        return [];
    }
}

unittest {
    assert(tokenizeSshLine(`a "b c" d#e # f`) == ["a", "b c", "d#e"]);
    SshConfigLine line = parseSshLine("  HostName = web.example # note");
    assert(line.isKeyword("hostname") && line.values == ["web.example"]);
    assert(parseSshLine("Port=22").values == ["22"]);
    assert(parseSshLine("Host a b").values == ["a", "b"]);
}

private enum SAMPLE = `Include config.d/*.conf

# production web
Host web app
	HostName 10.0.0.10 # inline
	User deploy
	# keep this
	ForwardAgent yes

# internal
Match host *.internal
	User ops

Host *
	Compression yes
`;

// Loading, reading and applying without changes leaves the file exactly as it was
unittest {
    auto doc = new SshConfigDocument("c", SAMPLE);
    assert(doc.serialize() == SAMPLE);
    assert(doc.hosts.length == 1 && doc.hosts[0].displayName == "web app");
    SshHostEdit edit = readHost(doc.hosts[0]);
    assert(edit.hostName == "10.0.0.10" && edit.user == "deploy" && edit.advanced == "ForwardAgent yes");
    applyHost(doc.hosts[0], edit);
    assert(doc.serialize() == SAMPLE && !doc.isChanged);
}

// An edit only touches its own lines
unittest {
    auto doc = new SshConfigDocument("c", SAMPLE);
    SshHostEdit edit = readHost(doc.hosts[0]);
    edit.user = "root";
    edit.port = "2222";
    edit.proxyJump = "a, b";
    edit.identityFiles = ["~/.ssh/my key"];
    assert(doc.validate(doc.hosts[0], edit).length == 0);
    applyHost(doc.hosts[0], edit);
    string expected = SAMPLE.replace("User deploy", "User root")
        .replace("ForwardAgent yes\n", "ForwardAgent yes\n\tPort 2222\n\tIdentityFile \"~/.ssh/my key\"\n\tProxyJump a,b\n");
    assert(doc.serialize() == expected, doc.serialize());
    assert(readHost(doc.hosts[0]).identityFiles == ["~/.ssh/my key"]);
    edit.port = "";
    edit.advanced = "Ciphers aes256-ctr";
    applyHost(doc.hosts[0], edit);
    assert(!doc.serialize().canFind("Port") && !doc.serialize().canFind("ForwardAgent"));
    assert(doc.serialize().canFind("\tCiphers aes256-ctr\n"));
}

unittest {
    auto doc = new SshConfigDocument("c", SAMPLE);
    SshConfigSection added = doc.addHost("new");
    applyHost(added, SshHostEdit("new", "n.example"));
    assert(doc.serialize() == SAMPLE ~ "\nHost new\n    HostName n.example\n");
    doc.removeHost(doc.hosts[0]);
    // The comment that introduces the next block stays
    assert(doc.serialize().startsWith("Include config.d/*.conf\n\n# production web\n# internal\nMatch host"));

    auto empty = new SshConfigDocument("c", "");
    empty.addHost("x");
    assert(empty.serialize() == "Host x\n");
}

unittest {
    auto doc = new SshConfigDocument("c", "Host a\nHost b\nHost b\n");
    SshConfigSection a = doc.hosts[0], b = doc.hosts[1];
    assert(doc.validate(b, SshHostEdit("b")).length == 0);
    assert(doc.validate(b, SshHostEdit("a")).length == 1);
    assert(doc.validate(a, SshHostEdit("")).length == 1);
    assert(doc.validate(a, SshHostEdit("*.web")).length == 1);
    foreach (port; ["0", "70000", "x", "-1"]) {
        SshHostEdit edit = SshHostEdit("a");
        edit.port = port;
        assert(doc.validate(a, edit).length == 1);
    }
    SshHostEdit edit = SshHostEdit("a");
    edit.advanced = "Host sneaky";
    assert(doc.validate(a, edit).length == 1);
    edit.advanced = "port 22";
    assert(doc.validate(a, edit).length == 1);
}

unittest {
    import std.uuid : randomUUID;
    string dir = buildPath(tempDir(), "lintilix-test-" ~ randomUUID().toString());
    mkdirRecurse(buildPath(dir, "config.d"));
    scope (exit) rmdirRecurse(dir);
    string file = buildPath(dir, "real");
    string link = buildPath(dir, "config");
    std.file.write(file, "Include config.d/*.conf\nHost zeta *.x\n");
    setAttributes(file, octal!600);
    symlink("real", link);
    std.file.write(buildPath(dir, "config.d", "1.conf"), "Include config\nHost Alpha\n");
    std.file.write(buildPath(dir, "config.d", "1.txt"), "Host no\n");
    assert(listSshHosts(link, dir) == ["Alpha", "zeta"]);
    assert(listSshConfigFiles(link, dir) == [link, buildPath(dir, "config.d", "1.conf")]);
    assert(listSshConfigFiles(buildPath(dir, "none"), dir) == [buildPath(dir, "none")]);

    SshConfigDocument doc = SshConfigDocument.load(link);
    doc.addHost("more");
    assert(doc.isChanged);
    doc.save();
    assert(!doc.isChanged && isSymlink(link));
    assert(readText(file).canFind("Host more") && !readText(file ~ ".bak").canFind("Host more"));
    assert((getAttributes(file) & octal!777) == octal!600);

    std.file.write(file, "Host other\n");
    doc.addHost("again");
    assertThrown(doc.save());
    assert(readText(file) == "Host other\n");

    SshConfigDocument fresh = SshConfigDocument.load(buildPath(dir, "new", "config"));
    fresh.addHost("first");
    fresh.save();
    assert((getAttributes(buildPath(dir, "new", "config")) & octal!777) == octal!600);
    assert((getAttributes(buildPath(dir, "new")) & octal!777) == octal!700);
}
