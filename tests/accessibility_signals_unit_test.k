import std;
import kstudio from "..";
import kstudio.src.infrastructure.accessibility_signals;

fn main() {
    var q = accessibility_signals::SignalQueue { .. };
    assert(accessibility_signals::valid_kind(accessibility_signals::SIGNAL_INFO));
    assert(!accessibility_signals::valid_kind(0));
    assert(accessibility_signals::publish(q, accessibility_signals::SIGNAL_INFO, "ready"));
    assert(accessibility_signals::publish(q, accessibility_signals::SIGNAL_ERROR, "failed"));
    var first = accessibility_signals::Signal { .. };
    assert(accessibility_signals::take(q, first) && first.kind == accessibility_signals::SIGNAL_INFO && first.text[..] == "ready");
    q.enabled = false;
    assert(!accessibility_signals::publish(q, accessibility_signals::SIGNAL_WARNING, "muted"));
    var second = accessibility_signals::Signal { .. };
    assert(accessibility_signals::take(q, second) && second.kind == accessibility_signals::SIGNAL_ERROR);
    assert(!accessibility_signals::take(q, second));
    print("PASS bounded accessibility signal queue validates kinds, mute state and FIFO drain\n");
}
