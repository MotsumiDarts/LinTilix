/*
 * This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
 * distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */
module gx.tilix.links;

import core.time;

import std.algorithm;
import std.file;
import std.path;
import std.process;
import std.string;

import gx.tilix.debuglog;

private string lastAddress;
private MonoTime lastOpened;

/// True for an absolute http or https address with a host
bool isWebAddress(string text) {
    string value = text.strip();
    foreach (scheme; ["http://", "https://"]) {
        if (value.length > scheme.length && icmp(value[0 .. scheme.length], scheme) == 0) {
            return !"/?#".canFind(value[scheme.length]) && value.all!(c => c > ' ' && c != 0x7f);
        }
    }
    return false;
}

string findChrome(string searchPath) {
    foreach (name; ["google-chrome-stable", "google-chrome"]) {
        foreach (folder; searchPath.split(":")) {
            string candidate = buildPath(folder, name);
            if (folder.length > 0 && exists(candidate) && isFile(candidate)) return candidate;
        }
    }
    return null;
}

/**
 * Opens a web address in Google Chrome. The same address twice within a second opens once.
 *
 * Returns: false when Chrome is not there or did not start, so the default browser should be used
 */
bool openInChrome(string address) {
    if (address == lastAddress && MonoTime.currTime - lastOpened < 1.seconds) return true;
    string chrome = findChrome(environment.get("PATH", ""));
    if (chrome is null) return false;
    try {
        spawnProcess([chrome, address.strip()], null, Config.detached);
    } catch (Exception e) {
        logError("Opening a link in Chrome failed: " ~ e.msg);
        return false;
    }
    lastAddress = address;
    lastOpened = MonoTime.currTime;
    return true;
}

unittest {
    assert(isWebAddress("https://example.com/a?b") && isWebAddress(" HTTP://x "));
    foreach (bad; ["", "http://", "https:///etc", "file:///etc/passwd", "javascript:alert(1)", "example.com", "--flag", "http://a b"]) {
        assert(!isWebAddress(bad), bad);
    }
    assert(findChrome("") is null);
}
