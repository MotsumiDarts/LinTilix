/*
 * This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
 * distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */
module gx.tilix.agents.compact;

import core.time;

import gx.tilix.agents.status;

enum CompactRequestOutcome {
    QUEUED,
    ALREADY_QUEUED,
    COOLING_DOWN
}

enum CompactDecision {
    NONE,
    SEND,
    DROP
}

/// How long the agent must stay idle before a queued compact is typed.
enum COMPACT_IDLE_DELAY = 5.seconds;

/// The minimum time between two compacts in the same pane.
enum COMPACT_COOLDOWN = 10.minutes;

/**
 * One pane's pending /compact request. A request waits until the agent has been
 * idle for COMPACT_IDLE_DELAY, is dropped when the agent asks the user something,
 * and at most one compact is sent per COMPACT_COOLDOWN.
 *
 * The current time is always passed in, so the rules can be tested without waiting.
 */
struct AutoCompactQueue {
private:
    bool _queued;
    bool _idle;
    MonoTime _idleSince;
    bool _everSent;
    MonoTime _lastSent;

public:
    @property bool isQueued() const {
        return _queued;
    }

    CompactRequestOutcome request(MonoTime now) {
        if (_queued) return CompactRequestOutcome.ALREADY_QUEUED;
        if (_everSent && now - _lastSent < COMPACT_COOLDOWN) return CompactRequestOutcome.COOLING_DOWN;
        _queued = true;
        _idle = false;
        return CompactRequestOutcome.QUEUED;
    }

    /// Feeds the latest agent status, says whether to send the compact now or drop it.
    CompactDecision observe(string status, MonoTime now) {
        if (!_queued) return CompactDecision.NONE;
        if (isWaitingStatus(status)) {
            cancel();
            return CompactDecision.DROP;
        }
        if (!isIdleStatus(status)) {
            _idle = false;
            return CompactDecision.NONE;
        }
        if (!_idle) {
            _idle = true;
            _idleSince = now;
        }
        if (now - _idleSince < COMPACT_IDLE_DELAY) return CompactDecision.NONE;
        recordSent(now);
        return CompactDecision.SEND;
    }

    /// Marks a compact as sent, automatic or by hand, and clears any pending request.
    void recordSent(MonoTime now) {
        _everSent = true;
        _lastSent = now;
        cancel();
    }

    void cancel() {
        _queued = false;
        _idle = false;
    }
}

// Sent only after an unbroken idle period, then cools down
unittest {
    AutoCompactQueue q;
    MonoTime t = MonoTime.currTime;
    assert(q.observe("idle", t) == CompactDecision.NONE);
    assert(q.request(t) == CompactRequestOutcome.QUEUED);
    assert(q.request(t) == CompactRequestOutcome.ALREADY_QUEUED);
    assert(q.observe("busy", t) == CompactDecision.NONE);
    assert(q.observe("idle", t + 1.seconds) == CompactDecision.NONE);
    assert(q.observe("busy", t + 5.seconds) == CompactDecision.NONE);
    assert(q.observe("idle", t + 7.seconds) == CompactDecision.NONE);
    assert(q.observe("idle", t + 11.seconds) == CompactDecision.NONE);
    assert(q.observe("idle", t + 12.seconds) == CompactDecision.SEND);
    assert(!q.isQueued);
    assert(q.request(t + 13.seconds) == CompactRequestOutcome.COOLING_DOWN);
    assert(q.request(t + 12.seconds + 10.minutes) == CompactRequestOutcome.QUEUED);
}

// Dropped when the agent is asking the user something, without a cooldown
unittest {
    AutoCompactQueue q;
    MonoTime t = MonoTime.currTime;
    q.request(t);
    assert(q.observe("waiting", t) == CompactDecision.DROP);
    assert(!q.isQueued);
    assert(q.request(t) == CompactRequestOutcome.QUEUED);
}

// No agent in the pane never triggers a send
unittest {
    AutoCompactQueue q;
    MonoTime t = MonoTime.currTime;
    q.request(t);
    assert(q.observe(null, t) == CompactDecision.NONE);
    assert(q.observe(null, t + 1.minutes) == CompactDecision.NONE);
    assert(q.isQueued);
}
