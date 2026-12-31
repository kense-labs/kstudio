import std;
import kstudio from "..";
import kstudio.src.domain.telemetry_audit;

fn main() {
    var offsets: i64[>..] = [];
    assert(telemetry_audit::source_search("fn send() { send(); }", "send", offsets) == 2);
    assert(offsets[0] == 3 && offsets[1] == 12);
    assert(telemetry_audit::source_search("plain", "missing", offsets) == 0);
    var events: telemetry_audit::NetworkEvent[>..] = [];
    assert(telemetry_audit::capture_event(events, "kense.dev", "/api/check", "GET", 200, 128));
    assert(!telemetry_audit::capture_event(events, "", "/api/check", "GET", 200, 1));
    assert(events.len == 1 && events[0].host[..] == "kense.dev" && events[0].status == 200);
    print("PASS deterministic source search and bounded network metadata capture\n");
}
