'use strict';

const vscode = require('vscode');
const { usageReport, historyReport, safeRelative } = require('./reports');
const { window, workspace, Uri } = vscode;

// Documents are snapshots. A link, restore or external URI must never initiate a remote read.
function documents(context, getFleet) {
    const snapshots = new Map();
    const updated = new vscode.EventEmitter();
    context.subscriptions.push(updated, workspace.registerTextDocumentContentProvider('kstudio-sessions', {
        onDidChange: updated.event,
        provideTextDocumentContent: uri => snapshots.get(uri.toString()) ?? 'Snapshot expired. Open it again from Studio.'
    }), workspace.onDidCloseTextDocument(doc => snapshots.delete(doc.uri.toString())));

    async function show(client, machine, id, name, text) {
        if (!workspace.isTrusted || client !== getFleet()?.client) return;
        const path = '/' + [client.demo ? 'demo' : 'live', machine, id, name].join('/');
        const uri = Uri.from({ scheme: 'kstudio-sessions', path });
        snapshots.set(uri.toString(), text);
        updated.fire(uri);
        const doc = await workspace.openTextDocument(uri);
        await window.showTextDocument(doc, { preview: true });
    }

    async function usage() {
        const fleet = getFleet();
        if (!fleet) return;
        const rows = fleet.rows.filter(row => row.connected && !row.error);
        if (!rows.length) return window.showInformationMessage('Connect a machine in Studio first.');
        const pick = await window.showQuickPick(rows.map(row => ({
            label: row.machine.name, description: row.machine.id, row
        })), { title: 'AI Usage · Machine' });
        if (!pick) return;
        const days = await window.showQuickPick(['7', '1', '30', '90'], { title: 'AI Usage · Days' });
        if (!days || !fleet.rows.includes(pick.row) || getFleet() !== fleet) return;
        const m = pick.row.machine;
        const data = await fleet.client.json(['usage', m.id, '--days', days]);
        await show(fleet.client, m.id, 'usage', 'Usage-' + days + 'd.txt', usageReport(m, data));
    }

    async function workspaces() {
        const fleet = getFleet();
        if (!fleet) return;
        const { client } = fleet;
        if (!client.demo) {
            // workspace ls consults Git for the whole inventory, including disconnected UI rows.
            const ok = await window.showWarningMessage('Load KStudio workspaces?', {
                modal: true, detail: 'KStudio may contact all available workspace hosts to refresh Git status and set up their agents. Only host workspaces will be shown.'
            }, 'Load Workspaces');
            if (ok !== 'Load Workspaces' || fleet !== getFleet()) return;
        }
        const all = await client.workspaces();
        if (!all.length) return window.showInformationMessage('No host workspaces are available.');
        const pick = await window.showQuickPick(all.map(w => ({
            label: w.name, description: w.machine_name + ' · ' + w.status, detail: w.path, workspace: w
        })), { title: 'Studio Workspaces', matchOnDetail: true });
        if (!pick || getFleet() !== fleet) return;
        const w = pick.workspace;
        const action = await window.showQuickPick(w.status === 'ready' ? ['Browse Files', 'Review Changes', 'Command History'] : ['Command History'],
            { title: w.machine_name + ' · ' + w.name, placeHolder: w.path });
        if (!action || getFleet() !== fleet) return;
        const detail = await client.workspaceInfo(w);
        const preview = (name, text) => show(client, w.machine_id, w.id, name, text);
        if (action === 'Command History') return preview('History.txt', historyReport(detail));
        if (action === 'Review Changes') {
            const result = await client.json(['workspace', 'changes', w.id]);
            if (result.workspace_id !== w.id || typeof result.changes !== 'string') throw new Error('Invalid workspace changes.');
            return preview('Changes.diff', result.changes);
        }
        const data = await client.json(['workspace', 'files', w.id]);
        if (data.workspace_id !== w.id || !Array.isArray(data.entries)) throw new Error('Invalid file list.');
        const files = data.entries.filter(f => f.kind === 'file' && safeRelative(f.path));
        if (!files.length) return window.showInformationMessage('No files available to preview.');
        const file = await window.showQuickPick(files.map(f => ({ label: f.path, description: f.size + ' B' })),
            { title: 'Read-Only · ' + w.name });
        if (!file || getFleet() !== fleet) return;
        await client.workspaceInfo(w);
        const result = await client.json(['workspace', 'cat', w.id, file.label]);
        if (result.workspace_id !== w.id || result.path !== file.label || result.binary || result.truncated || typeof result.content !== 'string') {
            throw new Error('Only complete text files can be previewed.');
        }
        await preview(file.label, result.content);
    }
    return { usage, workspaces };
}
module.exports = { documents };
