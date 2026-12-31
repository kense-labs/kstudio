import std;
import kstudio from "..";
import kstudio.src.infrastructure.memory_benchmark;

fn main() {
    let empty = memory_benchmark::parse_rss_kb("  \n");
    assert(empty == 0);
    assert(memory_benchmark::parse_rss_kb(" 1234\n") == 1234);
    var sample = memory_benchmark::MemorySample { .. };
    assert(memory_benchmark::sample_pair(sample));
    assert(sample.before_kb > 0 && sample.after_kb > 0);
    assert(sample.delta_kb >= -sample.before_kb);
    write_stdout("PASS bounded K RSS benchmark samples before/after allocation and preserves nonnegative bounds\n");
}
