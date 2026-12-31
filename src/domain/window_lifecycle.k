namespace window_lifecycle;

import std;

// SDL3 SDL_EVENT_QUIT and SDL_EVENT_WINDOW_CLOSE_REQUESTED.
const QUIT: i64 = 256;
const CLOSE: i64 = 528;

fn close_event(kind: i64) -> bool
    ensures exact: result == (kind == QUIT || kind == CLOSE)
{
    return kind == QUIT || kind == CLOSE;
}

fn can_request_close(dialog: bool, confirmed: bool, reloading: bool) -> bool
    ensures exact: result == (!dialog && !confirmed && !reloading)
{
    return !dialog && !confirmed && !reloading;
}

fn normal_bounds(width: i64, height: i64, special: bool) -> bool
    ensures ordinary: !result || !special
    ensures width_range: !result || (width >= 800 && width <= 4096)
    ensures height_range: !result || (height >= 560 && height <= 2560)
    ensures retain: special || width < 800 || width > 4096 || height < 560 || height > 2560 || result
{
    return !special && width >= 800 && width <= 4096 && height >= 560 && height <= 2560;
}

// Keep enough of the title bar on one usable display to drag it back.
fn reachable(x: i64, y: i64, width: i64, left: i64, top: i64, w: i64, h: i64) -> bool
    requires position: x >= -3840 && x <= 7680 && y >= -2160 && y <= 4320
    requires window: width >= 800 && width <= 4096
    requires origin: left >= -2147483648 && left <= 2147483647 && top >= -2147483648 && top <= 2147483647
    requires display: w >= -2147483648 && w <= 2147483647 && h >= -2147483648 && h <= 2147483647
    ensures enough: !result || (w >= 96 && h >= 40 && y >= top && y + 40 <= top + h)
    ensures horizontal: !result || (x + 96 <= left + w && x + width >= left + 96)
    ensures preserve: w < 96 || h < 40 || y < top || y + 40 > top + h || x + 96 > left + w || x + width < left + 96 || result
{
    return w >= 96 && h >= 40 && y >= top && y + 40 <= top + h &&
           x + 96 <= left + w && x + width >= left + 96;
}


// Only a user request for a particular installed update can arm a restart.
const RESTART_CANCEL: i32 = 0;
const RESTART_WAIT: i32 = 1;
const RESTART_START: i32 = 2;
const QUIET_MS: i64 = 5000;

fn restart_action(requested: bool, current: bool, dirty: bool, blocked: bool, busy: bool, quiet: bool) -> i32
    ensures valid: result >= RESTART_CANCEL && result <= RESTART_START
    ensures cancel: (result == RESTART_CANCEL) == (!requested || !current || dirty || blocked)
    ensures wait: (result == RESTART_WAIT) == (requested && current && !dirty && !blocked && (busy || !quiet))
    ensures launch: (result == RESTART_START) == (requested && current && !dirty && !blocked && !busy && quiet)
{
    if !requested || !current || dirty || blocked { return RESTART_CANCEL; }
    if busy || !quiet { return RESTART_WAIT; }
    return RESTART_START;
}

fn idle_elapsed(started: i64, now: i64) -> bool
    requires valid: started >= -1 && now >= 0
    ensures monotone: !result || (started >= 0 && now >= started)
    ensures threshold: started < 0 || (result == (now - started >= QUIET_MS))
{
    if started < 0 || started > now { return false; }
    return now - started >= QUIET_MS;
}

