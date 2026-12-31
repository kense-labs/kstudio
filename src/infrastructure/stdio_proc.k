// KStudio Infrastructure Layer: Pure-K Zero-Deadlock Bidirectional Stdio Subprocess Transport.
// Uses POSIX `pipe()` + `posix_spawn` on macOS/Linux and dynamic Win32
// kernel32 pipes + CreateProcessW on Windows. It never calls raw `fork()`
// after GPU/window init and powers persistent LSP, DAP and the Windows
// redirected terminal transport.

namespace stdio_proc;

import std;
import src.infrastructure.worker_lifetime;
import ffi;
import os;

const F_GETFL:    i32 = 3;
const F_SETFL:    i32 = 4;
const O_NONBLOCK: i32 = 4;
const WNOHANG:    i32 = 1;
const SIGTERM:    i32 = 15;
const SIGKILL:    i32 = 9;
const POLLIN:     i16 = 0x0001;
const WIN_HANDLE_FLAG_INHERIT: u32 = 0x00000001;
const WIN_STARTF_USESTDHANDLES: u32 = 0x00000100;
const WIN_CREATE_NO_WINDOW: u32 = 0x08000000;
const WIN_WAIT_TIMEOUT: u32 = 258;
const WIN_STILL_ACTIVE: u32 = 259;
const WIN_PROCESS_QUERY_LIMITED_INFORMATION: u32 = 0x1000;

extern ptr fn call_i32_1u(fp: u64, a: u64) -> i32;
extern ptr fn call_i32_1i(fp: u64, a: i32) -> i32;
extern ptr fn call_i32_2i(fp: u64, a: i32, b: i32) -> i32;
extern ptr fn call_i32_3i(fp: u64, a: i32, b: i32, c: i32) -> i32;
extern ptr fn call_i32_i_u_i(fp: u64, a: i32, b: u64, c: i32) -> i32;
extern ptr fn call_i32_u_2i(fp: u64, a: u64, b: i32, c: i32) -> i32;
extern ptr fn call_i32_u_i(fp: u64, a: u64, b: i32) -> i32;
extern ptr fn call_i32_2u(fp: u64, a: u64, b: u64) -> i32;
extern ptr fn call_i32_3u(fp: u64, a: u64, b: u64, c: u64) -> i32;
extern ptr fn call_i32_4u(fp: u64, a: u64, b: u64, c: u64, d: u64) -> i32;
extern ptr fn call_i32_5u(fp: u64, a: u64, b: u64, c: u64, d: u64, e: u64) -> i32;
extern ptr fn call_i32_6u(fp: u64, a: u64, b: u64, c: u64, d: u64, e: u64, f: u64) -> i32;
extern ptr fn call_i32_10u(fp: u64, a: u64, b: u64, c: u64, d: u64, e: u64, f: u64, g: u64, h: u64, i: u64, j: u64) -> i32;
extern ptr fn call_u64_3u(fp: u64, a: u64, b: u64, c: u64) -> u64;
extern ptr fn call_u64_0_env(fp: u64) -> u64;
extern ptr fn call_i64_i_u_u(fp: u64, fd: i32, buf: u64, cnt: u64) -> i64;
extern ptr fn call_i32_u_u_i(fp: u64, a: u64, b: u32, c: i32) -> i32;

extern ptr fn call_i32_1u32(fp: u64, a: u32) -> i32;

struct ProcApi {
    loaded:        bool = false,
    fn_pipe:       u64  = 0,
    fn_close:      u64  = 0,
    fn_read:       u64  = 0,
    fn_write:      u64  = 0,
    fn_fcntl:      u64  = 0,
    fn_poll:       u64  = 0,
    fn_usleep:     u64  = 0,
    fn_kill:       u64  = 0,
    fn_waitpid:    u64  = 0,
    fn_fa_init:    u64  = 0,
    fn_fa_destroy: u64  = 0,
    fn_fa_dup2:    u64  = 0,
    fn_fa_close:   u64  = 0,
    fn_fa_chdir:   u64  = 0,
    fn_attr_init:  u64  = 0,
    fn_attr_dest:  u64  = 0,
    fn_spawn:      u64  = 0,
    fn_spawnp:     u64  = 0,
    windows:       bool = false,
    fn_create_pipe:       u64 = 0,
    fn_set_handle_info:   u64 = 0,
    fn_create_process:    u64 = 0,
    fn_create_process_w:  u64 = 0,
    fn_read_file:         u64 = 0,
    fn_write_file:        u64 = 0,
    fn_peek_named_pipe:   u64 = 0,
    fn_wait_single:       u64 = 0,
    fn_get_exit_code:     u64 = 0,
    fn_close_handle:      u64 = 0,
    fn_terminate_process: u64 = 0,
    fn_open_process:      u64 = 0,
    fn_sleep:             u64 = 0,
}

var g_api = ProcApi { .. };

fn process_library() -> u64 {
    var name: u8[>..] = [];
    var os_name: u8[>..] = [];
    if host_os(os_name) && os_name[..] == "linux" { name.append("libc.so.6"); }
    else if host_os(os_name) && (os_name[..] == "windows" || os_name[..] == "win32") { name.append("msvcrt.dll"); }
    else { name.append("/usr/lib/libSystem.B.dylib"); }
    return ffi::dlopen(name[..]);
}

fn parent_environment() -> u64 {
    let lib = process_library();
    if lib == 0 { return 0; }
    var os_name: u8[>..] = [];
    if host_os(os_name) && os_name[..] == "linux" {
        let symbol = ffi::dlsym(lib, "environ");
        if symbol != 0 { return ffi::load_u64(symbol); }
        return 0;
    }
    let fn_env = ffi::dlsym(lib, "_NSGetEnviron");
    if fn_env == 0 { return 0; }
    let pointer = call_u64_0_env(fn_env);
    if pointer == 0 { return 0; }
    return ffi::load_u64(pointer);
}

