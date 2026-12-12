'use strict';

// A grant belongs to this window, the selected executable and a specific host.
// Dropping the connection here never stops a machine's existing terminals.
class Fleet {
    constructor(client, changed) {
        this.client = client;
        this.changed = changed;
        this.rows = [];
        this.pending = new Map();
        this.generation = 0;
        this.error = '';
    }

    dispose() {
        this.generation++;
        this.client.dispose();
    }

    async refresh() {
        const generation = ++this.generation;
        this.pending.clear();
        try {
            const machines = await this.client.machines();
            if (this.generation !== generation) return;
            const previous = this.rows;
            this.rows = machines.map(machine => {
                const old = previous.find(row => row.machine.id === machine.id && row.machine.host === machine.host);
                const connected = Boolean(machine.host && !['offline', 'disconnected', 'manual'].includes(machine.status)
                    && (old?.connected || this.client.demo));
                return { machine, connected, sessions: [], agents: [], error: '' };
            });
            this.error = '';
        } catch (error) {
            if (this.generation !== generation) return;
            this.rows = [];
            this.error = error.message;
        }
        this.changed();
        const targets = this.rows.filter(row => row.connected);
        // Bound the number of concurrent CLI processes even on a large fleet.
        const worker = async () => {
            while (targets.length && generation === this.generation) await this.connect(targets.shift());
        };
        await Promise.all([worker(), worker(), worker()]);
    }

    disconnect(row) {
        const index = this.rows.indexOf(row);
        if (index < 0) return;
        // Replace the row so a late response or an open picker cannot restore access.
        this.rows[index] = { machine: row.machine, connected: false, sessions: [], agents: [], error: '' };
        this.changed();
    }

    async connect(row) {
        if (!this.rows.includes(row)) return;
        if (this.pending.has(row)) return this.pending.get(row);
        const generation = this.generation;
        row.connected = true;
        row.error = '';
        const pending = this.client.sessions(row.machine).then(result => {
            if (generation === this.generation) Object.assign(row, result);
        }).catch(error => {
            if (generation === this.generation) Object.assign(row, { error: error.message, sessions: [], agents: [] });
        }).finally(() => {
            if (generation === this.generation) {
                this.pending.delete(row);
                this.changed();
            }
        });
        this.pending.set(row, pending);
        this.changed();
        return pending;
    }

    get waiting() {
        return this.rows.flatMap(row => row.sessions).filter(session => session.attention === 'waiting');
    }
}

module.exports = { Fleet };
