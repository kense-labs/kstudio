// KStudio Domain Layer: Kense OS application launch admission.
//
// A graphical KStudio
// launch needs a host graphics protocol, a signed package and a valid entry.
// Keep that decision in the domain so an infrastructure probe cannot silently
// turn a query-only host into a desktop-ready host.

namespace kense_os_launch;

import std;

const LAUNCH_READY: i32 = 0;
const LAUNCH_RUNTIME_MISSING: i32 = 1;
const LAUNCH_GRAPHICS_PROTOCOL_MISSING: i32 = 2;
const LAUNCH_PACKAGE_UNTRUSTED: i32 = 3;
const LAUNCH_ENTRY_INVALID: i32 = 4;

fn classify_launch(runtime_found: bool, graphics_protocol: bool, package_signed: bool, entry_valid: bool) -> i32
    ensures ready: !(runtime_found && graphics_protocol && package_signed && entry_valid) || result == LAUNCH_READY
    ensures runtime: runtime_found || result == LAUNCH_RUNTIME_MISSING
    ensures graphics: !runtime_found || graphics_protocol || result == LAUNCH_GRAPHICS_PROTOCOL_MISSING
    ensures package: !runtime_found || !graphics_protocol || package_signed || result == LAUNCH_PACKAGE_UNTRUSTED
    ensures entry: !runtime_found || !graphics_protocol || !package_signed || entry_valid || result == LAUNCH_ENTRY_INVALID
{
    if !runtime_found { return LAUNCH_RUNTIME_MISSING; }
    if !graphics_protocol { return LAUNCH_GRAPHICS_PROTOCOL_MISSING; }
    if !package_signed { return LAUNCH_PACKAGE_UNTRUSTED; }
    if !entry_valid { return LAUNCH_ENTRY_INVALID; }
    return LAUNCH_READY;
}

fn native_graphics_launch_ready(runtime_found: bool, graphics_protocol: bool, package_signed: bool, entry_valid: bool) -> bool
    ensures exact: result == (runtime_found && graphics_protocol && package_signed && entry_valid)
{
    return runtime_found && graphics_protocol && package_signed && entry_valid;
}


// An explicit IDE launch opens the editor even for a fresh profile. A normal
// desktop launch can still show onboarding until the user enters a workspace.
fn opens_editor(mode_requested: bool, profile_switched: bool, new_window: bool) -> bool
    ensures direct: !mode_requested || result
    ensures resume: !(profile_switched || new_window) || result
    ensures initial: mode_requested || profile_switched || new_window || !result
{
    return mode_requested || profile_switched || new_window;
}

// A new native window can paint its empty editor immediately. Restored files,
// open roots and automated sessions must have their services before polling.
fn defer_services(native_window: bool, folder_open: bool, file_count: i64, automation: bool) -> bool
    requires nonnegative: file_count >= 0
    ensures interactive: !result || (native_window && !automation)
    ensures restore: !(folder_open || file_count > 0) || !result
    ensures fresh: !native_window || folder_open || file_count != 0 || automation || result
{
    return native_window && !folder_open && file_count == 0 && !automation;
}

// Pointer motion, present callbacks and compositor resizes need no workers.
fn services_requested(input: bool, resource: bool, recovered: bool) -> bool
    ensures action: !input || result
    ensures document: !(resource || recovered) || result
    ensures idle: input || resource || recovered || !result
{
    return input || resource || recovered;
}

// On a slow presentation the second layout after an input must still run.
// Complete it before submitting to the GPU when no transition is in flight.
fn settle_before_present(slow: bool, discrete: bool, transition: bool, closing: bool) -> bool
    ensures input_only: !result || (slow && discrete)
    ensures preserve: !(transition || closing) || !result
    ensures settle: !slow || !discrete || transition || closing || result
{
    return slow && discrete && !transition && !closing;
}
