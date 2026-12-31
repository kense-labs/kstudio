// Local WOFF1 icon fonts. Validate the complete container and its output
// budget before allocating the sfnt or handing a slice to the inflater.
namespace icon_woff;

import std;
import binary;
import kgpui;

const MAX_WOFF_BYTES: i64 = 4194304;
const MAX_WOFF_TABLES: i64 = 128;

fn header_fits(size: i64, tables: i64, expanded: i64) -> bool
    ensures woff_count: !result || (tables > 0 && tables <= MAX_WOFF_TABLES)
    ensures woff_directory: !result || (size >= 44 + 20 * tables && size <= MAX_WOFF_BYTES)
    ensures sfnt_directory: !result || (expanded >= 12 + 16 * tables && expanded <= MAX_WOFF_BYTES)
    ensures woff_accepted: !(tables > 0 && tables <= MAX_WOFF_TABLES && size >= 44 + 20 * tables && size <= MAX_WOFF_BYTES &&
                              expanded >= 12 + 16 * tables && expanded <= MAX_WOFF_BYTES) || result
{
    return tables > 0 && tables <= MAX_WOFF_TABLES &&
           size >= 44 + 20 * tables && size <= MAX_WOFF_BYTES &&
           expanded >= 12 + 16 * tables && expanded <= MAX_WOFF_BYTES;
}

fn span(start: i64, length: i64, limit: i64) -> bool
    ensures woff_bounds: !result || (start >= 0 && length > 0 && start + length <= limit && limit <= MAX_WOFF_BYTES)
    ensures woff_span_ok: !(start >= 0 && start < limit && limit <= MAX_WOFF_BYTES && length > 0 && length <= limit - start) || result
{
    return start >= 0 && start < limit && limit <= MAX_WOFF_BYTES && length > 0 && length <= limit - start;
}

fn stored_size(stored: i64, plain: i64) -> bool
    ensures compressed_bound: !result || (stored > 0 && stored <= plain && plain <= MAX_WOFF_BYTES)
    ensures compressed_ok: !(stored > 0 && stored <= plain && plain <= MAX_WOFF_BYTES) || result
{
    return stored > 0 && stored <= plain && plain <= MAX_WOFF_BYTES;
}

fn align4(n: i64) -> i64
    requires woff_size: n >= 0 && n <= MAX_WOFF_BYTES
    ensures woff_padding: result >= n && result <= n + 3
    ensures woff_aligned: result == (result / 4) * 4
{
    return ((n + 3) / 4) * 4;
}

struct Table {
    tag: i64, start: i64, stored: i64, plain: i64, checksum: i64,
}

// Metadata and private data are never interpreted, decompressed or included
// in the returned font. Reject offsets into another block or unclaimed tails.
fn trailing(raw: const u8[:], end: i64) -> bool {
    let meta: i64 = binary::u32be(raw, 24);
    let length: i64 = binary::u32be(raw, 28);
    let full: i64 = binary::u32be(raw, 32);
    let data: i64 = binary::u32be(raw, 36);
    let count: i64 = binary::u32be(raw, 40);
    var next = end;
    if meta == 0 {
        if length != 0 || full != 0 { return false; }
    } else {
        if meta != next || full <= 0 || !span(meta, length, raw.len) { return false; }
        next = meta + length;
    }
    if data == 0 { return count == 0 && next == raw.len; }
    if data != align4(next) || !span(data, count, raw.len) || data + count != raw.len { return false; }
    for i in next..data { if raw[i] != 0 { return false; } }
    return true;
}

fn checksum(padded: const u8[:]) -> i64 {
    var total: i64 = 0;
    for i in padded.len / 4 { total = (total + binary::u32be(padded, i * 4)) & 0xffffffff; }
    return total;
}

fn search_fields(count: i64, font: u8[>..]&)
    requires directory_count: count > 0 && count <= MAX_WOFF_TABLES
{
    var power: i64 = 1;
    var selector: i64 = 0;
    while selector < count && power * 2 <= count
        invariant 1 <= power && power <= count && count <= MAX_WOFF_TABLES
        invariant 0 <= selector && selector < power
        decreases count - selector
    {
        power *= 2;
        selector += 1;
    }
    for value in [count, 16 * power, selector, 16 * (count - power)] {
        binary::write_u16be(font, value as u16);
    }
}

fn unpack(raw: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if raw.len < 44 || raw[..4] != "wOFF" || (binary::u32be(raw, 4) != 65536 && raw[4..8] != "true") ||
       binary::u32be(raw, 8) != raw.len || binary::u16be(raw, 14) != 0 { return false; }
    let count: i64 = binary::u16be(raw, 12);
    let size: i64 = binary::u32be(raw, 16);
    if !header_fits(raw.len, count, size) { return false; }

    let first = 44 + 20 * count;
    var end = first;
    var packed = first;
    var used = 12 + 16 * count;
    var tables: Table[..MAX_WOFF_TABLES] = [];
    var previous: i64 = -1;
    for i in count {
        let p = 44 + i * 20;
        let t = Table { binary::u32be(raw, p), binary::u32be(raw, p + 4), binary::u32be(raw, p + 8),
                        binary::u32be(raw, p + 12), binary::u32be(raw, p + 16) };
        if t.tag <= previous || t.start < first || t.start % 4 != 0 || !stored_size(t.stored, t.plain) ||
           !span(t.start, align4(t.stored), raw.len) || !span(used, align4(t.plain), size) { return false; }
        let limit = t.start + align4(t.stored);
        for j in t.start + t.stored..limit { if raw[j] != 0 { return false; } }
        for other in tables {
            if other.start < limit && t.start < other.start + align4(other.stored) { return false; }
        }
        tables.push(t);
        end = max(end, limit);
        packed += align4(t.stored);
        used += align4(t.plain);
        previous = t.tag;
    }
    if packed != end || used != size || !trailing(raw, end) { return false; }

    // Table tags are sorted in the directory. The actual table blocks need
    // not occur in that order. Rebuild their offsets in physical file order.
    var font: u8[>..] = [];
    font.append(raw[4..8]);
    search_fields(count, font);
    let offset = 12 + 16 * count;
    var head: i64 = -1;
    for t in tables {
        var dest = offset;
        for other in tables { if other.start < t.start { dest += align4(other.plain); } }
        if !span(dest, align4(t.plain), size) { return false; }
        if t.tag == 0x68656164 {
            if t.plain < 54 { return false; }
            head = dest;
        }
        for value in [t.tag, t.checksum, dest, t.plain] { binary::write_u32be(font, value as u32); }
    }
    if head < 0 { return false; }
    font.resize(size, 0);
    for i in count {
        let t = tables[i];
        let dest: i64 = binary::u32be(font[..], 12 + i * 16 + 8);
        let data = raw[t.start..t.start + t.stored];
        if t.stored == t.plain {
            for j in t.plain { font[dest + j] = data[j]; }
        } else if !kgpui::inflate_zlib(data, font[dest..dest + t.plain]) { return false; }
        // The head table checksum excludes checkSumAdjustment.
        if dest == head { for j in 4 { font[dest + 8 + j] = 0; } }
        if checksum(font[dest..dest + align4(t.plain)]) != t.checksum { return false; }
    }
    let adjustment = (0xb1b0afba - checksum(font[..])) & 0xffffffff;
    for j in 4 { font[head + 8 + j] = ((adjustment >> (8 * (3 - j))) & 255) as u8; }
    out.append(font[..]);
    return true;
}
