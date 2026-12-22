/*
 * This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
 * distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */
module gx.tilix.ssh.clusterdialog;

import std.algorithm;
import std.array;
import std.conv;
import std.path;

import gtk.Box;
import gtk.Button;
import gtk.ComboBoxText;
import gtk.Dialog;
import gtk.Entry;
import gtk.Label;
import gtk.ListBox;
import gtk.ListBoxRow;
import gtk.ScrolledWindow;
import gtk.Widget;
import gtk.Window;

import gx.gtk.dialog;
import gx.gtk.util;
import gx.i18n.l10n;

import gx.tilix.ssh.cluster;
import gx.tilix.ssh.config;

/**
 * Edits the saved SSH clusters. Changes stay in the window until Save or Open is chosen.
 */
class ClusterDialog : Dialog {

private:
    enum RESPONSE_SAVE = 1;

    Window owner;
    SshCluster[] clusters;
    ptrdiff_t selected = -1;
    bool loading = false;

    ListBox lbClusters;
    ListBox lbHosts;
    Entry eName;
    ComboBoxText cbHost;
    Entry eHost;

    ScrolledWindow scrolled(Widget child, int width) {
        ScrolledWindow sw = new ScrolledWindow(child);
        sw.setShadowType(ShadowType.ETCHED_IN);
        sw.setPolicy(PolicyType.AUTOMATIC, PolicyType.AUTOMATIC);
        sw.setVexpand(true);
        sw.setSizeRequest(width, 260);
        return sw;
    }

    void createUI() {
        Box left = new Box(Orientation.VERTICAL, 6);
        lbClusters = new ListBox();
        lbClusters.addOnRowSelected(delegate(ListBoxRow row, ListBox) {
            if (!loading) select(row is null ? -1 : row.getIndex());
        });
        left.add(scrolled(lbClusters, 200));
        Box buttons = new Box(Orientation.HORIZONTAL, 6);
        Button btnNew = new Button(_("New"));
        btnNew.addOnClicked(delegate(Button) { addCluster(); });
        buttons.add(btnNew);
        Button btnDelete = new Button(_("Delete"));
        btnDelete.addOnClicked(delegate(Button) { deleteCluster(); });
        buttons.add(btnDelete);
        left.add(buttons);

        Box right = new Box(Orientation.VERTICAL, 6);
        right.setHexpand(true);
        eName = new Entry();
        eName.setPlaceholderText(_("Cluster name"));
        eName.addOnChanged(delegate(EditableIF) {
            if (loading || selected < 0) return;
            clusters[selected].name = eName.getText();
            Label label = cast(Label) lbClusters.getRowAtIndex(to!int(selected)).getChild();
            if (label !is null) label.setText(eName.getText());
        });
        right.add(eName);

        Box adder = new Box(Orientation.HORIZONTAL, 6);
        cbHost = new ComboBoxText(true);
        cbHost.setHexpand(true);
        foreach (host; listSshHosts(userSshConfigPath, dirName(userSshConfigPath))) cbHost.appendText(host);
        eHost = cast(Entry) cbHost.getChild();
        eHost.setPlaceholderText(_("Pick an SSH alias or type user@host"));
        eHost.addOnActivate(delegate(Entry) { addHost(); });
        adder.add(cbHost);
        Button btnAdd = new Button(_("Add"));
        btnAdd.addOnClicked(delegate(Button) { addHost(); });
        adder.add(btnAdd);
        right.add(adder);

        lbHosts = new ListBox();
        lbHosts.setSelectionMode(SelectionMode.NONE);
        right.add(scrolled(lbHosts, 340));

        Box columns = new Box(Orientation.HORIZONTAL, 12);
        columns.add(left);
        columns.add(right);
        setAllMargins(getContentArea(), 12);
        getContentArea().add(columns);
    }

