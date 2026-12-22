/*
 * This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
 * distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */
module gx.tilix.agents.shutdown;

import core.time;

import std.algorithm : map;
import std.ascii : isAlphaNum;
import std.conv : to;

import gx.tilix.agents.status;

/**
 * Typed into each agent when its group is closed gracefully. One line, a newline would submit early.
 * Agents often share a folder, so each gets its own file name or the last one replaces the other notes.
 */
string shutdownMessage(string agentName) {
    string file = "HANDOFF-" ~ agentName.map!(c => isAlphaNum(c) || c == '-' || c == '_' ? c : '-').to!string ~ ".md";
    return "LinTilix is closing this group. Stop at a safe point: start nothing new, finish or cleanly abort "
        ~ "any git, push, deploy or database step in flight, then save your state (handoff note or memory: "
        ~ "branch, sha, worktree, test pair, next step, traps) so a fresh session can continue. "
        ~ "Other agents may share this folder: name a handoff file " ~ file ~ " and do not overwrite theirs. "
        ~ "Reply \"ready\" in one line and stop.";
}

/// How long an agent that never got busy must stay idle to count as done
enum SHUTDOWN_QUIET = 20.seconds;

/**
 * One agent's part in closing a group gracefully: the message is typed once the agent is not asking
 * the user anything, and it counts as done when it has worked and gone idle, stayed idle, or exited.
 */
struct ShutdownWatch {
private:
    enum Step { AWAITING_TURN, ASKED, DONE }

    Step step;
    bool sawBusy;
    bool idle;
    MonoTime idleSince;

public:
    /// The agent is waiting for the user right now
    bool needsYou;

    @property bool isDone() const {
        return step == Step.DONE;
    }

    /// Feeds the latest status, null when there is no agent. Returns true when the message must be typed now.
    bool observe(string status, MonoTime now) {
        if (isDone) return false;
        needsYou = isWaitingStatus(status);
        if (status.length == 0) {
            step = Step.DONE;
            return false;
        }
        if (needsYou) {
            idle = false;
            return false;
        }
        if (step == Step.AWAITING_TURN) {
            step = Step.ASKED;
            return true;
        }
        if (!isIdleStatus(status)) {
            sawBusy = true;
            idle = false;
            return false;
        }
        if (!idle) {
            idle = true;
            idleSince = now;
        }
        if (sawBusy || now - idleSince >= SHUTDOWN_QUIET) step = Step.DONE;
        return false;
    }
}

unittest {
    import std.algorithm : canFind;
    assert(shutdownMessage("data/qa 1\n").canFind("HANDOFF-data-qa-1-.md"));
    assert(!shutdownMessage("a\nb").canFind('\n'));

    MonoTime t = MonoTime.currTime;
    ShutdownWatch w;
    assert(!w.observe("waiting", t) && w.needsYou);
    assert(w.observe("idle", t) && !w.needsYou);
    assert(!w.observe("busy", t) && !w.isDone);
    assert(!w.observe("idle", t) && w.isDone);

    ShutdownWatch quiet;
    assert(quiet.observe("idle", t));
    assert(!quiet.observe("idle", t) && !quiet.isDone);
    quiet.observe("idle", t + 19.seconds);
    assert(!quiet.isDone);
    quiet.observe("idle", t + 20.seconds);
    assert(quiet.isDone);

    ShutdownWatch gone;
    assert(!gone.observe(null, t) && gone.isDone);
}