fn ensure_api() -> bool {
    if g_api.loaded {
        if g_api.windows {
            return g_api.fn_create_pipe != 0 &&
                   (g_api.fn_create_process != 0 || g_api.fn_create_process_w != 0) &&
                   g_api.fn_read_file != 0 && g_api.fn_write_file != 0 &&
                   g_api.fn_set_handle_info != 0 &&
                   g_api.fn_peek_named_pipe != 0 && g_api.fn_wait_single != 0 &&
                   g_api.fn_get_exit_code != 0 && g_api.fn_close_handle != 0 &&
                   g_api.fn_terminate_process != 0;
        }
        return g_api.fn_pipe != 0 && g_api.fn_spawnp != 0;
    }
    g_api.loaded = true;
    if is_windows_host() {
        let lib = ffi::dlopen("kernel32.dll");
        if lib == 0 { return false; }
        g_api.windows = true;
        g_api.fn_create_pipe       = ffi::dlsym(lib, "CreatePipe");
        g_api.fn_set_handle_info   = ffi::dlsym(lib, "SetHandleInformation");
        g_api.fn_create_process    = ffi::dlsym(lib, "CreateProcessA");
        g_api.fn_create_process_w  = ffi::dlsym(lib, "CreateProcessW");
        g_api.fn_read_file         = ffi::dlsym(lib, "ReadFile");
        g_api.fn_write_file        = ffi::dlsym(lib, "WriteFile");
        g_api.fn_peek_named_pipe   = ffi::dlsym(lib, "PeekNamedPipe");
        g_api.fn_wait_single       = ffi::dlsym(lib, "WaitForSingleObject");
        g_api.fn_get_exit_code     = ffi::dlsym(lib, "GetExitCodeProcess");
        g_api.fn_close_handle      = ffi::dlsym(lib, "CloseHandle");
        g_api.fn_terminate_process = ffi::dlsym(lib, "TerminateProcess");
        g_api.fn_open_process      = ffi::dlsym(lib, "OpenProcess");
        g_api.fn_sleep             = ffi::dlsym(lib, "Sleep");
        return g_api.fn_create_pipe != 0 &&
               (g_api.fn_create_process != 0 || g_api.fn_create_process_w != 0) &&
               g_api.fn_read_file != 0 && g_api.fn_write_file != 0 &&
               g_api.fn_set_handle_info != 0 &&
               g_api.fn_peek_named_pipe != 0 && g_api.fn_wait_single != 0 &&
               g_api.fn_get_exit_code != 0 && g_api.fn_close_handle != 0 &&
               g_api.fn_terminate_process != 0;
    }
    let lib = process_library();
    if lib == 0 { return false; }
    g_api.fn_pipe       = ffi::dlsym(lib, "pipe");
    g_api.fn_close      = ffi::dlsym(lib, "close");
    g_api.fn_read       = ffi::dlsym(lib, "read");
    g_api.fn_write      = ffi::dlsym(lib, "write");
    g_api.fn_fcntl      = ffi::dlsym(lib, "fcntl");
    g_api.fn_poll       = ffi::dlsym(lib, "poll");
    g_api.fn_usleep     = ffi::dlsym(lib, "usleep");
    g_api.fn_kill       = ffi::dlsym(lib, "kill");
    g_api.fn_waitpid    = ffi::dlsym(lib, "waitpid");
    g_api.fn_fa_init    = ffi::dlsym(lib, "posix_spawn_file_actions_init");
    g_api.fn_fa_destroy = ffi::dlsym(lib, "posix_spawn_file_actions_destroy");
    g_api.fn_fa_dup2    = ffi::dlsym(lib, "posix_spawn_file_actions_adddup2");
    g_api.fn_fa_close   = ffi::dlsym(lib, "posix_spawn_file_actions_addclose");
    g_api.fn_fa_chdir   = ffi::dlsym(lib, "posix_spawn_file_actions_addchdir_np");
    g_api.fn_attr_init  = ffi::dlsym(lib, "posix_spawnattr_init");
    g_api.fn_attr_dest  = ffi::dlsym(lib, "posix_spawnattr_destroy");
    g_api.fn_spawn      = ffi::dlsym(lib, "posix_spawn");
    g_api.fn_spawnp     = ffi::dlsym(lib, "posix_spawnp");
    return g_api.fn_pipe != 0 && g_api.fn_spawnp != 0;
}

struct StdioProc {
    pid:       i32  = -1,
    stdin_fd:  i32  = -1,
    stdout_fd: i32  = -1,
    stderr_fd: i32  = -1,
    alive:     bool = false,
    win_process: u64 = 0,
    win_stdin:   u64 = 0,
    win_stdout:  u64 = 0,
    win_stderr:  u64 = 0,
}

fn sleep_ms(ms: i32) {
    if ms <= 0 || !ensure_api() { return; }
    if g_api.windows {
        if g_api.fn_sleep != 0 { let _ = call_i32_1u(g_api.fn_sleep, ms as! u64); }
        return;
    }
    if g_api.fn_usleep == 0 { return; }
    let _ = call_i32_1u32(g_api.fn_usleep, (ms * 1000) as! u32);
}

fn cstr_buf(s: const u8[:], out: u8[>..]&) {
    out.clear();
    out.append(s);
    out.push(0);
}

// Encode a valid UTF-8 K string as a mutable little-endian UTF-16 buffer for
// the native Windows wide process API. Returning false keeps the ANSI fallback
// available for malformed legacy byte strings.
fn utf8_to_utf16le(s: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    var i: i64 = 0;
    while i < s.len {
        let b0 = s[i] as! u32;
        if b0 == 0 { return false; }
        var cp: u32 = 0;
        var need: i64 = 0;
        if b0 < 0x80 { cp = b0; }
        else if b0 >= 0xC2 && b0 <= 0xDF { cp = b0 & 0x1F; need = 1; }
        else if b0 >= 0xE0 && b0 <= 0xEF { cp = b0 & 0x0F; need = 2; }
        else if b0 >= 0xF0 && b0 <= 0xF4 { cp = b0 & 0x07; need = 3; }
        else { return false; }
        if i + need >= s.len { return false; }
        for j in 1..(need + 1) {
            let bj = s[i + j] as! u32;
            if bj < 0x80 || bj > 0xBF { return false; }
            cp = (cp << 6) | (bj & 0x3F);
        }
        if (need == 1 && cp < 0x80) || (need == 2 && cp < 0x800) ||
           (need == 3 && cp < 0x10000) || cp > 0x10FFFF ||
           (cp >= 0xD800 && cp <= 0xDFFF) { return false; }
        if cp <= 0xFFFF {
            out.push((cp & 0xFF) as! u8);
            out.push(((cp >> 8) & 0xFF) as! u8);
        } else {
            let n = cp - 0x10000;
            let hi = 0xD800 + (n >> 10);
            let lo = 0xDC00 + (n & 0x3FF);
            out.push((hi & 0xFF) as! u8); out.push(((hi >> 8) & 0xFF) as! u8);
            out.push((lo & 0xFF) as! u8); out.push(((lo >> 8) & 0xFF) as! u8);
        }
        i += need + 1;
    }
    out.push(0); out.push(0);
    return true;
}

fn set_nonblock(fd: i32) {
    if fd < 0 || g_api.fn_fcntl == 0 { return; }
    let fl = call_i32_3i(g_api.fn_fcntl, fd, F_GETFL, 0);
    if fl >= 0 {
        let _ = call_i32_3i(g_api.fn_fcntl, fd, F_SETFL, fl | O_NONBLOCK);
    }
}

fn is_windows_host() -> bool {
    var os_name: u8[>..] = [];
    return host_os(os_name) && (os_name[..] == "windows" || os_name[..] == "win32");
}

fn copy_executable_if_exists(candidate: const u8[:], out: u8[..256]&) -> bool {
    if os::file_exists(candidate) {
        let n = if candidate.len > 256 { 256 } else { candidate.len };
        out.clear();
        out.append(candidate[0..n]);
        return true;
    }
    if is_windows_host() && !ends_with(candidate, ".exe") {
        var exe: u8[>..] = [];
        exe.append(candidate);
        exe.append(".exe");
        if os::file_exists(exe[..]) {
            let n = if exe.len > 256 { 256 } else { exe.len };
            out.clear();
            out.append(exe[0..n]);
            return true;
        }
    }
    return false;
}

