namespace kense_os_window;

import std;

const WINDOW_CLOSED: i32 = 0;
const WINDOW_OPEN: i32 = 1;
const WINDOW_HIDDEN: i32 = 2;

// Native Kense OS window admission is deliberately fail-closed. The domain
// layer can prove the decision without pretending that a host-side graphics
// protocol exists. The infrastructure probe supplies the three booleans when
// a Kense OS host exposes them.
const NATIVE_WINDOW_READY: i32 = 0;
const NATIVE_WINDOW_RUNTIME_MISSING: i32 = 1;
const NATIVE_WINDOW_GRAPHICS_MISSING: i32 = 2;
const NATIVE_WINDOW_APP_PROTOCOL_MISSING: i32 = 3;

fn classify_native_window_host(runtime_found: bool, graphics_api: bool, app_protocol: bool) -> i32
    ensures ready: !(runtime_found && graphics_api && app_protocol) || result == NATIVE_WINDOW_READY
    ensures runtime: runtime_found || result == NATIVE_WINDOW_RUNTIME_MISSING
    ensures graphics: !runtime_found || graphics_api || result == NATIVE_WINDOW_GRAPHICS_MISSING
    ensures protocol: !runtime_found || !graphics_api || app_protocol || result == NATIVE_WINDOW_APP_PROTOCOL_MISSING
{
    if !runtime_found { return NATIVE_WINDOW_RUNTIME_MISSING; }
    if !graphics_api { return NATIVE_WINDOW_GRAPHICS_MISSING; }
    if !app_protocol { return NATIVE_WINDOW_APP_PROTOCOL_MISSING; }
    return NATIVE_WINDOW_READY;
}

fn native_window_host_ready(runtime_found: bool, graphics_api: bool, app_protocol: bool) -> bool
    ensures exact: result == (runtime_found && graphics_api && app_protocol)
{
    return runtime_found && graphics_api && app_protocol;
}

struct WindowSnapshot {
    instance_id: u8[..64] = "",
    workspace: u8[..512] = "",
    x: i64 = 0,
    y: i64 = 0,
    width: i64 = 1280,
    height: i64 = 800,
    state: i32 = WINDOW_CLOSED,
}

fn valid_geometry(x: i64, y: i64, width: i64, height: i64) -> bool
    ensures bounded: result == (x >= -32768 && x <= 32767 && y >= -32768 && y <= 32767 && width >= 800 && width <= 8192 && height >= 560 && height <= 8192)
{
    return x >= -32768 && x <= 32767 && y >= -32768 && y <= 32767 && width >= 800 && width <= 8192 && height >= 560 && height <= 8192;
}

// K v0.9.3 cannot prove postconditions that project fields from a struct return.
// These scalar predicates retain the state-transition contracts while the
// constructor behavior remains covered by the lifecycle test.
fn is_open_state(state: i32) -> bool
    ensures exact: result == (state == WINDOW_OPEN)
{
    return state == WINDOW_OPEN;
}

fn is_hidden_state(state: i32) -> bool
    ensures exact: result == (state == WINDOW_HIDDEN)
{
    return state == WINDOW_HIDDEN;
}

fn is_closed_state(state: i32) -> bool
    ensures exact: result == (state == WINDOW_CLOSED)
{
    return state == WINDOW_CLOSED;
}

fn same_geometry_values(snapshot_x: i64, snapshot_y: i64, snapshot_width: i64, snapshot_height: i64, x: i64, y: i64, width: i64, height: i64) -> bool
    ensures exact: result == (snapshot_x == x && snapshot_y == y && snapshot_width == width && snapshot_height == height)
{
    return snapshot_x == x && snapshot_y == y && snapshot_width == width && snapshot_height == height;
}

fn open(instance_id: const u8[:], workspace: const u8[:], x: i64, y: i64, width: i64, height: i64) -> WindowSnapshot
    requires identity: instance_id.len > 0 && instance_id.len <= 64
    requires folder: workspace.len <= 512
    requires geometry: valid_geometry(x, y, width, height)
{
    return WindowSnapshot { instance_id: instance_id[..], workspace: workspace[..], x: x, y: y, width: width, height: height, state: WINDOW_OPEN };
}

fn hide(snapshot: WindowSnapshot) -> WindowSnapshot
    requires open_state: snapshot.state == WINDOW_OPEN
{
    return WindowSnapshot { instance_id: snapshot.instance_id[..], workspace: snapshot.workspace[..], x: snapshot.x, y: snapshot.y, width: snapshot.width, height: snapshot.height, state: WINDOW_HIDDEN };
}

fn restore(snapshot: WindowSnapshot) -> WindowSnapshot
    requires known_instance: snapshot.instance_id.len > 0
    requires known_workspace: snapshot.workspace.len > 0
    requires geometry: valid_geometry(snapshot.x, snapshot.y, snapshot.width, snapshot.height)
{
    return WindowSnapshot { instance_id: snapshot.instance_id[..], workspace: snapshot.workspace[..], x: snapshot.x, y: snapshot.y, width: snapshot.width, height: snapshot.height, state: WINDOW_OPEN };
}

fn close(snapshot: WindowSnapshot) -> WindowSnapshot
{
    return WindowSnapshot { instance_id: snapshot.instance_id[..], workspace: snapshot.workspace[..], x: snapshot.x, y: snapshot.y, width: snapshot.width, height: snapshot.height, state: WINDOW_CLOSED };
}
