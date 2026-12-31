// Focused P3 notification-stack acceptance for pure-K IDE state.
import std;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;

fn main() {
    assert(ide_state::clamp_toast_count(0) == 0);
    assert(ide_state::clamp_toast_count(3) == 3);
    assert(ide_state::clamp_toast_count(1000) == ide_state::MAX_TOAST_STACK);

    var st = app_controller::AppState { headless_mode: true, .. };
    app_controller::init_app(st, false, false);
    st.notif_dnd = true;
    app_controller::push_notification(st, ide_state::NOTIF_INFO, "quiet", "", 0, 10);
    assert(st.notif_history.len == 1 && st.notif_unread == 1 && st.notif_toasts.len == 0);
    app_controller::push_notification(st, ide_state::NOTIF_ERROR, "error", "Retry", 1, 20);
    assert(st.notif_history.len == 2 && st.notif_unread == 2 && st.notif_toasts.len == 1);
    assert(st.notif_toasts[0].severity == ide_state::NOTIF_ERROR && st.notif_toasts[0].action_label[..] == "Retry");

    let previous = st.notif_toasts[0].id;
    app_controller::push_notification(st, ide_state::NOTIF_ERROR, "error", "Retry", 1, 90);
    assert(st.notif_toasts.len == 1 && st.notif_toasts[0].id == previous && st.notif_toasts[0].until_ms == 6590);
    assert(st.notif_unread == 2 && st.notif_history.len == 2 && st.notif_history[1].action_kind == 1);
    assert(!ide_state::merge_notification(0, 1000, true) && !ide_state::merge_notification(5, 4, true));
    assert(ide_state::notification_deadline(9223372036854775806, 6500) == 9223372036854775807);
    st.notif_dnd = false;
    for i in 25 {
        var msg: u8[..32] = "toast-";
        format(msg, i);
        app_controller::push_notification(st, ide_state::NOTIF_INFO, msg[..], "View", 2, 100 + i);
    }
    assert(st.notif_history.len == 20 && st.notif_unread == 27);
    assert(st.notif_toasts.len == ide_state::MAX_TOAST_STACK);
    assert(st.notif_toasts[0].message[..] == "toast-22" && st.notif_toasts[2].message[..] == "toast-24");
    let id = st.notif_toasts[1].id;
    app_controller::dismiss_notification(st, id);
    assert(st.notif_toasts.len == 2);
    write_stdout("PASS notification DND, severity bypass, history and toast eviction remain bounded\n");
}
