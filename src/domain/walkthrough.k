// Two built-in welcome categories. The original five preference keys retain
// their original meanings, including the three legacy-only actions.
namespace walkthrough;

import std;

const SETUP: i64 = 0;
const FUNDAMENTALS: i64 = 1;
const THEME: i64 = 0;
const VIDEO: i64 = 1;
const EXTENSIONS: i64 = 2;
const TERMINAL: i64 = 3;
const DEBUGGING: i64 = 4;
const SOURCE_CONTROL: i64 = 5;
const TASKS: i64 = 6;
const SHORTCUTS: i64 = 7;
const TRUST: i64 = 8;

struct Progress {
    extra: bool[7] = [false; 7],
    hidden: bool[2] = [false; 2],
}

struct Page {
    category: i64 = -1,
    selected: i64 = -1,
    previous: i64 = -1,
}

fn contains(category: i64, step: i64) -> bool
    ensures setup: category != 0 || result == (step >= 0 && step < 2)
    ensures basics: category != 1 || result == (step >= 2 && step < 9)
    ensures valid: !result || (category >= 0 && category < 2 && step >= 0 && step < 9)
{
    if category == SETUP { return step >= THEME && step <= VIDEO; }
    return category == FUNDAMENTALS && step >= EXTENSIONS && step <= TRUST;
}

fn total(category: i64) -> i64
    ensures sizes: (category != 0 || result == 2) && (category != 1 || result == 7)
    ensures invalid: category == 0 || category == 1 || result == 0
{
    if category == SETUP { return 2; }
    if category == FUNDAMENTALS { return 7; }
    return 0;
}

fn extra_index(step: i64) -> i64
    ensures bounds: result >= -1 && result < 7
    ensures legacy: (result == -1) == (step < 1 || step == 3 || step >= 9)
    ensures first: step < 1 || step > 2 || result == step - 1
    ensures last: step < 4 || step > 8 || result == step - 2
{
    if step == VIDEO || step == EXTENSIONS { return step - 1; }
    if step >= DEBUGGING && step <= TRUST { return step - 2; }
    return -1;
}

fn completed(progress: const Progress&, legacy: const bool[:], step: i64) -> bool {
    if legacy.len != 5 { return false; }
    if step == THEME { return legacy[0]; }
    if step == TERMINAL { return legacy[3]; }
    let index = extra_index(step);
    return index >= 0 && progress.extra[index];
}

fn count(progress: const Progress&, legacy: const bool[:], category: i64) -> i64
    ensures bounded: result >= 0 && result <= 7
    ensures setup: category != 0 || result <= 2
    ensures invalid: category == 0 || category == 1 || result == 0
{
    if legacy.len != 5 { return 0; }
    if category == SETUP {
        let theme = legacy[0];
        let video = progress.extra[0];
        if theme && video { return 2; }
        if theme || video { return 1; }
        return 0;
    }
    if category != FUNDAMENTALS { return 0; }
    // Count the terminal preference once, alongside the six steps added
    // with this category. The folder, verify and palette flags are unrelated.
    let marks: bool[7] = [progress.extra[1], legacy[3], progress.extra[2],
                          progress.extra[3], progress.extra[4], progress.extra[5], progress.extra[6]];
    var done: i64 = 0;
    var offset: i64 = 0;
    while offset < 7
        invariant offset >= 0 && offset <= 7 && done >= 0 && done <= offset
        decreases 7 - offset
    {
        if marks[offset] { done += 1; }
        offset += 1;
    }
    return done;
}

fn select_category(page: Page&, progress: const Progress&, legacy: const bool[:], category: i64, previous: i64 = -1) {
    if total(category) == 0 { return; }
    page.previous = if previous == SETUP && category == FUNDAMENTALS { SETUP } else { -1 };
    page.category = category;
    page.selected = if category == SETUP { THEME } else { EXTENSIONS };
    for step in 9 {
        if contains(category, step) && !completed(progress, legacy, step) {
            page.selected = step;
            break;
        }
    }
}

fn set_complete(progress: Progress&, legacy: bool[:], category: i64, step: i64, value: bool) {
    if !contains(category, step) || legacy.len != 5 { return; }
    if step == THEME {
        legacy[0] = value;
    } else if step == TERMINAL {
        legacy[3] = value;
    } else {
        let index = extra_index(step);
        if index < 0 { return; }
        progress.extra[index] = value;
    }
    if value && count(progress, legacy, category) == total(category) { progress.hidden[category] = true; }
}
