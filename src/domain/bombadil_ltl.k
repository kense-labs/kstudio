// KStudio Domain Layer: Bombadil-Style Finite-Trace LTL Temporal Property Monitor & Shrinker.
// Evaluates `Always`, `Never`, `Implies(A => EventuallyWithin(B, k))`, and `StepInvariant` over
// autonomous UI exploration traces, plus deterministic PRNG & ddmin counterexample chunk bounds.
// Pure domain module formally verified via `k verify --solver builtin`.

namespace bombadil_ltl;

import std;

const LTL_OK:       i32 = 0;
const LTL_PENDING:  i32 = 1;
const LTL_VIOLATED: i32 = 2;

// Monitor for `Always(trigger => EventuallyWithin(goal, deadline_steps))`
struct ObligationMonitor {
    active:          bool = false,
    remaining_steps: i64  = 0,
    deadline_steps:  i64  = 10,
    triggered_count: i64  = 0,
    satisfied_count: i64  = 0,
    violated:        bool = false,
    violated_step:   i64  = -1,
}

fn monitor_init(deadline: i64) -> ObligationMonitor
    requires deadline >= 1 && deadline <= 1000
    ensures !result.active && !result.violated && result.deadline_steps == deadline
{
    return ObligationMonitor { deadline_steps: deadline, .. };
}

fn eval_obligation_transition(violated: bool, active: bool, rem: i64, trigger: bool, goal: bool) -> i32
    requires rem >= 0 && rem <= 1000
    ensures result == LTL_OK || result == LTL_PENDING || result == LTL_VIOLATED
    ensures !violated || (result == LTL_VIOLATED)
    ensures (!violated && goal && (active || trigger)) == false || (result == LTL_OK)
{
    if violated { return LTL_VIOLATED; }
    let now_active = active || trigger;
    if !now_active { return LTL_OK; }
    if goal { return LTL_OK; }
    if active && rem <= 0 { return LTL_VIOLATED; }
    return LTL_PENDING;
}

fn monitor_step(m: ObligationMonitor&, step_idx: i64, trigger: bool, goal: bool) -> i32 {
    if m.violated { return LTL_VIOLATED; }
    let eff_rem = if m.remaining_steps < 0 { 0 } else if m.remaining_steps > 1000 { 1000 } else { m.remaining_steps };
    let next_st = eval_obligation_transition(m.violated, m.active, eff_rem, trigger, goal);
    if trigger && !m.active {
        m.active = true;
        m.remaining_steps = m.deadline_steps;
        if m.triggered_count < 1000000000 { m.triggered_count += 1; }
    }
    if next_st == LTL_OK {
        if m.active && goal {
            m.active = false;
            m.remaining_steps = 0;
            if m.satisfied_count < 1000000000 { m.satisfied_count += 1; }
        }
        return LTL_OK;
    }
    if next_st == LTL_VIOLATED {
        m.violated = true;
        m.violated_step = step_idx;
        return LTL_VIOLATED;
    }
    if m.remaining_steps > 0 { m.remaining_steps -= 1; }
    return LTL_PENDING;
}

// End-of-trace check: any unresolved obligation that was triggered and never satisfied is a liveness violation.
fn monitor_finalize(m: ObligationMonitor&, final_step: i64) -> i32
    requires final_step >= 0
    ensures result == LTL_OK || result == LTL_VIOLATED
    ensures (result == LTL_VIOLATED) == m.violated
{
    if m.violated { return LTL_VIOLATED; }
    if m.active {
        m.violated = true;
        m.violated_step = final_step;
        return LTL_VIOLATED;
    }
    return LTL_OK;
}

// Evaluate an immediate safety invariant (`Always(cond)`)
fn check_always(violated_so_far: bool, cond: bool) -> bool
    ensures result == (violated_so_far || !cond)
{
    return violated_so_far || !cond;
}

// Deterministic SplitMix-style PRNG step for reproducible Bombadil action exploration seeds
fn next_rng_u64(state: u64) -> u64 {
    var x = state + 0x9E3779B97F4A7C15;
    x = (x ^ (x >> 30)) * 0xBF58476D1CE4E5B9;
    x = (x ^ (x >> 27)) * 0x94D049BB133111EB;
    return x ^ (x >> 31);
}

// Bounded index picker from RNG output
fn pick_bounded(rng_val: u64, count: i64) -> i64
    requires count >= 1 && count <= 100000
    ensures result >= 0 && result < count
{
    let m = (rng_val % (count as u64)) as i64;
    if m < 0 { return 0; }
    if m >= count { return count - 1; }
    return m;
}

// Linearly verified chunk-range clamping for Delta-Debugging (ddmin) trace shrinking
fn clamp_chunk_start(raw_start: i64, total_len: i64) -> i64
    requires total_len >= 1 && total_len <= 1000000
    ensures result >= 0 && result < total_len
{
    if raw_start < 0 { return 0; }
    if raw_start >= total_len { return total_len - 1; }
    return raw_start;
}

fn clamp_chunk_end(start: i64, raw_end: i64, total_len: i64) -> i64
    requires total_len >= 1 && total_len <= 1000000 && start >= 0 && start < total_len
    ensures result > start && result <= total_len
{
    if raw_end <= start { return start + 1; }
    if raw_end > total_len { return total_len; }
    return raw_end;
}

fn ddmin_chunk_start(total_len: i64, granularity: i64, chunk_idx: i64) -> i64 {
    if total_len <= 1 || granularity < 2 || chunk_idx <= 0 { return 0; }
    let base = total_len / granularity;
    return clamp_chunk_start(chunk_idx * base, total_len);
}

fn ddmin_chunk_end(total_len: i64, granularity: i64, chunk_idx: i64) -> i64 {
    if total_len <= 1 || granularity < 2 { return 1; }
    let start = ddmin_chunk_start(total_len, granularity, chunk_idx);
    if chunk_idx + 1 >= granularity { return total_len; }
    let base = total_len / granularity;
    return clamp_chunk_end(start, (chunk_idx + 1) * base, total_len);
}
