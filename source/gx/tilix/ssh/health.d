/*
 * This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
 * distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */
module gx.tilix.ssh.health;

import std.algorithm;
import std.array;
import std.string;

enum SshHealth {
    CONNECTING,
    AUTHENTICATING,
    CONNECTED,
    FAILED
}

/// Works out the state of an ssh terminal from the text on its screen
SshHealth readSshHealth(string screen, SshHealth current) {
    string[] lines = screen.toLower().splitLines().map!(l => l.strip()).filter!(l => l.length > 0).array;
    if (lines.length == 0) return current;
    // Only the end counts, older messages stay on the screen long after they are over
    string tail = lines[$ > 3 ? $ - 3 : 0 .. $].join("\n");
    string last = lines[$ - 1];
    bool any(string text, string[] needles) {
        return needles.any!(n => text.canFind(n));
    }
    if (any(last, ["password:", "passphrase", "(yes/no", "verification code"])) return SshHealth.AUTHENTICATING;
    if (current != SshHealth.CONNECTED && any(tail, ["connection refused", "connection timed out", "connection reset",
        "connection closed", "could not resolve hostname", "no route to host", "kex_exchange_identification",
        "host key verification failed", "permission denied"])) return SshHealth.FAILED;
    return SshHealth.CONNECTED;
}

unittest {
    assert(readSshHealth("  \n", SshHealth.CONNECTING) == SshHealth.CONNECTING);
    assert(readSshHealth("me@h's password: ", SshHealth.CONNECTING) == SshHealth.AUTHENTICATING);
    assert(readSshHealth("ssh: connect to host h port 22: Connection refused\n", SshHealth.CONNECTING) == SshHealth.FAILED);
    assert(readSshHealth("me@h's password: \nWelcome\n$ ", SshHealth.AUTHENTICATING) == SshHealth.CONNECTED);
    assert(readSshHealth("$ cat x\ncat: x: Permission denied\n$ ", SshHealth.CONNECTED) == SshHealth.CONNECTED);
}