// Resolve executable binary name against the host's conventional tool paths or PATH.
fn resolve_executable(cmd: const u8[:], out: u8[..256]&) -> bool {
    out.clear();
    if cmd.len == 0 { return false; }
    let windows = is_windows_host();
    let absolute = cmd[0] == '/' || (windows && cmd.len >= 2 && cmd[1] == ':') ||
                   (windows && cmd[0] == '\\');
    if absolute {
        return copy_executable_if_exists(cmd, out);
    }
    var home: u8[>..] = [];
    if !windows && env("HOME", home) && home.len > 0 {
        var c1: u8[>..] = [];
        c1.append(home[..]);
        c1.append("/.local/bin/");
        c1.append(cmd);
        if copy_executable_if_exists(c1[..], out) { return true; }
        var c2: u8[>..] = [];
        c2.append(home[..]);
        c2.append("/.cargo/bin/");
        c2.append(cmd);
        if copy_executable_if_exists(c2[..], out) { return true; }
    }
    if !windows {
        let prefixes = ["/opt/homebrew/bin/", "/usr/local/bin/", "/usr/bin/", "/bin/"];
        for p in prefixes {
            var cand: u8[>..] = [];
            cand.append(p);
            cand.append(cmd);
            if copy_executable_if_exists(cand[..], out) { return true; }
        }
    }
    var path_v: u8[>..] = [];
    if env("PATH", path_v) && path_v.len > 0 {
        let delimiter: u8 = if windows { ';' } else { ':' };
        let separator: u8 = if windows { '\\' } else { '/' };
        var i: i64 = 0;
        while i < path_v.len {
            var e = i;
            while e < path_v.len && path_v[e] != delimiter { e += 1; }
            if e > i {
                var cand: u8[>..] = [];
                cand.append(path_v[i..e]);
                if cand[cand.len - 1] != '/' && cand[cand.len - 1] != '\\' { cand.push(separator); }
                cand.append(cmd);
                if copy_executable_if_exists(cand[..], out) { return true; }
            }
            i = e + 1;
        }
    }
    return false;
}

fn win_close_handle(handle: u64) {
    if handle != 0 && g_api.fn_close_handle != 0 {
        let _ = call_i32_1u(g_api.fn_close_handle, handle);
    }
}

fn win_append_arg(out: u8[>..]&, arg: const u8[:]) {
    var quote = arg.len == 0;
    var i: i64 = 0;
    while i < arg.len {
        if arg[i] == ' ' || arg[i] == '\t' || arg[i] == '"' { quote = true; }
        i += 1;
    }
    if quote { out.push('"'); }
    i = 0;
    var backslashes: i64 = 0;
    while i < arg.len {
        if arg[i] == '\\' {
            backslashes += 1;
            i += 1;
            continue;
        }
        if arg[i] == '"' {
            // CommandLineToArgvW treats backslashes before a quote as escape
            // syntax. Double the run and add one escaping slash.
            for _ in (backslashes * 2 + 1) { out.push('\\'); }
            out.push('"');
            backslashes = 0;
            i += 1;
            continue;
        }
        for _ in backslashes { out.push('\\'); }
        backslashes = 0;
        out.push(arg[i]);
        i += 1;
    }
    if quote {
        // Trailing slashes would otherwise escape the closing quote.
        for _ in (backslashes * 2) { out.push('\\'); }
        out.push('"');
    } else {
        for _ in backslashes { out.push('\\'); }
    }
}

fn win_create_pipe_pair(read_b: u8[8]&, write_b: u8[8]&, sa_p: u64) -> bool {
    return call_i32_4u(g_api.fn_create_pipe, ffi::slice_ptr(read_b[..]),
                       ffi::slice_ptr(write_b[..]), sa_p, 0) != 0;
}

fn win_close_pipe_pair(read_b: u8[8]&, write_b: u8[8]&) {
    win_close_handle(ffi::load_u64(ffi::slice_ptr(read_b[..])));
    win_close_handle(ffi::load_u64(ffi::slice_ptr(write_b[..])));
}

