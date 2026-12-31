import std;
import kstudio from "..";
import kstudio.src.infrastructure.platform_adapter;

fn check_contract(platform: i32, loaded: bool, expected_backend: i32, expected_state: i32, declared: bool) {
    let c = platform_adapter::accessibility_capability_contract_for(platform, loaded);
    assert(c.platform == platform && c.backend == expected_backend && c.state == expected_state);
    assert(c.library_loaded == loaded && c.interface_declared == declared);
    // Only the existing AppKit bridge can publish semantic trees or receive
    // native actions. UIA and AT-SPI remain declared/probed and fail closed.
    let ax_ready = platform == platform_adapter::PLATFORM_MACOS && loaded;
    assert(c.interface_ready == ax_ready && c.publish_supported == ax_ready && c.actions_supported == ax_ready);
    assert(platform_adapter::accessibility_interface_declared_for(platform) == declared);
    assert(platform_adapter::accessibility_interface_ready_for(platform, loaded) == ax_ready);
    assert(platform_adapter::accessibility_publish_supported_for(platform, loaded) == ax_ready);
    assert(platform_adapter::accessibility_actions_supported_for(platform, loaded) == ax_ready);
}

fn check_platform_contract(platform: i32, loaded: bool) {
    let c = platform_adapter::platform_capability_contract_for(platform, loaded);
    let native = platform == platform_adapter::PLATFORM_MACOS;
    let portable = platform != platform_adapter::PLATFORM_UNKNOWN;
    assert(c.platform == platform && c.native_chrome == native && c.native_menu == native);
    assert(c.native_dialogs == native && c.native_trash == native && c.open_url == portable);
    assert(c.clipboard == portable && c.ime == portable && c.drag_drop == portable);
    assert(c.accessibility.platform == platform && c.accessibility.library_loaded == loaded);
    assert(c.accessibility.interface_ready == (native && loaded));
}

fn test_url_contract() {
    assert(platform_adapter::is_http_url("https://kense.dev/docs"));
    assert(platform_adapter::is_http_url("http://127.0.0.1:8080/test"));
    assert(!platform_adapter::is_http_url("file:///tmp/test"));
    assert(!platform_adapter::is_http_url("javascript:alert(1)"));
}

fn test_clipboard_roundtrip() {
    assert(platform_adapter::clipboard_set("KStudio clipboard 中文😀"));
    var out: u8[>..] = [];
    assert(platform_adapter::clipboard_get(out) && out[..] == "KStudio clipboard 中文😀");
    assert(platform_adapter::clipboard_set(""));
    out.clear();
    assert(!platform_adapter::clipboard_get(out));
}

fn main() {
    test_url_contract();
    test_clipboard_roundtrip();
    let platform = platform_adapter::platform_kind();
    assert(platform >= platform_adapter::PLATFORM_UNKNOWN && platform <= platform_adapter::PLATFORM_LINUX);
    assert(platform_adapter::is_macos() == (platform == platform_adapter::PLATFORM_MACOS));
    assert(platform_adapter::supports_native_chrome() == platform_adapter::is_macos());
    assert(platform_adapter::supports_accessibility_bridge() == platform_adapter::is_macos());
    assert(platform_adapter::accessibility_backend_for(platform_adapter::PLATFORM_MACOS) == platform_adapter::ACCESS_BACKEND_AX);
    assert(platform_adapter::accessibility_backend_for(platform_adapter::PLATFORM_WINDOWS) == platform_adapter::ACCESS_BACKEND_UIA);
    assert(platform_adapter::accessibility_backend_for(platform_adapter::PLATFORM_LINUX) == platform_adapter::ACCESS_BACKEND_ATSPI);
    assert(platform_adapter::accessibility_backend_for(platform_adapter::PLATFORM_UNKNOWN) == platform_adapter::ACCESS_BACKEND_NONE);
    assert(platform_adapter::accessibility_adapter_state() >= platform_adapter::ACCESS_UNAVAILABLE &&
           platform_adapter::accessibility_adapter_state() <= platform_adapter::ACCESS_READY);
    assert(platform_adapter::accessibility_state_for(platform_adapter::ACCESS_BACKEND_NONE, false) == platform_adapter::ACCESS_UNAVAILABLE);
    assert(platform_adapter::accessibility_state_for(platform_adapter::ACCESS_BACKEND_AX, true) == platform_adapter::ACCESS_READY);
    assert(platform_adapter::accessibility_state_for(platform_adapter::ACCESS_BACKEND_UIA, true) == platform_adapter::ACCESS_PROBED);
    assert(platform_adapter::accessibility_state_for(platform_adapter::ACCESS_BACKEND_ATSPI, false) == platform_adapter::ACCESS_DECLARED);
    check_contract(platform_adapter::PLATFORM_UNKNOWN, false, platform_adapter::ACCESS_BACKEND_NONE,
        platform_adapter::ACCESS_UNAVAILABLE, false);
    check_contract(platform_adapter::PLATFORM_MACOS, false, platform_adapter::ACCESS_BACKEND_AX,
        platform_adapter::ACCESS_DECLARED, true);
    check_contract(platform_adapter::PLATFORM_MACOS, true, platform_adapter::ACCESS_BACKEND_AX,
        platform_adapter::ACCESS_READY, true);
    check_contract(platform_adapter::PLATFORM_WINDOWS, false, platform_adapter::ACCESS_BACKEND_UIA,
        platform_adapter::ACCESS_DECLARED, true);
    check_contract(platform_adapter::PLATFORM_WINDOWS, true, platform_adapter::ACCESS_BACKEND_UIA,
        platform_adapter::ACCESS_PROBED, true);
    check_contract(platform_adapter::PLATFORM_LINUX, false, platform_adapter::ACCESS_BACKEND_ATSPI,
        platform_adapter::ACCESS_DECLARED, true);
    check_contract(platform_adapter::PLATFORM_LINUX, true, platform_adapter::ACCESS_BACKEND_ATSPI,
        platform_adapter::ACCESS_PROBED, true);
    let uia = platform_adapter::windows_uia_capability(true);
    assert(uia.backend == platform_adapter::ACCESS_BACKEND_UIA && uia.state == platform_adapter::ACCESS_PROBED && !uia.interface_ready);
    let atspi = platform_adapter::linux_atspi_capability(true);
    assert(atspi.backend == platform_adapter::ACCESS_BACKEND_ATSPI && atspi.state == platform_adapter::ACCESS_PROBED && !atspi.interface_ready);
    check_platform_contract(platform_adapter::PLATFORM_UNKNOWN, false);
    check_platform_contract(platform_adapter::PLATFORM_MACOS, false);
    check_platform_contract(platform_adapter::PLATFORM_MACOS, true);
    check_platform_contract(platform_adapter::PLATFORM_WINDOWS, true);
    check_platform_contract(platform_adapter::PLATFORM_LINUX, true);
    assert(platform_adapter::accessibility_backend_name().len > 0);
    assert(platform_adapter::capability("clipboard"));
    assert(platform_adapter::capability("ime"));
    assert(platform_adapter::capability("drag_drop"));
    assert(platform_adapter::capability("open_url"));
    assert(platform_adapter::capability("window_chrome") == platform_adapter::is_macos());
    assert(!platform_adapter::capability("unknown"));
    print("PASS shared platform capability seam and fail-closed native feature matrix\n");
}
