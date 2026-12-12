'use strict';

// These actions submit prompts through KStudio. Never type them into an arbitrary shell.
function agentActions(session) {
    if (!session.persistent || !session.agent || session.agent === 'shell' || session.status !== 'running') return [];
    const actions = [{ id: 'recap', label: 'Summarize Session' }];
    const git = session.git;
    if (!git) return actions;
    actions.push(
        { id: 'review', label: 'Review Changes With Agent' },
        { id: 'commit', label: 'Commit Changes' },
        { id: 'commit_push', label: 'Commit and Push' }
    );
    if (git.branch && git.branch !== '(detached)' && git.base?.replace(/^[^/]+\//, '') !== git.branch) {
        actions.push(
            { id: 'pull_request', label: 'Create or Update Pull Request' },
            { id: 'conflicts', label: 'Resolve Conflicts' }
        );
    }
    if (['open', 'draft'].includes(git.pull?.state)) {
        actions.push({ id: 'fix_comments', label: 'Address Review Comments and Push' });
    }
    return actions;
}

function sameSession(previous, next) {
    return !!next && ['id', 'machineId', 'createdAt', 'agent', 'cwd', 'status'].every(k => previous[k] === next[k])
        && previous.git?.branch === next.git?.branch && previous.git?.root === next.git?.root;
}

// All windows of one profile share this directory. Never queue a second answer.
async function withSessionLock(directory, id, action) {
    const fs = require('node:fs/promises');
    const hash = require('node:crypto').createHash('sha256').update(id).digest('hex');
    const path = require('node:path').join(directory, hash + '.lock');
    await fs.mkdir(directory, { recursive: true });
    try {
        await fs.writeFile(path, String(process.pid), { flag: 'wx', mode: 0o600 });
    } catch (error) {
        if (error.code !== 'EEXIST') throw error;
        throw new Error('Session busy. If all other windows have closed after a crash, remove ' + path);
    }
    try { return await action(); }
    finally { await fs.unlink(path); }
}

async function runAgentAction(window, client, row, session, action, current, mutate) {
    const id = session.id;
    let args, summary, verb;
    if (action === 'Send Message') {
        const text = await window.showInputBox({ title: 'Message · ' + id, prompt: 'Sent as terminal input. Do not enter secrets.' });
        if (!text?.trim()) return;
        args = ['send', id, '--', text];
        summary = text;
        verb = 'Send';
    } else if (action === 'Agent Action') {
        const choice = await window.showQuickPick(agentActions(session), { title: 'Agent Action · ' + id });
        if (!choice) return;
        args = ['do', id, choice.id];
        summary = 'Submit the KStudio prompt for “' + choice.label + '” to this agent. It may act immediately.';
        verb = choice.label;
    } else if (action === 'Hand Off') {
        const agents = row.agents.filter(a => a !== 'shell' && a !== session.agent);
        if (!agents.length) return window.showInformationMessage('No other agent CLI detected on this machine.');
        const agent = await window.showQuickPick(agents, { title: 'Hand Off on ' + row.machine.name });
        if (!agent) return;
        const mode = await window.showQuickPick(['Keep Original Session', 'End Original Session'], { title: 'After Handoff' });
        if (!mode) return;
        args = ['handoff', id, agent, ...(mode === 'Keep Original Session' ? ['--keep'] : [])];
        summary = 'Write a handoff note from the transcript or terminal and Git state, then start ' + agent + ' in the same directory. ' + mode + '.';
        verb = 'Hand Off';
    } else return;
    if (!current()) return;
    const ok = await window.showWarningMessage(verb + ' · ' + id + '?', {
        modal: true, detail: [session.cwd, session.git?.branch, summary].filter(Boolean).join('\n')
    }, verb);
    if (ok !== verb || !current()) return;
    const result = await mutate(() => client.json(['session', ...args]));
    if (result.warnings?.length) window.showWarningMessage(result.warnings.join('\n'));
    return true;
}

module.exports = { agentActions, sameSession, runAgentAction, withSessionLock };