fn win_spawn_command(
    p: StdioProc&,
    resolved: const u8[:],
    command_line: u8[>..]&,
    cwd: const u8[:],
) -> bool {
    var in_r_b: u8[8] = [0; 8];
    var in_w_b: u8[8] = [0; 8];
    var out_r_b: u8[8] = [0; 8];
    var out_w_b: u8[8] = [0; 8];
    var err_r_b: u8[8] = [0; 8];
    var err_w_b: u8[8] = [0; 8];
    var sa_b: u8[24] = [0; 24];
    let sa_p = ffi::slice_ptr(sa_b[..]);
    ffi::store_u32(sa_p, 24);
    ffi::store_u32(sa_p + 16, 1);
    if !win_create_pipe_pair(in_r_b, in_w_b, sa_p) {
        win_close_pipe_pair(in_r_b, in_w_b);
        return false;
    }
    if !win_create_pipe_pair(out_r_b, out_w_b, sa_p) {
        win_close_pipe_pair(in_r_b, in_w_b);
        win_close_pipe_pair(out_r_b, out_w_b);
        return false;
    }
    if !win_create_pipe_pair(err_r_b, err_w_b, sa_p) {
        win_close_pipe_pair(in_r_b, in_w_b);
        win_close_pipe_pair(out_r_b, out_w_b);
        win_close_pipe_pair(err_r_b, err_w_b);
        return false;
    }
    let in_r = ffi::load_u64(ffi::slice_ptr(in_r_b[..]));
    let in_w = ffi::load_u64(ffi::slice_ptr(in_w_b[..]));
    let out_r = ffi::load_u64(ffi::slice_ptr(out_r_b[..]));
    let out_w = ffi::load_u64(ffi::slice_ptr(out_w_b[..]));
    let err_r = ffi::load_u64(ffi::slice_ptr(err_r_b[..]));
    let err_w = ffi::load_u64(ffi::slice_ptr(err_w_b[..]));
    let clear_inherit = call_i32_3u(g_api.fn_set_handle_info, in_w, WIN_HANDLE_FLAG_INHERIT, 0) != 0;
    let clear_out = call_i32_3u(g_api.fn_set_handle_info, out_r, WIN_HANDLE_FLAG_INHERIT, 0) != 0;
    let clear_err = call_i32_3u(g_api.fn_set_handle_info, err_r, WIN_HANDLE_FLAG_INHERIT, 0) != 0;
    if !clear_inherit || !clear_out || !clear_err {
        win_close_pipe_pair(in_r_b, in_w_b);
        win_close_pipe_pair(out_r_b, out_w_b);
        win_close_pipe_pair(err_r_b, err_w_b);
        return false;
    }

    var si_b: u8[104] = [0; 104];
    var pi_b: u8[24] = [0; 24];
    let si_p = ffi::slice_ptr(si_b[..]);
    let pi_p = ffi::slice_ptr(pi_b[..]);
    ffi::store_u32(si_p, 104);
    ffi::store_u32(si_p + 60, WIN_STARTF_USESTDHANDLES);
    ffi::store_u64(si_p + 80, in_r);
    ffi::store_u64(si_p + 88, out_w);
    ffi::store_u64(si_p + 96, err_w);
    var app_b: u8[>..] = [];
    cstr_buf(resolved, app_b);
    var cwd_b: u8[>..] = [];
    var cwd_p: u64 = 0;
    if cwd.len > 0 && os::is_dir(cwd) {
        cstr_buf(cwd, cwd_b);
        cwd_p = ffi::slice_ptr(cwd_b[..]);
    }
    var ok = false;
    // Prefer the wide Win32 entry point so non-ASCII workspace and executable
    // paths survive the host boundary. Keep CreateProcessA as a compatibility
    // fallback for legacy environments and malformed byte strings.
    if g_api.fn_create_process_w != 0 {
        var app_w: u8[>..] = [];
        var cmd_w: u8[>..] = [];
        var cwd_w: u8[>..] = [];
        let app_w_ok = utf8_to_utf16le(resolved, app_w);
        let cmd_w_ok = utf8_to_utf16le(command_line[..], cmd_w);
        var cwd_w_ok = true;
        var cwd_wp: u64 = 0;
        if cwd_p != 0 {
            cwd_w_ok = utf8_to_utf16le(cwd, cwd_w);
            if cwd_w_ok { cwd_wp = ffi::slice_ptr(cwd_w[..]); }
        }
        if app_w_ok && cmd_w_ok && cwd_w_ok {
            ok = call_i32_10u(g_api.fn_create_process_w,
                              ffi::slice_ptr(app_w[..]), ffi::slice_ptr(cmd_w[..]),
                              0, 0, 1, WIN_CREATE_NO_WINDOW, 0, cwd_wp, si_p, pi_p) != 0;
        }
    }
    if !ok && g_api.fn_create_process != 0 {
        if command_line.len == 0 || command_line[command_line.len - 1] != 0 { command_line.push(0); }
        ok = call_i32_10u(g_api.fn_create_process,
                          ffi::slice_ptr(app_b[..]), ffi::slice_ptr(command_line[..]),
                          0, 0, 1, WIN_CREATE_NO_WINDOW, 0, cwd_p, si_p, pi_p) != 0;
    }
    win_close_handle(in_r);
    win_close_handle(out_w);
    win_close_handle(err_w);
    if !ok {
        win_close_handle(in_w); win_close_handle(out_r); win_close_handle(err_r);
        return false;
    }
    win_close_handle(ffi::load_u64(pi_p + 8));
    p.win_process = ffi::load_u64(pi_p);
    p.win_stdin = in_w;
    p.win_stdout = out_r;
    p.win_stderr = err_r;
    p.pid = ffi::load_u32(pi_p + 16) as! i32;
    p.stdin_fd = -1;
    p.stdout_fd = -1;
    p.stderr_fd = -1;
    p.alive = true;
    return true;
}

fn win_spawn_fixed(
    p: StdioProc&,
    resolved: const u8[:],
    arg1: const u8[:], arg2: const u8[:], arg3: const u8[:], arg4: const u8[:],
    cwd: const u8[:],
) -> bool {
    var cmd: u8[>..] = [];
    win_append_arg(cmd, resolved);
    for arg in [arg1, arg2, arg3, arg4] {
        if arg.len > 0 { cmd.push(' '); win_append_arg(cmd, arg); }
    }
    return win_spawn_command(p, resolved, cmd, cwd);
}

fn win_spawn_argv(
    p: StdioProc&, resolved: const u8[:], args: const u8[..256][:], cwd: const u8[:]
) -> bool {
    var cmd: u8[>..] = [];
    win_append_arg(cmd, resolved);
    let max_a = if args.len > 64 { 64 } else { args.len };
    for i in max_a {
        cmd.push(' ');
        win_append_arg(cmd, args[i][..]);
    }
    return win_spawn_command(p, resolved, cmd, cwd);
}

