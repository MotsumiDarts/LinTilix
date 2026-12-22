/*
 * This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
 * distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */
module gx.tilix.sessionlayout;

import std.json;
import std.uuid;

/// One terminal of a session that is opened from code instead of from a saved file.
struct PaneSpec {
    string title;
    string command;
    string directory;
    bool autoCompact;
}

/**
 * Builds a session in the saved session format, with the terminals in balanced tiles.
 */
JSONValue buildSessionLayout(string name, const(PaneSpec)[] panes, bool synchronizeInput, string profileUUID) {
    assert(panes.length > 0);
    JSONValue root = ["version" : "1.0", "type" : "Session"];
    root["name"] = JSONValue(name);
    root["uuid"] = JSONValue(randomUUID().toString());
    root["synchronizedInput"] = JSONValue(synchronizeInput);
    root["child"] = buildTiles(panes, 0, profileUUID);
    return root;
}

private JSONValue buildTiles(const(PaneSpec)[] panes, int depth, string profileUUID) {
    if (panes.length == 1) {
        JSONValue terminal = ["type" : "Terminal"];
        terminal["profile"] = JSONValue(profileUUID);
        terminal["directory"] = JSONValue(panes[0].directory);
        terminal["title"] = JSONValue(panes[0].title);
        terminal["overrideCommand"] = JSONValue(panes[0].command);
        terminal["autoCompact"] = JSONValue(panes[0].autoCompact);
        return terminal;
    }
    size_t half = panes.length / 2;
    double ratio = cast(double) half / panes.length;
    JSONValue paned = ["type" : "Paned"];
    // Side by side first, then one above the other: 0 is GTK's horizontal orientation
    paned["orientation"] = JSONValue(depth % 2);
    paned["ratio"] = JSONValue(ratio);
    paned["position"] = JSONValue(cast(int)(ratio * 100));
    paned["child1"] = buildTiles(panes[0 .. half], depth + 1, profileUUID);
    paned["child2"] = buildTiles(panes[half .. $], depth + 1, profileUUID);
    return paned;
}

unittest {
    JSONValue one = buildSessionLayout("a", [PaneSpec("t", "cmd", "/tmp")], false, "p");
    assert(one["child"]["type"].str == "Terminal" && one["child"]["overrideCommand"].str == "cmd");
    assert(one["synchronizedInput"].type == JSONType.false_);

    PaneSpec[] specs = [PaneSpec("1"), PaneSpec("2"), PaneSpec("3")];
    JSONValue root = buildSessionLayout("b", specs, true, "p")["child"];
    assert(root["orientation"].integer == 0);
    assert(root["child1"]["title"].str == "1");
    assert(root["child2"]["orientation"].integer == 1);
    assert(root["child2"]["child1"]["title"].str == "2" && root["child2"]["child2"]["title"].str == "3");
    assert(root["child2"]["ratio"].floating == 0.5);
}