    void loadList() {
        loading = true;
        lbClusters.removeAll();
        foreach (cluster; clusters) {
            Label label = new Label(cluster.name, false);
            label.setHalign(GtkAlign.START);
            setAllMargins(label, 6);
            lbClusters.add(label);
        }
        lbClusters.showAll();
        loading = false;
    }

    void selectRow(ptrdiff_t index) {
        lbClusters.selectRow(index < 0 ? null : lbClusters.getRowAtIndex(to!int(index)));
        select(index);
    }

    void select(ptrdiff_t index) {
        selected = index;
        loading = true;
        eName.setText(index < 0 ? "" : clusters[index].name);
        eName.setSensitive(index >= 0);
        cbHost.setSensitive(index >= 0);
        loading = false;
        loadHosts();
    }

    void loadHosts() {
        lbHosts.removeAll();
        if (selected < 0) return;
        foreach (host; clusters[selected].hosts) addHostRow(host);
        lbHosts.showAll();
    }

    void addHostRow(string host) {
        Box row = new Box(Orientation.HORIZONTAL, 6);
        Label label = new Label(host, false);
        label.setHalign(GtkAlign.START);
        label.setHexpand(true);
        label.setMarginLeft(6);
        row.add(label);
        Button remove = new Button("window-close-symbolic", IconSize.MENU);
        remove.setRelief(ReliefStyle.NONE);
        remove.setTooltipText(_("Remove host"));
        remove.addOnClicked(delegate(Button) {
            clusters[selected].hosts = clusters[selected].hosts.filter!(h => h != host).array;
            loadHosts();
        });
        row.add(remove);
        lbHosts.add(row);
    }

    void addHost() {
        if (selected < 0) return;
        string host = eHost.getText();
        if (string problem = hostProblem(host)) {
            showErrorDialog(this, problem);
            return;
        }
        clusters[selected].hosts = cleanHosts(clusters[selected].hosts ~ host);
        loadHosts();
        eHost.setText("");
        eHost.grabFocus();
    }

    void addCluster() {
        string name = _("New cluster");
        for (int i = 2; clusters.canFind!(c => c.name == name); i++) name = _("New cluster") ~ " " ~ to!string(i);
        clusters ~= SshCluster(newClusterID(), name, []);
        loadList();
        selectRow(clusters.length - 1);
        eName.grabFocus();
    }

    void deleteCluster() {
        if (selected < 0) return;
        clusters = clusters[0 .. selected] ~ clusters[selected + 1 .. $];
        loadList();
        selectRow(clusters.length > 0 ? 0 : -1);
    }

    /// Returns false, after telling the user why, when the clusters cannot be saved.
    bool save() {
        string problem = clusterProblem(clusters);
        if (problem is null) {
            try {
                saveClusters(clusterStorePath, clusters);
                return true;
            } catch (Exception e) {
                problem = e.msg;
            }
        }
        showErrorDialog(this, problem, _("Could not save the clusters"));
        return false;
    }

public:
    /// Throws: when the saved clusters cannot be read
    this(Window parent) {
        clusters = loadClusters(clusterStorePath);
        super(_("SSH Clusters"), parent, GtkDialogFlags.MODAL | GtkDialogFlags.USE_HEADER_BAR,
            [_("Cancel"), _("Save"), _("Open Cluster")],
            [GtkResponseType.CANCEL, cast(GtkResponseType) RESPONSE_SAVE, GtkResponseType.OK]);
        createUI();
        loadList();
        if (clusters.length == 0) addCluster();
        else selectRow(0);
        showAll();
    }

    /// Runs the window. Returns true and fills in the cluster when one should be opened.
    bool choose(out SshCluster cluster) {
        while (true) {
            int response = run();
            if (response == RESPONSE_SAVE) {
                save();
            } else if (response == GtkResponseType.OK) {
                if (selected < 0) {
                    showErrorDialog(this, _("Create a cluster first."));
                } else if (save()) {
                    cluster = clusters[selected];
                    return true;
                }
            } else {
                return false;
            }
        }
    }
}