// Spawn a child process with bidirectional pipes (stdin, stdout, stderr).
// Supports up to 4 arguments (pass "" to omit trailing args).
fn spawn(p: StdioProc&, exe_or_cmd: const u8[:], arg1: const u8[:], arg2: const u8[:], arg3: const u8[:], arg4: const u8[:], cwd: const u8[:]) -> bool {
    terminate(p);
    if worker_lifetime::cancelled() { return false; }
    if !ensure_api() { return false; }

    var resolved: u8[..256] = "";
    if !resolve_executable(exe_or_cmd, resolved) { return false; }
    if g_api.windows {
        return win_spawn_fixed(p, resolved[..], arg1, arg2, arg3, arg4, cwd);
    }

    var in_fds:  u8[8] = [0; 8];
    var out_fds: u8[8] = [0; 8];
    var err_fds: u8[8] = [0; 8];
    if call_i32_1u(g_api.fn_pipe, ffi::slice_ptr(in_fds[..])) != 0 { return false; }
    if call_i32_1u(g_api.fn_pipe, ffi::slice_ptr(out_fds[..])) != 0 {
        let _ = call_i32_1i(g_api.fn_close, ffi::load_i32(ffi::slice_ptr(in_fds[..])));
        let _ = call_i32_1i(g_api.fn_close, ffi::load_i32(ffi::slice_ptr(in_fds[..]) + 4));
        return false;
    }
    if call_i32_1u(g_api.fn_pipe, ffi::slice_ptr(err_fds[..])) != 0 {
        let _ = call_i32_1i(g_api.fn_close, ffi::load_i32(ffi::slice_ptr(in_fds[..])));
        let _ = call_i32_1i(g_api.fn_close, ffi::load_i32(ffi::slice_ptr(in_fds[..]) + 4));
        let _ = call_i32_1i(g_api.fn_close, ffi::load_i32(ffi::slice_ptr(out_fds[..])));
        let _ = call_i32_1i(g_api.fn_close, ffi::load_i32(ffi::slice_ptr(out_fds[..]) + 4));
        return false;
    }

    let in_r  = ffi::load_i32(ffi::slice_ptr(in_fds[..]));
    let in_w  = ffi::load_i32(ffi::slice_ptr(in_fds[..]) + 4);
    let out_r = ffi::load_i32(ffi::slice_ptr(out_fds[..]));
    let out_w = ffi::load_i32(ffi::slice_ptr(out_fds[..]) + 4);
    let err_r = ffi::load_i32(ffi::slice_ptr(err_fds[..]));
    let err_w = ffi::load_i32(ffi::slice_ptr(err_fds[..]) + 4);

    var fa_b:   u8[8] = [0; 8];
    var attr_b: u8[8] = [0; 8];
    let fa_p = ffi::slice_ptr(fa_b[..]);
    let attr_p = ffi::slice_ptr(attr_b[..]);
    if call_i32_1u(g_api.fn_fa_init, fa_p) != 0 {
        let _ = call_i32_1i(g_api.fn_close, in_r);  let _ = call_i32_1i(g_api.fn_close, in_w);
        let _ = call_i32_1i(g_api.fn_close, out_r); let _ = call_i32_1i(g_api.fn_close, out_w);
        let _ = call_i32_1i(g_api.fn_close, err_r); let _ = call_i32_1i(g_api.fn_close, err_w);
        return false;
    }
    defer { let _ = call_i32_1u(g_api.fn_fa_destroy, fa_p); };

    if call_i32_1u(g_api.fn_attr_init, attr_p) != 0 {
        let _ = call_i32_1i(g_api.fn_close, in_r);  let _ = call_i32_1i(g_api.fn_close, in_w);
        let _ = call_i32_1i(g_api.fn_close, out_r); let _ = call_i32_1i(g_api.fn_close, out_w);
        let _ = call_i32_1i(g_api.fn_close, err_r); let _ = call_i32_1i(g_api.fn_close, err_w);
        return false;
    }
    defer { let _ = call_i32_1u(g_api.fn_attr_dest, attr_p); };

    // Wire child stdin/stdout/stderr and close unused ends
    let _ = call_i32_u_2i(g_api.fn_fa_dup2, fa_p, in_r, 0);
    let _ = call_i32_u_2i(g_api.fn_fa_dup2, fa_p, out_w, 1);
    let _ = call_i32_u_2i(g_api.fn_fa_dup2, fa_p, err_w, 2);
    let _ = call_i32_u_i(g_api.fn_fa_close, fa_p, in_r);
    let _ = call_i32_u_i(g_api.fn_fa_close, fa_p, in_w);
    let _ = call_i32_u_i(g_api.fn_fa_close, fa_p, out_r);
    let _ = call_i32_u_i(g_api.fn_fa_close, fa_p, out_w);
    let _ = call_i32_u_i(g_api.fn_fa_close, fa_p, err_r);
    let _ = call_i32_u_i(g_api.fn_fa_close, fa_p, err_w);

    var cwd_c: u8[>..] = [];
    if cwd.len > 0 && os::is_dir(cwd) && g_api.fn_fa_chdir != 0 {
        cstr_buf(cwd, cwd_c);
        let _ = call_i32_2u(g_api.fn_fa_chdir, fa_p, ffi::slice_ptr(cwd_c[..]));
    }

    var a0: u8[>..] = []; cstr_buf(resolved[..], a0);
    var a1: u8[>..] = []; cstr_buf(arg1, a1);
    var a2: u8[>..] = []; cstr_buf(arg2, a2);
    var a3: u8[>..] = []; cstr_buf(arg3, a3);
    var a4: u8[>..] = []; cstr_buf(arg4, a4);

    var argv_b: u8[48] = [0; 48];
    let argv_p = ffi::slice_ptr(argv_b[..]);
    var argc: u64 = 0;
    ffi::store_u64(argv_p + argc * 8, ffi::slice_ptr(a0[..])); argc += 1;
    if arg1.len > 0 { ffi::store_u64(argv_p + argc * 8, ffi::slice_ptr(a1[..])); argc += 1; }
    if arg2.len > 0 { ffi::store_u64(argv_p + argc * 8, ffi::slice_ptr(a2[..])); argc += 1; }
    if arg3.len > 0 { ffi::store_u64(argv_p + argc * 8, ffi::slice_ptr(a3[..])); argc += 1; }
    if arg4.len > 0 { ffi::store_u64(argv_p + argc * 8, ffi::slice_ptr(a4[..])); argc += 1; }
    ffi::store_u64(argv_p + argc * 8, 0);

    // Build clean child envp preserving HOME/USER/LANG + rich PATH including ~/.local/bin & Homebrew
    var e_home: u8[>..] = [];
    var e_user: u8[>..] = [];
    var e_lang: u8[>..] = []; cstr_buf("LANG=en_US.UTF-8", e_lang);
    var e_path: u8[>..] = [];
    var e_interaction: u8[>..] = [];
    var e_workspace_folders: u8[>..] = [];
    var tmp_v:  u8[>..] = [];
    e_home.append("HOME=");
    var home_str: u8[..256] = "";
    if env("HOME", tmp_v) && tmp_v.len > 0 {
        e_home.append(tmp_v[..]);
        let hn = if tmp_v.len > 256 { 256 } else { tmp_v.len };
        home_str.append(tmp_v[0..hn]);
    }
    e_home.push(0);
    tmp_v.clear();
    e_user.append("USER=");
    if env("USER", tmp_v) { e_user.append(tmp_v[..]); }
    e_user.push(0);
    tmp_v.clear();
    e_path.append("PATH=");
    if home_str.len > 0 {
        e_path.append(home_str[..]);
        e_path.append("/.local/bin:");
        e_path.append(home_str[..]);
        e_path.append("/.cargo/bin:");
    }
    e_path.append("/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin");
    if env("PATH", tmp_v) && tmp_v.len > 0 {
        e_path.push(':');
        e_path.append(tmp_v[..]);
    }
    e_path.push(0);

    // Preserve the explicit extension-interaction mode while keeping the
    // child environment minimal. The host defaults to fail-closed cancellation
    // when this variable is absent, and only these two values are meaningful.
    tmp_v.clear();
    if env("KSTUDIO_EXTENSION_INTERACTION", tmp_v) &&
       (tmp_v[..] == "ui" || tmp_v[..] == "cancel") {
        e_interaction.append("KSTUDIO_EXTENSION_INTERACTION=");
        e_interaction.append(tmp_v[..]);
        e_interaction.push(0);
    }

    // Preserve the KStudio multi-root workspace declaration for the extension host.
    // The value is intentionally limited to this explicit variable instead of
    // inheriting the full parent environment.
    tmp_v.clear();
    if env("KSTUDIO_WORKSPACE_FOLDERS", tmp_v) && tmp_v.len > 0 && tmp_v.len <= 4096 {
        e_workspace_folders.append("KSTUDIO_WORKSPACE_FOLDERS=");
        e_workspace_folders.append(tmp_v[..]);
        e_workspace_folders.push(0);
    }

    var envp_b: u8[64] = [0; 64];
    let envp = ffi::slice_ptr(envp_b[..]);
    ffi::store_u64(envp,      ffi::slice_ptr(e_home[..]));
    ffi::store_u64(envp + 8,  ffi::slice_ptr(e_user[..]));
    ffi::store_u64(envp + 16, ffi::slice_ptr(e_lang[..]));
    ffi::store_u64(envp + 24, ffi::slice_ptr(e_path[..]));
    var env_slot: i64 = 32;
    if e_interaction.len > 0 {
        ffi::store_u64(envp + 32, ffi::slice_ptr(e_interaction[..]));
        env_slot = 40;
    }
    if e_workspace_folders.len > 0 {
        ffi::store_u64(envp + (env_slot as! u64), ffi::slice_ptr(e_workspace_folders[..]));
        env_slot += 8;
    }
    ffi::store_u64(envp + (env_slot as! u64), 0);

    var pid_b: u8[4] = [0; 4];
    let rc = call_i32_6u(g_api.fn_spawn, ffi::slice_ptr(pid_b[..]), ffi::slice_ptr(a0[..]), fa_p, attr_p, argv_p, envp);

    // Close child-owned pipe ends in parent
    let _ = call_i32_1i(g_api.fn_close, in_r);
    let _ = call_i32_1i(g_api.fn_close, out_w);
    let _ = call_i32_1i(g_api.fn_close, err_w);

    if rc != 0 {
        let _ = call_i32_1i(g_api.fn_close, in_w);
        let _ = call_i32_1i(g_api.fn_close, out_r);
        let _ = call_i32_1i(g_api.fn_close, err_r);
        return false;
    }

    // Non-blocking drain is enforced via non-variadic POSIX `poll()` before read()
    // (avoiding ARM64 variadic `fcntl(..., O_NONBLOCK)` register-vs-stack ABI mismatch).
    p.pid = ffi::load_i32(ffi::slice_ptr(pid_b[..]));
    p.stdin_fd = in_w;
    p.stdout_fd = out_r;
    p.stderr_fd = err_r;
    p.alive = true;
    return true;
}

