'use strict';

const vscode = require('vscode');
const { realpath } = require('node:fs/promises');
const { Client, executable } = require('./client');
const { Fleet } = require('./fleet');
const { documents } = require('./documents');
const { agentActions, sameSession, runAgentAction, withSessionLock } = require('./agents');
const { window, workspace, commands, TreeItem, TreeItemCollapsibleState: Collapse, ThemeIcon } = vscode;
const viewId = 'kstudio.machines';
const ns = 'kstudio.';
const percent = n => typeof n === 'number' ? Math.round(n) + '%' : '—';

function item(label, icon, description, command, args = []) {
    const node = new TreeItem(label);
    node.iconPath = new ThemeIcon(icon);
    node.description = description;
    if (command) node.command = { title: label, command: ns + command, arguments: args };
    return node;
}

async function localFolder(row, session) {
    if (row.machine.host !== 'local' || !session.cwd) return;
    try {
        const cwd = await realpath(session.cwd);
        for (const folder of workspace.workspaceFolders || []) {
            if (folder.uri.scheme === 'file' && await realpath(folder.uri.fsPath) === cwd) return folder;
        }
    } catch { return; }
}

exports.activate = async context => {
    const events = new vscode.EventEmitter();
    const status = window.createStatusBarItem('kstudio', vscode.StatusBarAlignment.Left, 5);
    status.name = 'Studio';
    status.command = ns + 'sessions';
    const output = window.createOutputChannel('Studio');
    let fleet, problem, loading, disposed = false;
    const activity = [];
    function record(label, id, sessionId) {
        activity.unshift({ label, description: id, detail: new Date().toLocaleTimeString(), sessionId });
        if (activity.length > 100) activity.pop();
    }
    async function showActivity() {
        if (!activity.length) return window.showInformationMessage('No Studio activity in this window yet.');
        const pick = await window.showQuickPick(activity.slice(), { title: 'Studio Activity · This Window' });
        if (pick?.sessionId) await session(pick.sessionId);
    }
    const reports = documents(context, () => fleet);
    const changed = () => {
        if (disposed) return;
        const waiting = fleet?.waiting.length || 0;
        if (waiting) {
            status.text = '$(comment-discussion) Studio ' + waiting;
            status.tooltip = waiting + ' sessions waiting for input';
            status.show();
        } else status.hide();
        events.fire(undefined);
    };
    const current = (row, session) => workspace.isTrusted && fleet?.rows.includes(row)
        && (!session || row.sessions.includes(session));

    function children(node) {
        if (!node) {
            const error = problem || fleet?.error;
            if (error) return [item('Select KStudio Executable', 'gear', error, 'configure'), item('Retry', 'refresh', '', 'refresh')];
            if (!fleet?.rows.length) return [item(loading ? 'Loading Machines…' : 'No Machines', 'server', '', 'refresh')];
            const priority = row => row.sessions.some(s => s.attention === 'waiting') ? 2 : row.sessions.length ? 1 : 0;
            return [...fleet.rows].sort((a, b) => priority(b) - priority(a)).map(row => {
                const m = row.machine;
                const branch = item(m.name, m.host === 'local' ? 'device-desktop' : 'server',
                    [row.connected && (row.sessions.length === 1 ? '1 session' : row.sessions.length + ' sessions'),
                        fleet.client.demo ? 'Demo' : m.status, m.platform].filter(Boolean).join(' · '));
                branch.id = 'machine/' + m.id;
                branch.row = row;
                branch.collapsibleState = row.connected && (row.sessions.length || row.error || !fleet.client.demo) ? Collapse.Expanded : Collapse.Collapsed;
                branch.tooltip = [m.host, m.error, m.unreachable?.hint, m.checked_at && 'Checked ' + m.checked_at].filter(Boolean).join('\n');
                return branch;
            });
        }
        const row = node.row;
        if (!row || !current(row)) return [];
        const m = row.machine;
        const result = [];
        if (m.cpu_pct != null || m.mem_pct != null || m.disk_free || m.uptime) {
            const metrics = item('CPU ' + percent(m.cpu_pct) + ' · RAM ' + percent(m.mem_pct), 'pulse',
                [m.disk_free && m.disk_free + ' free', m.uptime].filter(Boolean).join(' · '));
            metrics.tooltip = m.checked_at ? 'Last check: ' + m.checked_at : 'No check time available';
            result.push(metrics);
        }
        if (m.error) result.push(item(m.error, 'warning', m.unreachable?.hint));
        if (!m.host || ['offline', 'disconnected', 'manual'].includes(m.status)) return result;
        if (fleet.pending.has(row)) return [...result, item('Reading Sessions…', 'sync')];
        if (!row.connected || row.error) {
            if (row.error) result.push(item(row.error, 'warning'));
            return [...result, item(row.error ? 'Retry Connection' : 'Connect Sessions', 'plug', m.id, 'connect', [m.id])];
        }
        for (const s of row.sessions) {
            const state = s.attention === 'waiting' ? 'Waiting' : s.busy ? 'Working' : s.status;
            const leaf = item(s.title || s.name, state === 'Waiting' ? 'comment-discussion' : 'terminal',
                state === 'Waiting' ? 'Waiting' : [s.agentName || s.agent, state].join(' · '), 'session', [s.id]);
            leaf.id = 'session/' + s.id;
            leaf.tooltip = [s.id, s.cwd, s.git?.branch].filter(Boolean).join('\n');
            result.push(leaf);
        }
        if (!row.sessions.length) result.push(item('No Sessions', 'info'));
        if (!fleet.client.demo) {
            result.push(item('New Session', 'add', '', 'start', [m.id]));
            result.push(item('Disconnect Sessions', 'debug-disconnect', '', 'disconnect', [m.id]));
        }
        return result;
    }

    const view = window.createTreeView(viewId, { treeDataProvider: {
        getTreeItem: node => node, getChildren: children, onDidChangeTreeData: events.event
    } });

    async function refresh() {
        if (loading) return loading;
        loading = (async () => {
            problem = '';
            try {
                if (!workspace.isTrusted) throw new Error('Studio requires a trusted workspace.');
                if (!fleet) {
                    const config = workspace.getConfiguration('kstudio');
                    const file = executable(config.inspect('executable')?.globalValue || '');
                    const demo = config.inspect('demo')?.globalValue === true;
                    fleet = new Fleet(new Client(file, demo), changed);
                }
                await fleet.refresh();
            } catch (error) { problem = error.message; }
            return { machines: fleet?.rows.length || 0, sessions: fleet?.rows.reduce((n, r) => n + r.sessions.length, 0) || 0,
                waiting: fleet?.waiting.length || 0, error: problem || fleet?.error || '' };
        })();
        changed();
        try { return await loading; }
        finally { loading = undefined; changed(); }
    }

    async function configure() {
        const files = await window.showOpenDialog({ title: 'Select KStudio CLI', canSelectMany: false, canSelectFolders: false });
        if (files?.[0]?.scheme === 'file') {
            await workspace.getConfiguration('kstudio').update('executable', executable(files[0].fsPath), vscode.ConfigurationTarget.Global);
        }
    }

    async function connect(id) {
        const row = fleet?.rows.find(r => r.machine.id === id);
        if (!current(row) || !row.machine.host || ['offline', 'manual', 'disconnected'].includes(row.machine.status)) return;
        const m = row.machine;
        if (!row.connected && !fleet.client.demo) {
            const accepted = await window.showQuickPick([
                { label: 'Cancel' },
                { label: 'Connect to ' + m.name, description: m.host, detail: 'KStudio may install or update its agent and read sessions and Git status.', connect: true }
            ], { title: 'Connect Sessions · ' + m.id, placeHolder: 'Choose whether to connect this window' });
            if (!accepted?.connect || !current(row)) return;
        }
        await fleet.connect(row);
        if (current(row)) record(row.error ? 'Connection Failed' : 'Connected', id);
    }

    function disconnect(id) {
        const row = fleet?.rows.find(r => r.machine.id === id);
        if (!current(row) || fleet.client.demo) return;
        fleet.disconnect(row);
        record('Disconnected', id);
    }

    async function start(id) {
        const row = fleet?.rows.find(r => r.machine.id === id);
        if (!current(row) || !row.connected || row.error || fleet.client.demo) return;
        const agent = await window.showQuickPick([...new Set(['shell', ...row.agents])], { title: 'New Session on ' + row.machine.name });
        if (!agent || !current(row)) return;
        const folder = row.machine.host === 'local' && workspace.workspaceFolders?.length === 1 ? workspace.workspaceFolders[0].uri.fsPath : '';
        const cwd = await window.showInputBox({ title: 'Working directory on ' + row.machine.name, value: folder, placeHolder: 'Home directory' });
        if (cwd === undefined || !current(row)) return;
        const started = await fleet.client.json(['session', 'start', id, agent, ...(cwd ? ['--cwd', cwd] : [])]);
        if (!current(row)) return;
        record('Session Started', started.id || id, started.id);
        await fleet.connect(row);
    }

    async function session(id) {
        const row = fleet?.rows.find(r => r.sessions.some(s => s.id === id));
        if (!current(row)) return;
        const s = row.sessions.find(s => s.id === id);
        const client = fleet.client;
        const actions = ['Read Screen'];
        if (s.status === 'running') {
            actions.push('View Question');
            if (!client.demo && s.persistent) actions.push('Attach Terminal');
        }
        const folder = await localFolder(row, s);
        if (!current(row, s)) return;
        if (folder && !client.demo) {
            actions.push('Review Changes');
            const doc = window.activeTextEditor?.document;
            if (doc?.languageId === 'klang' && workspace.getWorkspaceFolder(doc.uri)?.uri.fsPath === folder.uri.fsPath) actions.push('Check K Program');
        }
        if (!client.demo && agentActions(s).length) {
            actions.push('Send Message', 'Agent Action');
            if (row.agents.some(a => a !== 'shell' && a !== s.agent)) actions.push('Hand Off');
        }
        if (!client.demo) actions.push('Rename Session', s.status === 'running' ? 'Stop Session' : 'Restart Session');
        const doc = window.activeTextEditor?.document;
        const action = await window.showQuickPick(actions, { title: s.id, placeHolder: s.cwd });
        if (!action || !current(row, s)) return;
        const mutate = operation => withSessionLock(context.globalStorageUri.fsPath, id, async () => {
            const latest = (await client.sessions(row.machine)).sessions.find(other => other.id === id);
            if (!current(row, s) || !sameSession(s, latest)) throw new Error('Session changed. Refresh Studio before continuing.');
            const result = await operation();
            if (current(row, s)) record(action === 'View Question' ? 'Answered Question' : action, id, id);
            return result;
        });
        if (action === 'Review Changes' || action === 'Check K Program') {
            const latest = (await client.sessions(row.machine)).sessions.find(other => other.id === s.id);
            if (!sameSession(s, latest) || !(await localFolder(row, latest)) || !current(row, s)) {
                throw new Error('Session or checkout changed. Refresh Studio before continuing.');
            }
        }
        if (action === 'Read Screen') {
            const text = await client.read(id);
            output.clear();
            output.appendLine(id + ' · ' + s.cwd);
            output.appendLine(text);
            output.show(true);
        } else if (action === 'Attach Terminal') {
            window.createTerminal({ name: 'Studio · ' + id, shellPath: client.file, shellArgs: ['session', 'attach', id] }).show();
        } else if (action === 'View Question') {
            const q = await client.question(id);
            output.clear();
            output.appendLine(id + '\n' + q.text.join('\n'));
            output.appendLine(q.options.map(o => o.key + ' ' + o.label).join('\n'));
            output.show(true);
            if (!q.options.length || client.demo) return;
            const option = await window.showQuickPick(q.options, { title: id, placeHolder: 'Choose a response' });
            if (!option || !current(row, s)) return;
            const ok = await window.showQuickPick([
                { label: 'Cancel' }, { label: 'Answer · ' + option.label, detail: q.text.join(' '), answer: true }
            ], { title: 'Confirm Answer · ' + id });
            if (!ok?.answer || !current(row, s)) return;
            await mutate(() => client.answer(id, q, option.key));
            await fleet.connect(row);
        } else if (action === 'Review Changes') {
            const git = vscode.extensions.getExtension('vscode.git');
            const api = git && (await git.activate()).getAPI(1);
            const repository = api?.getRepository(folder.uri);
            if (!repository) throw new Error('Open this checkout in Source Control before reviewing changes.');
            // An edit in an attached terminal can precede the Git watcher notification.
            await repository.status();
            if (s.git?.branch && s.git.branch !== '(detached)' && repository.state.HEAD?.name !== s.git.branch) {
                throw new Error('The active branch differs from the session. Refresh Studio first.');
            }
            if (!current(row, s)) return;
            await commands.executeCommand('workbench.view.scm');
            if (doc && !doc.isDirty && workspace.getWorkspaceFolder(doc.uri)?.uri.fsPath === folder.uri.fsPath) {
                await commands.executeCommand('git.openChange', doc.uri);
            }
        } else if (action === 'Check K Program') {
            if (doc !== window.activeTextEditor?.document || doc.isDirty) throw new Error('Save and select the original K file first.');
            await commands.executeCommand('klang.check');
        } else if (['Send Message', 'Agent Action', 'Hand Off'].includes(action)) {
            if (await runAgentAction(window, client, row, s, action, () => current(row, s), mutate)) await fleet.connect(row);
        } else if (action === 'Rename Session') {
            const title = await window.showInputBox({ title: 'Rename ' + id, value: s.title });
            if (!title || !current(row, s)) return;
            await mutate(() => client.json(['session', 'rename', id, title]));
            await fleet.connect(row);
        } else if (action === 'Stop Session' || action === 'Restart Session') {
            const verb = action === 'Stop Session' ? 'stop' : 'restart';
            const ok = await window.showWarningMessage(action + ' · ' + id + '?', { modal: true, detail: s.cwd }, action);
            if (ok !== action || !current(row, s)) return;
            await mutate(() => client.json(['session', verb, id]));
            await fleet.connect(row);
        }
    }

    let activeActions = 0;
    const timer = setInterval(() => {
        if (!disposed && !loading && !activeActions && view.visible && fleet?.rows.some(row => row.connected) && !fleet.client.demo) {
            void refresh();
        }
    }, 45000);
    const register = (name, handler) => commands.registerCommand(ns + name, async (...args) => {
        if (!workspace.isTrusted) return;
        activeActions++;
        try { return await handler(...args); }
        catch (error) { await window.showErrorMessage('Studio · ' + error.message); }
        finally { activeActions--; }
    });
    context.subscriptions.push(events, view, status, output,
        register('activity', showActivity), register('disconnect', disconnect),
        register('usage', reports.usage), register('workspaces', reports.workspaces),
        register('refresh', refresh), register('configure', configure), register('connect', connect),
        register('start', start), register('session', session), register('sessions', async () => {
            await commands.executeCommand(viewId + '.focus');
            const sessions = fleet?.rows.flatMap(r => r.sessions) || [];
            if (!sessions.length) return;
            const pick = await window.showQuickPick(sessions.map(s => ({ label: s.title || s.name, description: s.id, id: s.id })), { title: 'Studio Sessions' });
            if (pick) await session(pick.id);
        }),
        workspace.onDidChangeConfiguration(async e => {
            if (!e.affectsConfiguration('kstudio')) return;
            activity.length = 0;
            fleet?.dispose();
            fleet = undefined;
            if (loading) await loading;
            await refresh();
        }),
        { dispose() { disposed = true; clearInterval(timer); fleet?.dispose(); } }
    );
    await refresh();
};
