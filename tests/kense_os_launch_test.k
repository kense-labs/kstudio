import std;
import kstudio from "..";
import kstudio.src.domain.kense_os_launch;

fn main() {
    assert(kense_os_launch::settle_before_present(true, true, false, false));
    assert(!kense_os_launch::settle_before_present(false, true, false, false));
    assert(!kense_os_launch::settle_before_present(true, false, false, false));
    assert(!kense_os_launch::settle_before_present(true, true, true, false));
    assert(!kense_os_launch::settle_before_present(true, true, false, true));
    assert(kense_os_launch::defer_services(true, false, 0, false));
    assert(!kense_os_launch::defer_services(false, false, 0, false));
    assert(!kense_os_launch::defer_services(true, true, 0, false));
    assert(!kense_os_launch::defer_services(true, false, 1, false));
    assert(!kense_os_launch::defer_services(true, false, 0, true));
    assert(!kense_os_launch::services_requested(false, false, false));
    assert(kense_os_launch::services_requested(true, false, false));
    assert(kense_os_launch::services_requested(false, true, false));
    assert(kense_os_launch::services_requested(false, false, true));
    assert(kense_os_launch::opens_editor(true, false, false));
    assert(kense_os_launch::opens_editor(false, true, false));
    assert(kense_os_launch::opens_editor(false, false, true));
    assert(!kense_os_launch::opens_editor(false, false, false));
    assert(kense_os_launch::classify_launch(false, false, false, false) == kense_os_launch::LAUNCH_RUNTIME_MISSING);
    assert(kense_os_launch::classify_launch(true, false, true, true) == kense_os_launch::LAUNCH_GRAPHICS_PROTOCOL_MISSING);
    assert(kense_os_launch::classify_launch(true, true, false, true) == kense_os_launch::LAUNCH_PACKAGE_UNTRUSTED);
    assert(kense_os_launch::classify_launch(true, true, true, false) == kense_os_launch::LAUNCH_ENTRY_INVALID);
    assert(kense_os_launch::classify_launch(true, true, true, true) == kense_os_launch::LAUNCH_READY);
    assert(!kense_os_launch::native_graphics_launch_ready(true, false, true, true));
    assert(kense_os_launch::native_graphics_launch_ready(true, true, true, true));
    print("PASS Kense OS graphics launch admission contract\n");
}
