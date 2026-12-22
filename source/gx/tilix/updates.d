/*
 * This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
 * distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */
module gx.tilix.updates;

import core.thread;

import std.algorithm;
import std.array;
import std.conv;
import std.digest.sha;
import std.exception;
import std.file;
import std.json;
import std.path;
import std.process;
import std.regex;
import std.stdio : File;
import std.string;

import gx.gtk.threads : threadsAddIdleDelegate;

import gx.tilix.constants;

struct UpdatePackage {
    string name;
    string address;
    string sha256;
}

struct UpdateResult {
    string latestVersion;
    string releaseName;
    string releaseAddress;
    bool available;
    bool hasPackage;
    UpdatePackage pack;
    /// Set when nothing has been published yet
    bool noReleases;
}

/// Major, minor and patch, or null when the text is not a version. A suffix such as -beta is ignored.
int[] parseVersion(string tag) {
    auto match = matchFirst(tag.strip(), regex(`^[vV]?(\d{1,6})\.(\d{1,6})(?:\.(\d{1,6}))?(?:[-+].*)?$`));
    if (match.empty) return null;
    return [to!int(match[1]), to!int(match[2]), match[3].length > 0 ? to!int(match[3]) : 0];
}

private bool isPackageName(string name) {
    return !matchFirst(name, regex(`^lintilix-[0-9A-Za-z._~+-]+\.x86_64\.rpm$`)).empty;
}

UpdateResult parseRelease(string json, string currentVersion) {
    JSONValue root = parseJSON(json);
    UpdateResult result;
    int[] latest = parseVersion(root["tag_name"].str);
    result.releaseAddress = root["html_url"].str;
    enforce(latest !is null && result.releaseAddress.startsWith("https://github.com/"), "GitHub returned a release that could not be understood.");
    result.latestVersion = latest.map!(n => to!string(n)).join(".");
    result.releaseName = "name" in root && root["name"].type == JSONType.string && root["name"].str.length > 0
        ? root["name"].str : root["tag_name"].str;
    result.available = latest > parseVersion(currentVersion);
    foreach (asset; root["assets"].array) {
        string address = asset["browser_download_url"].str;
        // Without a checksum from GitHub the download cannot be verified, so it is not offered
        if (!isPackageName(asset["name"].str) || !address.startsWith("https://github.com/")) continue;
        if ("digest" !in asset || asset["digest"].type != JSONType.string || !asset["digest"].str.startsWith("sha256:")) continue;
        result.hasPackage = true;
        result.pack = UpdatePackage(asset["name"].str, address, asset["digest"].str["sha256:".length .. $].toLower());
        break;
    }
    return result;
}

/// Asks GitHub for the latest release, without sending anything but the program's name
UpdateResult checkForUpdate() {
    auto reply = execute(["curl", "-sS", "-L", "--proto", "=https", "--max-time", "20", "-A", "LinTilix", "-H", "Accept: application/vnd.github+json",
        "-w", "\n%{http_code}", "https://api.github.com/repos/" ~ APPLICATION_REPOSITORY ~ "/releases/latest"]);
    enforce(reply.status == 0, "GitHub could not be reached.");
    ptrdiff_t split = reply.output.lastIndexOf('\n');
    string code = reply.output[split + 1 .. $].strip();
    if (code == "404") {
        UpdateResult none;
        none.noReleases = true;
        return none;
    }
    enforce(code == "200", "GitHub answered with status " ~ code ~ ".");
    return parseRelease(reply.output[0 .. split], APPLICATION_VERSION);
}

/// Downloads the package into a private folder, checks it and returns its path
string downloadUpdate(UpdatePackage pack) {
    string folder = buildPath(environment.get("XDG_CACHE_HOME", expandTilde("~/.cache")), APPLICATION_CONFIG_FOLDER, "updates");
    mkdirRecurse(folder);
    string path = buildPath(folder, pack.name);
    auto reply = execute(["curl", "-sS", "-f", "-L", "--proto", "=https", "--proto-redir", "=https", "--max-time", "600", "-A", "LinTilix", "-o", path, pack.address]);
    enforce(reply.status == 0, "The update could not be downloaded.");
    if (fileHash(path) != pack.sha256) {
        remove(path);
        throw new Exception("The downloaded update is damaged, its checksum does not match.");
    }
    return path;
}

private string fileHash(string path) {
    SHA256 hash;
    foreach (chunk; File(path, "rb").byChunk(1 << 16)) hash.put(chunk);
    return toHexString!(LetterCase.lower)(hash.finish()).idup;
}

/**
 * Does slow work away from the window and hands the result back on the GTK thread.
 * done gets the result, or an error message.
 *
 * No garbage collection may start on the other thread: it would release GTK objects there, and GTK
 * only allows that on its own thread. So collecting waits until the work is done.
 */
void runInBackground(T)(T delegate() work, void delegate(T, string) done) {
    import core.memory : GC;
    GC.disable();
    Thread thread = new Thread({
        T result;
        string problem;
        try {
            result = work();
        } catch (Exception e) {
            problem = e.msg.length > 0 ? e.msg : "Unknown error";
        }
        threadsAddIdleDelegate(delegate() {
            GC.enable();
            done(result, problem);
            return false;
        });
    });
    thread.isDaemon = true;
    thread.start();
}

unittest {
    assert(parseVersion("v1.2.3") == [1, 2, 3] && parseVersion("1.2") == [1, 2, 0] && parseVersion("v1.2.3-beta") == [1, 2, 3]);
    assert(parseVersion("latest") is null && parseVersion("") is null);

    string release(string tag, string asset, string digest = `"sha256:AB"`) {
        return `{"tag_name":"` ~ tag ~ `","name":null,"html_url":"https://github.com/o/r/releases/1","assets":[{"name":"` ~ asset
            ~ `","browser_download_url":"https://github.com/o/r/x","digest":` ~ digest ~ `}]}`;
    }
    UpdateResult newer = parseRelease(release("v0.10.0", "lintilix-0.10.0-1.fc44.x86_64.rpm"), "0.9.0");
    assert(newer.available && newer.hasPackage && newer.pack.sha256 == "ab" && newer.releaseName == "v0.10.0");
    assert(!parseRelease(release("v0.9.0", "x"), "0.9.0").available);
    assert(!parseRelease(release("v0.8.0", "x"), "0.9.0").available);
    assert(!parseRelease(release("v1.0.0", "evil.rpm"), "0.9.0").hasPackage);
    assert(!parseRelease(release("v1.0.0", "lintilix-1.0.0-1.x86_64.rpm", "null"), "0.9.0").hasPackage);
    assertThrown(parseRelease(release("latest", "x"), "0.9.0"));
}