fn close_stdin(p: StdioProc&) {
    if g_api.windows {
        if p.win_stdin != 0 { win_close_handle(p.win_stdin); p.win_stdin = 0; }
        return;
    }
    if p.stdin_fd >= 0 && g_api.fn_close != 0 {
        let _ = call_i32_1i(g_api.fn_close, p.stdin_fd);
        p.stdin_fd = -1;
    }
}

// Spawn a child process with arbitrary argv slice (zero shell injection) + bidirectional pipes.
fn spawn_argv(p: StdioProc&, exe_or_cmd: const u8[:], args: const u8[..256][:], cwd: const u8[:]) -> bool {
    terminate(p);
    if worker_lifetime::cancelled() { return false; }
    if !ensure_api() { return false; }

    var resolved: u8[..256] = "";
    if !resolve_executable(exe_or_cmd, resolved) { return false; }
    if g_api.windows {
        return win_spawn_argv(p, resolved[..], args, cwd);
    }

    var in_fds:  u8[8] = [0; 8];
    var out_fds: u8[8] = [0; 8];
    var err_fds: u8[8] = [0; 8];
    if call_i32_1u(g_api.fn_pipe, ffi::slice_ptr(in_fds[..])) != 0 { return false; }
    if call_i32_1u(g_api.fn_pipe, ffi::slice_ptr(out_fds[..])) != 0 {
        let _ = call_i32_1i(g_api.fn_close, ffi::load_i32(ffi::slice_ptr(in_fds[..])));
        let _ = call_i32_1i(g_api.fn_close, ffi::load_i32(ffi::slice_ptr(in_fds[..]) + 4));
        return false;
    }
    if call_i32_1u(g_api.fn_pipe, ffi::slice_ptr(err_fds[..])) != 0 {
        let _ = call_i32_1i(g_api.fn_close, ffi::load_i32(ffi::slice_ptr(in_fds[..])));
        let _ = call_i32_1i(g_api.fn_close, ffi::load_i32(ffi::slice_ptr(in_fds[..]) + 4));
        let _ = call_i32_1i(g_api.fn_close, ffi::load_i32(ffi::slice_ptr(out_fds[..])));
        let _ = call_i32_1i(g_api.fn_close, ffi::load_i32(ffi::slice_ptr(out_fds[..]) + 4));
        return false;
    }

    let in_r  = ffi::load_i32(ffi::slice_ptr(in_fds[..]));
    let in_w  = ffi::load_i32(ffi::slice_ptr(in_fds[..]) + 4);
    let out_r = ffi::load_i32(ffi::slice_ptr(out_fds[..]));
    let out_w = ffi::load_i32(ffi::slice_ptr(out_fds[..]) + 4);
    let err_r = ffi::load_i32(ffi::slice_ptr(err_fds[..]));
    let err_w = ffi::load_i32(ffi::slice_ptr(err_fds[..]) + 4);

    var fa_b:   u8[8] = [0; 8];
    var attr_b: u8[8] = [0; 8];
    let fa_p = ffi::slice_ptr(fa_b[..]);
    let attr_p = ffi::slice_ptr(attr_b[..]);
    if call_i32_1u(g_api.fn_fa_init, fa_p) != 0 {
        let _ = call_i32_1i(g_api.fn_close, in_r);  let _ = call_i32_1i(g_api.fn_close, in_w);
        let _ = call_i32_1i(g_api.fn_close, out_r); let _ = call_i32_1i(g_api.fn_close, out_w);
        let _ = call_i32_1i(g_api.fn_close, err_r); let _ = call_i32_1i(g_api.fn_close, err_w);
        return false;
    }
    defer { let _ = call_i32_1u(g_api.fn_fa_destroy, fa_p); };
    if call_i32_1u(g_api.fn_attr_init, attr_p) != 0 {
        let _ = call_i32_1i(g_api.fn_close, in_r);  let _ = call_i32_1i(g_api.fn_close, in_w);
        let _ = call_i32_1i(g_api.fn_close, out_r); let _ = call_i32_1i(g_api.fn_close, out_w);
        let _ = call_i32_1i(g_api.fn_close, err_r); let _ = call_i32_1i(g_api.fn_close, err_w);
        return false;
    }
    defer { let _ = call_i32_1u(g_api.fn_attr_dest, attr_p); };

    let _ = call_i32_u_2i(g_api.fn_fa_dup2, fa_p, in_r, 0);
    let _ = call_i32_u_2i(g_api.fn_fa_dup2, fa_p, out_w, 1);
    let _ = call_i32_u_2i(g_api.fn_fa_dup2, fa_p, err_w, 2);
    let _ = call_i32_u_i(g_api.fn_fa_close, fa_p, in_r);
    let _ = call_i32_u_i(g_api.fn_fa_close, fa_p, in_w);
    let _ = call_i32_u_i(g_api.fn_fa_close, fa_p, out_r);
    let _ = call_i32_u_i(g_api.fn_fa_close, fa_p, out_w);
    let _ = call_i32_u_i(g_api.fn_fa_close, fa_p, err_r);
    let _ = call_i32_u_i(g_api.fn_fa_close, fa_p, err_w);

    var cwd_c: u8[>..] = [];
    if cwd.len > 0 && os::is_dir(cwd) && g_api.fn_fa_chdir != 0 {
        cstr_buf(cwd, cwd_c);
        let _ = call_i32_2u(g_api.fn_fa_chdir, fa_p, ffi::slice_ptr(cwd_c[..]));
    }

    // Pack all NUL-terminated argv strings into one contiguous buffer so pointers stay pinned
    var str_arena: u8[>..] = [];
    var offs: i64[>..] = [];
    offs.push(str_arena.len);
    str_arena.append(resolved[..]); str_arena.push(0);
    let max_a = if args.len > 24 { 24 } else { args.len };
    for i in max_a {
        offs.push(str_arena.len);
        str_arena.append(args[i][..]); str_arena.push(0);
    }
    var argv_b: u8[>..] = [];
    argv_b.resize((offs.len + 1) * 8, 0);
    let argv_p = ffi::slice_ptr(argv_b[..]);
    let base_s = ffi::slice_ptr(str_arena[..]);
    for i in offs.len {
        ffi::store_u64(argv_p + (i as u64) * 8, base_s + (offs[i] as u64));
    }
    ffi::store_u64(argv_p + (offs.len as u64) * 8, 0);

    // Inherit full parent environ via `_NSGetEnviron` so CLI harnesses see API keys, proxies & auth
    var envp: u64 = 0;
    var fallback_envp: u8[8] = [0; 8];
    envp = parent_environment();
    if envp == 0 { envp = ffi::slice_ptr(fallback_envp[..]); }

    var pid_b: u8[4] = [0; 4];
    let rc = call_i32_6u(g_api.fn_spawn, ffi::slice_ptr(pid_b[..]), base_s, fa_p, attr_p, argv_p, envp);
    let _ = call_i32_1i(g_api.fn_close, in_r);
    let _ = call_i32_1i(g_api.fn_close, out_w);
    let _ = call_i32_1i(g_api.fn_close, err_w);
    if rc != 0 {
        let _ = call_i32_1i(g_api.fn_close, in_w);
        let _ = call_i32_1i(g_api.fn_close, out_r);
        let _ = call_i32_1i(g_api.fn_close, err_r);
        return false;
    }
    p.pid = ffi::load_i32(ffi::slice_ptr(pid_b[..]));
    p.stdin_fd = in_w;
    p.stdout_fd = out_r;
    p.stderr_fd = err_r;
    p.alive = true;
    return true;
}

