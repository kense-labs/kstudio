'use strict';

const { execFile } = require('node:child_process');
const { accessSync, constants, realpathSync, statSync } = require('node:fs');
const { delimiter, isAbsolute, join } = require('node:path');
const { homedir } = require('node:os');

function executable(configured, env = process.env) {
    const name = process.platform === 'win32' ? 'kstudio-cli.exe' : 'kstudio-cli';
    const candidates = configured ? [configured] : [
        ...String(env.PATH || '').split(delimiter).filter(isAbsolute).map(dir => join(dir, name)),
        ...(process.platform === 'darwin' ? ['/Applications/KStudio.app/Contents/MacOS/kstudio-cli'] : []),
        join(homedir(), '.local', 'bin', name)
    ];
    for (const file of candidates) {
        if (!isAbsolute(file)) continue;
        try {
            accessSync(file, constants.X_OK);
            if (statSync(file).isFile()) return realpathSync(file);
        } catch { /* Try the next installed executable. */ }
    }
    throw new Error(configured ? 'KStudio needs an executable at an absolute path.' : 'Select the KStudio CLI to get started.');
}

function run(file, args, signal) {
    return new Promise((resolve, reject) => {
        execFile(file, args, {
            cwd: homedir(), signal, timeout: 30000, maxBuffer: 4 * 1024 * 1024,
            windowsHide: true, encoding: 'utf8', shell: false
        }, (error, stdout, stderr) => {
            if (!error) return resolve(stdout);
            if (error.killed) return reject(new Error('KStudio timed out. Refresh to check the result.'));
            for (const stream of [stdout, stderr]) {
                try {
                    const detail = JSON.parse(stream).error;
                    if (detail?.message) return reject(new Error([detail.message, detail.hint].filter(Boolean).join(' · ')));
                } catch { /* Never echo command arguments or raw stderr. */ }
            }
            reject(new Error('KStudio failed (' + (error.code || error.signal || 'unknown') + ').'));
        });
    });
}

function requireShape(ok) {
    if (!ok) throw new Error('Unexpected KStudio response. Check the CLI version.');
}

function validId(value) {
    return typeof value === 'string' && !!value && !/^[-]/.test(value) && !/[\x00-\x1f/]/.test(value);
}

class Client {
    constructor(file, demo = false, execute = run) {
        this.file = file;
        this.demo = demo;
        this.execute = execute;
        this.controller = new AbortController();
    }

    dispose() { this.controller.abort(); }

    async json(args) {
        const flags = this.demo ? ['--demo', '--json'] : ['--json'];
        const split = args.indexOf('--');
        const argv = split === -1 ? [...args, ...flags] : [...args.slice(0, split), ...flags, ...args.slice(split)];
        const raw = await this.execute(this.file, argv, this.controller.signal);
        try { return JSON.parse(raw); }
        catch { throw new Error('KStudio did not return JSON. Check the CLI version.'); }
    }

    async machines() {
        const version = await this.execute(this.file, ['--version'], this.controller.signal);
        if (!/^kstudio 0\.3\.\d+\b/i.test(version.trim())) throw new Error('Studio requires the KStudio 0.3.x CLI.');
        const machines = await this.json(['machines']);
        requireShape(Array.isArray(machines) && machines.every(m => validId(m?.id) && typeof m.name === 'string' && typeof m.status === 'string'));
        requireShape(new Set(machines.map(m => m.id)).size === machines.length);
        return machines;
    }

    async sessions(machine) {
        requireShape(validId(machine.id));
        const out = await this.json(['session', 'ls', '--machine', machine.id]);
        requireShape(Array.isArray(out?.machines) && Array.isArray(out.sessions));
        const host = out.machines.find(m => m.machine_id === machine.id);
        requireShape(host && Array.isArray(host.agents));
        if (host.error) throw new Error(host.error);
        const sessions = out.sessions.filter(s => !s.boxId && !s.name?.startsWith('box-'));
        requireShape(sessions.every(s => s.machineId === machine.id && validId(s.name) && s.id === machine.id + '/' + s.name));
        return { agents: host.agents, sessions };
    }

    async workspaces() {
        const data = await this.json(['workspace', 'ls']);
        requireShape(Array.isArray(data?.workspaces));
        return data.workspaces.filter(w => w.isolation === 'host' && validId(w.id) && validId(w.machine_id));
    }

    async workspaceInfo(w) {
        const current = await this.json(['workspace', 'show', w.id]);
        requireShape(current.isolation === 'host' && current.id === w.id && current.machine_id === w.machine_id
            && current.path === w.path && current.host === w.host && current.status === w.status);
        return current;
    }

    async read(id) {
        const screen = await this.json(['session', 'read', id, '--lines', '120']);
        requireShape(screen?.session_id === id && typeof screen.text === 'string');
        return screen.text;
    }

    async question(id) {
        const q = await this.json(['session', 'question', id]);
        requireShape(Array.isArray(q?.text) && Array.isArray(q.options));
        return { text: q.text, options: q.options, selected: q.selected, confirm: q.confirm };
    }

    async answer(id, question, key) {
        if (!question.options.some(choice => choice.key === key)) throw new Error('Invalid choice.');
        if (JSON.stringify(await this.question(id)) !== JSON.stringify(question)) {
            throw new Error('The question changed. Reopen the session before answering.');
        }
        return this.json(['session', 'answer', id, key]);
    }
}

module.exports = { Client, executable };
