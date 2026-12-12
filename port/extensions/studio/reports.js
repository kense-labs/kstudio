'use strict';

const cost = n => Number.isFinite(n) ? '$' + n.toFixed(2) : 'Unpriced';
const count = n => Number.isFinite(n) ? n.toLocaleString('en-US') : '—';
const usageRow = x => [count(x.requests) + ' requests', count(x.input) + ' in', count(x.output) + ' out',
    count(x.cache_read) + ' cache reads', cost(x.cost)].join('   ');

function usageReport(machine, data) {
    if (!Array.isArray(data.models) || !Array.isArray(data.folders) || !Array.isArray(data.daily)) {
        throw new Error('Invalid usage report.');
    }
    return [
        machine.name + ' · ' + data.days + ' days',
        'Estimated API value: ' + (data.models.length ? cost(data.total_cost) : 'No priced usage') + ' · prices as of ' + data.prices_as_of,
        'This estimate excludes unpriced models. Actual billing depends on your plan.',
        ...data.errors.map(error => 'Unavailable · ' + (error.error || error.message || machine.id)),
        '', 'Models',
        ...data.models.map(x => x.tool + ' / ' + x.model + '\n  ' + usageRow(x)),
        '', 'Projects',
        ...data.folders.map(x => x.cwd + ' · ' + x.tool + '\n  ' + usageRow(x)),
        '', 'Daily estimates',
        ...data.daily.map(x => x.day + '   ' + count(x.requests) + ' requests   Claude ' + cost(x.claude) + '   Codex ' + cost(x.codex))
    ].join('\n');
}

function historyReport(item) {
    return [
        item.machine_name + ' · ' + item.name,
        item.path, item.branch || '', '',
        ...(item.history || []).map(h => [
            h.started_at + '   ' + h.by + '   ' + (h.timed_out ? 'Timed out' : h.exit_code == null ? 'Pending' : 'Exit ' + h.exit_code),
            h.command, ...(h.output_tail || []), ''
        ].join('\n'))
    ].join('\n');
}

function safeRelative(path) {
    return typeof path === 'string' && path.length > 0 && !/^[-/]|[\\:\x00-\x1f]/.test(path)
        && path.split('/').every(part => part && part !== '.' && part !== '..');
}

module.exports = { usageReport, historyReport, safeRelative };
