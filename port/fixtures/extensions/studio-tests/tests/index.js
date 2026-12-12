const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const vscode = require('vscode');
const execute = (name, ...args) => vscode.commands.executeCommand(name, ...args);
const wait = ms => new Promise(resolve => setTimeout(resolve, ms));

async function until(check, description) {
    for (let n = 0; n < 80; n++) {
        if (await check()) return;
        await wait(125);
    }
    throw new Error('Timed out waiting for ' + description);
}

async function pick(command, id, index) {
    const result = execute('kstudio.' + command, id);
    await wait(450);
    for (let i = 0; i < index; i++) await execute('workbench.action.quickOpenSelectNext');
    await execute('workbench.action.acceptSelectedQuickOpenItem');
    return result;
}

exports.run = async () => {
    const studio = vscode.extensions.getExtension('kense.studio');
    if (process.env.STUDIO_CHECK_MODE === 'restricted') {
        assert.equal(vscode.workspace.isTrusted, false);
        assert.ok(!studio, 'Studio must be disabled in untrusted projects');
        assert.ok(!(await vscode.commands.getCommands()).includes('kstudio.refresh'));
        console.log('ok restricted workspace has no Studio commands');
        return;
    }
    assert.ok(studio, 'missing built-in Studio extension');
    assert.equal(studio.isActive, false, 'must not activate on startup');
    assert.equal(vscode.workspace.isTrusted, true, 'editor-mode initialization must transmit trust');
    console.log('ok Studio is installed and idle');
    await execute('workbench.view.extension.kstudio-sessions');
    await until(() => studio.isActive, 'activation by opening Studio');
    const counts = await execute('kstudio.refresh');
    console.log('Studio snapshot ' + JSON.stringify(counts));
    assert.equal(counts.error, '');
    const settings = vscode.workspace.getConfiguration('kstudio');
    if (settings.get('demo')) {
        assert.ok(counts.machines > 1 && counts.sessions > 1 && counts.waiting > 0);
        console.log('ok demo snapshot and waiting state');
        async function report(name, indexes) {
            const done = execute('kstudio.' + name);
            for (const index of indexes) {
                await wait(600);
                for (let i = 0; i < index; i++) await execute('workbench.action.quickOpenSelectNext');
                await execute('workbench.action.acceptSelectedQuickOpenItem');
            }
            await done;
            await wait(250);
            const doc = vscode.window.activeTextEditor.document;
            assert.equal(doc.uri.scheme, 'kstudio-sessions');
            return doc.getText();
        }
        assert.match(await report('usage', [0, 0]), /Estimated API value/);
        console.log('ok usage report in read-only editor');
        assert.match(await report('workspaces', [0, 0, 0]), /Acme|acme/i);
        console.log('ok read-only host workspace file');
        assert.match(await report('workspaces', [0, 1]), /git diff/);
        assert.match(await report('workspaces', [0, 2]), /Exit 0/);
        console.log('ok workspace changes and command history');
        return;
    }
    assert.deepEqual(counts, { machines: 1, sessions: 0, waiting: 0, error: '' });
    console.log('ok no session access before consent');
    await pick('connect', 'sandbox', 0);
    assert.equal((await execute('kstudio.refresh')).sessions, 0, 'cancel must keep the machine disconnected');
    await pick('connect', 'sandbox', 1);
    const connected = await execute('kstudio.refresh');
    assert.equal(connected.sessions, 1, JSON.stringify(connected));
    console.log('ok connected to local session');
    const id = process.env.STUDIO_TEST_SESSION;
    assert.match(id, /^sandbox\/shell-/);
    const cli = (...args) => JSON.parse(execFileSync(settings.get('executable'), ['session', ...args, '--json'], { encoding: 'utf8' }));
    assert.ok(process.env.KSTUDIO_HOME.startsWith('/tmp/kstudio-sessions.'));
    if (process.env.STUDIO_CHECK_MODE === 'reopen') {
        assert.ok(cli('read', id).text.includes('KSTUDIO_CONNECTED'));
        await pick('session', id, 2);
        const terminal = () => vscode.window.terminals.find(t => t.name.includes(id));
        await until(() => terminal() && cli('ls', '--machine', 'sandbox').sessions[0]?.clients > 0, 'reattachment');
        terminal().sendText('printf "REOPEN_%s\\n" OK');
        await until(() => cli('read', id).text.includes('REOPEN_OK'), 'reopened shell');
        terminal().dispose();
        await execute('kstudio.disconnect', 'sandbox');
        assert.equal((await execute('kstudio.refresh')).sessions, 0);
        assert.equal(cli('read', id).status, 'running');
        console.log('ok fresh editor reconnects to the same shell and disconnects without stopping it');
        return;
    }
    cli('send', id, 'printf "\\nChoose smoke marker\\n› 1. Mark success\\n  2. Cancel\\n\\n  Press enter to confirm or esc to cancel\\n"; read -r choice; echo "ANSWERED-$choice"');
    await until(() => cli('question', id).options.length === 2, 'two real terminal choices');
    const answering = pick('session', id, 1);
    await wait(1500);
    await execute('workbench.action.acceptSelectedQuickOpenItem');
    await wait(400);
    await execute('workbench.action.quickOpenSelectNext');
    await execute('workbench.action.acceptSelectedQuickOpenItem');
    await answering;
    await until(() => cli('read', id).text.includes('ANSWERED-1'), 'confirmed answer');
    console.log('ok Studio reads and answers a live terminal question');
    await pick('session', id, 2);
    const attached = () => vscode.window.terminals.find(t => t.name.includes(id));
    await until(attached, 'attached terminal');
    await until(() => cli('ls', '--machine', 'sandbox').sessions[0]?.clients > 0, 'agent terminal client');
    attached().sendText('printf "KSTUDIO_%s\\n" CONNECTED');
    await until(() => cli('read', id).text.includes('KSTUDIO_CONNECTED'), 'terminal output echoed by KStudio');
    attached().sendText(`echo 'fn main() { let value: i64 = "wrong"; }' > main.k`);
    await until(() => require('fs').readFileSync(vscode.workspace.workspaceFolders[0].uri.fsPath + '/main.k', 'utf8').includes('wrong'), 'session edit');
    attached().dispose();
    await until(() => cli('ls', '--machine', 'sandbox').sessions[0]?.clients === 0, 'detached terminal');
    assert.equal(cli('read', id).status, 'running');
    console.log('ok real PTY input, output and session survival after close');

    const uri = vscode.Uri.joinPath(vscode.workspace.workspaceFolders[0].uri, 'main.k');
    const editor = await vscode.window.showTextDocument(uri);
    assert.equal(editor.document.languageId, 'klang');
    await until(() => vscode.extensions.getExtension('kense-labs.klang-language').isActive, 'K activation');
    const git = (await vscode.extensions.getExtension('vscode.git').activate()).getAPI(1);
    await until(() => git.getRepository(uri), 'Git checkout');
    assert.match(execFileSync('git', ['diff', '--name-only'], { cwd: vscode.workspace.workspaceFolders[0].uri.fsPath, encoding: 'utf8' }), /main.k/);
    await pick('session', id, 3);
    await until(() => vscode.window.tabGroups.all.some(group => group.tabs.some(tab => tab.input instanceof vscode.TabInputTextDiff)), 'review diff');
    assert.ok(git.getRepository(uri).state.workingTreeChanges.some(change => change.uri.fsPath.endsWith('main.k')));
    console.log('ok reviewed session changes in the Git diff editor');
    await vscode.window.showTextDocument(uri);
    await pick('session', id, 4);
    await until(() => vscode.languages.getDiagnostics(uri).some(d => d.range.start.line === 0 && d.severity === vscode.DiagnosticSeverity.Error), 'K compiler diagnostics');
    console.log('ok Studio runs the built-in K check on the matching checkout');
};
