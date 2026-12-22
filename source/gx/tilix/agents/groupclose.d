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
    enum POLL_UNATTENDED_MS = 1000;
    /// How long a question may stay open when nobody may be there to answer it
    enum QUESTION_PATIENCE = 10.seconds;

    ShutdownWatch[string] watches;
    MonoTime[string] askingSince;
    bool unattended;
    Terminal[] delegate() terminals;
    void delegate() onProgress;
    void delegate() onFinished;
    uint timerID;

    /// Escape declines the question, it never picks an answer
    void dismissQuestion(string uuid, Terminal terminal, ref ShutdownWatch watch) {
        if (!watch.needsYou || watch.isDone) {
            askingSince.remove(uuid);
            return;
        }
        MonoTime now = MonoTime.currTime;
        if (MonoTime* since = uuid in askingSince) {
            if (now - *since < QUESTION_PATIENCE) return;
            terminal.typeEscape();
        }
        askingSince[uuid] = now;
    }

    bool tick() {
        Terminal[string] open;
        foreach (terminal; terminals()) open[terminal.uuid] = terminal;
        foreach (uuid, ref watch; watches) {
            Terminal* terminal = uuid in open;
            // A terminal closed by hand has no status and counts as done
            if (watch.observe(terminal is null ? null : terminal.agentStatus, MonoTime.currTime)) terminal.typeLine(shutdownMessage(terminal.agentName));
            if (unattended && terminal !is null) dismissQuestion(uuid, *terminal, watch);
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
    this(Terminal[] delegate() terminals, void delegate() onProgress, void delegate() onFinished, bool unattended = false) {
        this.terminals = terminals;
        this.onProgress = onProgress;
        this.onFinished = onFinished;
        this.unattended = unattended;
        // Plain shells have nothing to save
        foreach (terminal; terminals()) if (terminal.agentStatus !is null) watches[terminal.uuid] = ShutdownWatch();
        timerID = threadsAddTimeoutDelegate(unattended ? POLL_UNATTENDED_MS : POLL_MS, &tick);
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
