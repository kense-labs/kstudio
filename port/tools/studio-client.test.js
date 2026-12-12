'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { Client, executable } = require('../extensions/studio/client');
const { Fleet } = require('../extensions/studio/fleet');

const machine = { id: 'mac', host: 'local', name: 'Mac', status: 'online' };
const session = { machineId: 'mac', name: 'shell', id: 'mac/shell', attention: 'waiting' };
function fixture(machines = [machine]) {
    const calls = [];
    const host = { machine_id: 'mac', agents: ['shell'] };
    const replies = { machines, ls: { machines: [host], sessions: [session] } };
    const client = new Client('/test/cli', false, async (_file, args) => {
        calls.push(args);
        if (args[0] === '--version') return 'kstudio 0.3.0';
        return JSON.stringify(replies[args[0] === 'session' ? args[1] : args[0]]);
    });
    return { client, replies, calls, fleet: new Fleet(client, () => {}) };
}

test('a workspace-relative executable is never used', () => {
    assert.throws(() => executable('./kstudio'), /absolute/);
});

test('loading the fleet does not set up agents or probe runtimes', async () => {
    const { fleet, calls } = fixture();
    await fleet.refresh();
    assert.deepEqual(calls, [['--version'], ['machines', '--json']]);
    assert.equal(fleet.waiting.length, 0);
    await fleet.connect(fleet.rows[0]);
    assert.deepEqual(calls[2], ['session', 'ls', '--machine', 'mac', '--json']);
    assert.equal(fleet.waiting.length, 1);
});

test('the same name on another machine does not inherit consent', async () => {
    const { fleet, replies, calls } = fixture();
    await fleet.refresh();
    await fleet.connect(fleet.rows[0]);
    replies.machines = [{ ...machine, host: 'different' }];
    await fleet.refresh();
    assert.equal(fleet.rows[0].connected, false);
    assert.equal(calls.filter(c => c[0] === 'session').length, 1);
    assert.deepEqual(fleet.waiting, []);
});

test('late results never replace newer machines', async () => {
    const { fleet, client } = fixture();
    let resolve;
    client.machines = () => new Promise(r => { resolve = r; });
    const stale = fleet.refresh();
    client.machines = async () => [];
    await fleet.refresh();
    resolve([machine]);
    await stale;
    assert.deepEqual(fleet.rows, []);
});

test('duplicate requests share the connection and offline results clear stale actions', async () => {
    const { fleet, calls, replies } = fixture();
    await fleet.refresh();
    await Promise.all([fleet.connect(fleet.rows[0]), fleet.connect(fleet.rows[0])]);
    assert.equal(calls.filter(c => c[0] === 'session').length, 1);
    replies.ls.machines[0].error = 'SSH offline';
    await fleet.refresh();
    assert.equal(fleet.rows[0].error, 'SSH offline');
    assert.deepEqual(fleet.waiting, []);
    replies.machines = [{ ...machine, status: 'offline' }];
    await fleet.refresh();
    assert.equal(fleet.rows[0].connected, false);
});

test('session id must match its machine and box sessions stay out of Studio', async () => {
    const { client, replies } = fixture();
    replies.ls.sessions.push({ ...session, boxId: 'private' }, { ...session, name: 'box-007' });
    assert.deepEqual((await client.sessions(machine)).sessions, [session]);
    replies.ls.sessions = [{ ...session, id: 'other/shell' }];
    await assert.rejects(client.sessions(machine), /Unexpected/);
});

test('a changed question or selection cannot send a stale answer', async () => {
    const { client, replies, calls } = fixture();
    replies.question = { text: ['Run?'], options: [{ key: '1', label: 'yes' }], selected: '1' };
    const question = await client.question(session.id);
    replies.question.selected = '2';
    await assert.rejects(client.answer(session.id, question, '1'), /changed/);
    await assert.rejects(client.answer(session.id, question, '99'), /Invalid/);
    assert.ok(!calls.some(c => c[1] === 'answer'));
});