fn write_all(p: StdioProc&, data: const u8[:]) -> bool {
    if !p.alive || data.len == 0 { return false; }
    if g_api.windows {
        if p.win_stdin == 0 { return false; }
        var off: i64 = 0;
        while off < data.len {
            var wrote_b: u8[4] = [0; 4];
            let rem = data.len - off;
            let cnt = if rem > 65536 { 65536 } else { rem };
            let ok = call_i32_5u(g_api.fn_write_file, p.win_stdin,
                                 ffi::slice_ptr(data[off..data.len]), cnt as! u64,
                                 ffi::slice_ptr(wrote_b[..]), 0) != 0;
            let wrote = ffi::load_u32(ffi::slice_ptr(wrote_b[..])) as! i64;
            if !ok || wrote <= 0 { return false; }
            off += wrote;
        }
        return true;
    }
    var off: i64 = 0;
    var retries: i32 = 0;
    while off < data.len {
        let ptr = ffi::slice_ptr(data[off..data.len]);
        let rem = (data.len - off) as! u64;
        let n = call_i64_i_u_u(g_api.fn_write, p.stdin_fd, ptr, rem);
        if n > 0 {
            off += n;
            retries = 0;
        } else {
            retries += 1;
            if retries > 50 { return false; }
            sleep_ms(1);
        }
    }
    return true;
}

// Non-variadic POSIX `poll(fd, POLLIN, timeout_ms)` check (100% Apple Silicon ARM64 ABI safe;
// avoids variadic `fcntl(..., O_NONBLOCK)` register-vs-stack mismatch on arm64-apple-darwin).
fn poll_fd_readable(fd: i32, timeout_ms: i32) -> bool {
    if fd < 0 || g_api.fn_poll == 0 { return false; }
    var pfd: u8[8] = [0; 8];
    let base = ffi::slice_ptr(pfd[..]);
    ffi::store_i32(base, fd);
    pfd[4] = 1; // POLLIN
    pfd[5] = 0;
    let rc = call_i32_u_u_i(g_api.fn_poll, base, 1, timeout_ms);
    if rc <= 0 { return false; }
    let lo_b: i32 = pfd[6];
    let hi_b: i32 = pfd[7];
    let rev: i32 = lo_b | (hi_b << 8);
    // POLLIN (0x01) or POLLHUP (0x10) or POLLERR (0x08) -> read() will return immediately (bytes or 0 EOF)
    return (rev & 0x19) != 0;
}

fn win_pipe_available(handle: u64, out_available: u32&) -> bool {
    if handle == 0 || g_api.fn_peek_named_pipe == 0 { return false; }
    var available_b: u8[4] = [0; 4];
    let ok = call_i32_6u(g_api.fn_peek_named_pipe, handle, 0, 0, 0,
                         ffi::slice_ptr(available_b[..]), 0) != 0;
    if !ok { return false; }
    out_available = ffi::load_u32(ffi::slice_ptr(available_b[..]));
    return true;
}

fn win_wait_readable(handle: u64, timeout_ms: i32) -> bool {
    if handle == 0 { return false; }
    var waited: i32 = 0;
    loop {
        var available: u32 = 0;
        if win_pipe_available(handle, available) && available > 0 { return true; }
        if timeout_ms <= waited { return false; }
        sleep_ms(1);
        waited += 1;
    }
}

fn win_read_nonblock(handle: u64, dst: u8[>..]&, max_bytes: i32) -> i64 {
    if handle == 0 || max_bytes <= 0 { return -1; }
    var total: i64 = 0;
    for _ in 16 {
        var available: u32 = 0;
        if !win_pipe_available(handle, available) || available == 0 { break; }
        let want_u = if available > (max_bytes as! u32) { max_bytes as! u32 } else { available };
        var buf: u8[4096] = [0; 4096];
        let want = if want_u > 4096 { 4096 } else { want_u };
        var read_b: u8[4] = [0; 4];
        let ok = call_i32_5u(g_api.fn_read_file, handle, ffi::slice_ptr(buf[..]), want,
                             ffi::slice_ptr(read_b[..]), 0) != 0;
        let got = ffi::load_u32(ffi::slice_ptr(read_b[..])) as! i64;
        if !ok { return if total > 0 { total } else { -1 }; }
        if got <= 0 { return if total > 0 { total } else { -1 }; }
        dst.append(buf[0..got]);
        total += got;
        if got < want { break; }
    }
    return total;
}

// Wait up to `timeout_ms` for stdout/stderr readability using POSIX `poll()`.
fn wait_readable(p: const StdioProc&, timeout_ms: i32) -> bool {
    if g_api.windows {
        return p.alive && win_wait_readable(p.win_stdout, timeout_ms);
    }
    if !p.alive || p.stdout_fd < 0 || g_api.fn_poll == 0 { return false; }
    return poll_fd_readable(p.stdout_fd, timeout_ms);
}

