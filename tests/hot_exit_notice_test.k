import std;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.workspace;

fn main() {
    var st = app_controller::AppState { reduced_motion: true, zh: true, .. };
    st.pending_hot_backup_notice = 2;
    assert(app_controller::tick_splash(st, 100) == false);
    assert(st.screen == kense_workspace::SCREEN_WELCOME);
    assert(st.pending_hot_backup_notice == 0);
    assert(st.toast_text[..] == "已恢复 2 个未保存文档");
    assert(st.toast_until_ms == 3100);
    print("PASS hot-exit recovery notice is shown after splash and consumed once\n");
}
