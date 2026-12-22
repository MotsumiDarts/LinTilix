/*
 * This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
 * distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */
module gx.tilix.agents.groupclose;

import core.time;

import std.algorithm;
import std.array;
import std.format;

import glib.c.functions;

import gx.gtk.threads;
import gx.i18n.l10n;

import gx.tilix.agents.shutdown;
import gx.tilix.terminal.terminal;

/**
 * Closes an agent group gracefully: asks every agent to stop and save, and reports when all are done.
 */
class GroupShutdownRun {
private:
    enum POLL_MS = 3000;

    ShutdownWatch[string] watches;
    Terminal[] delegate() terminals;
    void delegate() onProgress;
    void delegate() onFinished;
    uint timerID;

    bool tick() {
        Terminal[string] open;
        foreach (terminal; terminals()) open[terminal.uuid] = terminal;
        foreach (uuid, ref watch; watches) {
            Terminal* terminal = uuid in open;
            // A terminal closed by hand has no status and counts as done
            if (watch.observe(terminal is null ? null : terminal.agentStatus, MonoTime.currTime)) terminal.typeLine(shutdownMessage(terminal.agentName));
        }
        if (watches.byValue.all!(w => w.isDone)) {
            timerID = 0;
            onFinished();
            return false;
        }
        onProgress();
        return true;
    }

public:
    this(Terminal[] delegate() terminals, void delegate() onProgress, void delegate() onFinished) {
        this.terminals = terminals;
        this.onProgress = onProgress;
        this.onFinished = onFinished;
        foreach (terminal; terminals()) watches[terminal.uuid] = ShutdownWatch();
        timerID = threadsAddTimeoutDelegate(POLL_MS, &tick);
        tick();
    }

    string describe() {
        size_t done = watches.byValue.count!(w => w.isDone);
        size_t needsYou = watches.byValue.count!(w => w.needsYou && !w.isDone);
        if (needsYou > 0) return format(_("%d of %d agents saved; %d need you before they can stop."), done, watches.length, needsYou);
        return format(_("%d of %d agents saved; the tab closes when all are done."), done, watches.length);
    }

    void stop() {
        if (timerID > 0) g_source_remove(timerID);
        timerID = 0;
    }
}