// Non-blocking drain of available stdout bytes into `dst`. Returns bytes read, 0 if none ready, -1 if EOF.
fn read_stdout_nonblock(p: StdioProc&, dst: u8[>..]&) -> i64 {
    if g_api.windows {
        if p.win_stdout == 0 { return -1; }
        return win_read_nonblock(p.win_stdout, dst, 4096);
    }
    if !p.alive || p.stdout_fd < 0 { return -1; }
    var buf: u8[4096] = [0; 4096];
    var total: i64 = 0;
    for _ in 16 {
        if !poll_fd_readable(p.stdout_fd, 0) { break; }
        let n = call_i64_i_u_u(g_api.fn_read, p.stdout_fd, ffi::slice_ptr(buf[..]), 4096);
        if n > 0 {
            dst.append(buf[0..n]);
            total += n;
            if n < 4096 { break; }
        } else if n == 0 {
            p.alive = false;
            return if total > 0 { total } else { -1 };
        } else {
            break;
        }
    }
    return total;
}

// Non-blocking drain of available stderr bytes into `dst`.
fn read_stderr_nonblock(p: StdioProc&, dst: u8[>..]&) -> i64 {
    if g_api.windows {
        if p.win_stderr == 0 { return -1; }
        return win_read_nonblock(p.win_stderr, dst, 2048);
    }
    if p.stderr_fd < 0 { return 0; }
    var buf: u8[2048] = [0; 2048];
    var total: i64 = 0;
    for _ in 8 {
        if !poll_fd_readable(p.stderr_fd, 0) { break; }
        let n = call_i64_i_u_u(g_api.fn_read, p.stderr_fd, ffi::slice_ptr(buf[..]), 2048);
        if n > 0 {
            dst.append(buf[0..n]);
            total += n;
            if n < 2048 { break; }
        } else {
            break;
        }
    }
    return total;
}

fn close_windows_pipes(p: StdioProc&) {
    if !g_api.windows { return; }
    if p.win_stdin != 0 { win_close_handle(p.win_stdin); p.win_stdin = 0; }
    if p.win_stdout != 0 { win_close_handle(p.win_stdout); p.win_stdout = 0; }
    if p.win_stderr != 0 { win_close_handle(p.win_stderr); p.win_stderr = 0; }
}

fn capture_result(waited: i32, child: i32, status: i32) -> i32
    requires valid_pid: child > 0
    ensures pending_child: (result == 1) == (waited == 0)
    ensures clean_exit: (result == 0) == (waited == child && status == 0)
    ensures reject_exit: (result == -1) == (waited != 0 && (waited != child || status != 0))
{
    if waited == 0 { return 1; }
    if waited != child || status != 0 { return -1; }
    return 0;
}

// A one-shot command must consume the pipe before reaping. A child can
// close stdout and keep running, so EOF alone does not establish success.
// 1 = pending, 0 = clean exit, -1 = failed (including signal termination).
fn capture_status(p: StdioProc&) -> i32 {
    if g_api.windows {
        if p.win_process == 0 || g_api.fn_get_exit_code == 0 { return -1; }
        var code_b: u8[4] = [0; 4];
        let ok = call_i32_2u(g_api.fn_get_exit_code, p.win_process,
                             ffi::slice_ptr(code_b[..])) != 0;
        if !ok { return -1; }
        let code = ffi::load_u32(ffi::slice_ptr(code_b[..]));
        if code == WIN_STILL_ACTIVE { return 1; }
        p.alive = false;
        win_close_handle(p.win_process);
        p.win_process = 0;
        p.pid = -1;
        return if code == 0 { 0 } else { -1 };
    }
    if p.alive { return 1; }
    if p.pid <= 0 || g_api.fn_waitpid == 0 { return -1; }
    var status: u8[4] = [0; 4];
    let ptr = ffi::slice_ptr(status[..]);
    let rc = call_i32_i_u_i(g_api.fn_waitpid, p.pid, ptr, WNOHANG);
    let result = capture_result(rc, p.pid, ffi::load_i32(ptr));
    if rc == p.pid { p.pid = -1; }
    return result;
}

fn check_alive(p: StdioProc&) -> bool {
    if g_api.windows {
        if !p.alive || p.win_process == 0 || g_api.fn_wait_single == 0 { return false; }
        let state = call_i32_2u(g_api.fn_wait_single, p.win_process, 0);
        if state == WIN_WAIT_TIMEOUT as! i32 { return true; }
        p.alive = false;
        return false;
    }
    if !p.alive || p.pid <= 0 { return false; }
    var st_b: u8[4] = [0; 4];
    let rc = call_i32_i_u_i(g_api.fn_waitpid, p.pid, ffi::slice_ptr(st_b[..]), WNOHANG);
    if rc == p.pid {
        p.alive = false;
        p.pid = -1;
        return false;
    }
    return true;
}

fn terminate(p: StdioProc&) {
    if !ensure_api() { return; }
    if g_api.windows {
        close_windows_pipes(p);
        if p.win_process != 0 {
            if p.alive && g_api.fn_terminate_process != 0 {
                let _ = call_i32_2u(g_api.fn_terminate_process, p.win_process, 1);
            }
            if g_api.fn_wait_single != 0 {
                let _ = call_i32_2u(g_api.fn_wait_single, p.win_process, 1000);
            }
            win_close_handle(p.win_process);
            p.win_process = 0;
        }
        p.pid = -1;
        p.stdin_fd = -1;
        p.stdout_fd = -1;
        p.stderr_fd = -1;
        p.alive = false;
        return;
    }
    if p.stdin_fd >= 0 { let _ = call_i32_1i(g_api.fn_close, p.stdin_fd); p.stdin_fd = -1; }
    if p.stdout_fd >= 0 { let _ = call_i32_1i(g_api.fn_close, p.stdout_fd); p.stdout_fd = -1; }
    if p.stderr_fd >= 0 { let _ = call_i32_1i(g_api.fn_close, p.stderr_fd); p.stderr_fd = -1; }
    if p.pid > 0 {
        var st_b: u8[4] = [0; 4];
        let _ = call_i32_2i(g_api.fn_kill, p.pid, SIGTERM);
        var reaped = false;
        for _ in 10 {
            let rc = call_i32_i_u_i(g_api.fn_waitpid, p.pid, ffi::slice_ptr(st_b[..]), WNOHANG);
            if rc == p.pid { reaped = true; break; }
            sleep_ms(10);
        }
        if !reaped {
            let _ = call_i32_2i(g_api.fn_kill, p.pid, SIGKILL);
            let _ = call_i32_i_u_i(g_api.fn_waitpid, p.pid, ffi::slice_ptr(st_b[..]), 0);
        }
        p.pid = -1;
    }
    p.alive = false;
}

// Signal zero checks whether this process still exists without delivering a signal.
fn process_exists(pid: i32) -> bool {
    if is_windows_host() {
        if pid <= 0 || !ensure_api() || g_api.fn_open_process == 0 { return false; }
        let handle = call_u64_3u(g_api.fn_open_process,
                                 WIN_PROCESS_QUERY_LIMITED_INFORMATION, 0, pid as! u64);
        if handle == 0 { return false; }
        win_close_handle(handle);
        return true;
    }
    return pid > 0 && ensure_api() && g_api.fn_kill != 0 && call_i32_2i(g_api.fn_kill, pid, 0) == 0;
}