test('unsupported versions, malformed JSON and duplicate machines fail explicitly', async () => {
    const { fleet, client } = fixture([machine, machine]);
    await fleet.refresh();
    assert.match(fleet.error, /Unexpected/);
    client.execute = async () => 'kstudio 0.1.0';
    await fleet.refresh();
    assert.match(fleet.error, /0.3.x/);
    client.execute = async () => 'kstudio 0.3.0';
    await fleet.refresh();
    assert.match(fleet.error, /JSON/);
    assert.equal(fleet.rows.length, 0);
});

const { agentActions, runAgentAction, sameSession, withSessionLock } = require('../extensions/studio/agents');
const agent = { ...session, agent: 'claude', persistent: true, status: 'running', git: { base: 'origin/main', branch: 'main' } };

test('agent prompts stay out of shells and pull requests require a feature branch', () => {
    assert.deepEqual(agentActions({ ...agent, agent: 'shell' }), []);
    assert.deepEqual(agentActions({ ...agent, persistent: false }), []);
    assert.ok(!agentActions(agent).some(a => a.id === 'pull_request'));
    const feature = { ...agent, git: { ...agent.git, branch: 'feature' } };
    assert.ok(agentActions(feature).some(a => a.id === 'pull_request'));
    assert.ok(!sameSession(agent, feature));
    assert.ok(!sameSession(agent, { ...agent, createdAt: 'replacement' }));
});

test('messages need confirmation and CLI flags cannot consume user text', async () => {
    const { client, calls, replies } = fixture();
    replies.send = {};
    let approve = false;
    const ui = { showInputBox: () => '--demo', showWarningMessage: () => approve ? 'Send' : undefined };
    const send = () => runAgentAction(ui, client, { machine }, agent, 'Send Message', () => true, fn => fn());
    await send();
    assert.equal(calls.length, 0);
    approve = true;
    await send();
    assert.deepEqual(calls, [['session', 'send', agent.id, '--json', '--', '--demo']]);
});

test('concurrent session writes are rejected and a failed write releases its lock', async t => {
    const fs = require('node:fs/promises');
    const dir = await fs.mkdtemp(require('node:path').join(require('node:os').tmpdir(), 'studio-lock-'));
    t.after(() => fs.rmdir(dir));
    const write = fn => withSessionLock(dir, agent.id, fn);
    await assert.rejects(write(async () => {
        await assert.rejects(write(() => assert.fail('duplicate write')), /busy/);
        throw new Error('offline');
    }), /offline/);
    assert.equal(await write(() => true), true);
});

test('disconnect invalidates an in-flight connection and stale session pickers', async () => {
    const { fleet } = fixture();
    await fleet.refresh();
    const row = fleet.rows[0];
    const pending = fleet.connect(row);
    fleet.disconnect(row);
    await pending;
    assert.ok(!fleet.rows.includes(row));
    assert.deepEqual(fleet.waiting, []);
    await fleet.refresh();
    assert.equal(fleet.rows[0].connected, false);
});

test('session discovery never launches the editor as the CLI', async t => {
    const fs = require('node:fs/promises');
    const path = require('node:path');
    const dir = await fs.mkdtemp(path.join(require('node:os').tmpdir(), 'kstudio-path-'));
    const ext = process.platform === 'win32' ? '.exe' : '';
    const editor = path.join(dir, 'kstudio' + ext);
    const cli = path.join(dir, 'kstudio-cli' + ext);
    t.after(async () => {
        await Promise.all([fs.unlink(editor), fs.unlink(cli)]);
        await fs.rmdir(dir);
    });
    await fs.writeFile(editor, '', { mode: 0o700 });
    await fs.writeFile(cli, '', { mode: 0o700 });
    assert.equal(executable('', { PATH: dir }), await fs.realpath(cli));
});
