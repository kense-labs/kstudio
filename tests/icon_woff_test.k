import std;
import binary;
import os;
import kgpui;
import kstudio from "..";
import kstudio.src.infrastructure.icon_woff;

fn put(s: u8[:], pos: i64, value: i64) {
    for i in 4 { s[pos + i] = ((value >> (8 * (3 - i))) & 255) as u8; }
}

// Wrap the IDE's own TrueType font. Its physical order differs from the
// directory order. An optional synthetic table holds 64 compressed zeros.
fn wrap(font: const u8[:], compressed: bool, out: u8[>..]&) {
    let count: i64 = binary::u16be(font, 4);
    let n = if compressed { count + 1 } else { count };
    let delta = 44 + 20 * n - (12 + 16 * count);
    out.clear();
    out.append("wOFF");
    out.append(font[..4]);
    out.resize(44, 0);
    out[13] = n as u8;
    put(out[..], 16, font.len + (if compressed { 80 } else { 0 }));
    for i in count {
        let p = 12 + i * 16;
        out.append(font[p..p + 4]);
        binary::write_u32be(out, (delta + binary::u32be(font, p + 8)) as u32);
        out.append(font[p + 12..p + 16]);
        out.append(font[p + 12..p + 16]);
        out.append(font[p + 4..p + 8]);
    }
    if compressed {
        out.append("zzzz");
        binary::write_u32be(out, (font.len + delta) as u32);
        for v in [12, 64, 0] { binary::write_u32be(out, v as u32); }
    }
    out.append(font[12 + 16 * count..]);
    if compressed { out.append("\x78\x9c\x63\x60\xa0\x0c\x00\x00\x00\x40\x00\x01"); }
    put(out[..], 8, out.len);
}

fn reject(raw: const u8[:], out: u8[>..]&) {
    out.push(7);
    assert(!icon_woff::unpack(raw, out) && out.len == 0);
}

fn main() {
    var out: u8[>..] = [];
    let font = embed_file("../assets/fonts/LatinRegular.ttf");
    var raw: u8[>..] = [];
    wrap(font, false, raw);
    assert(icon_woff::unpack(raw[..], out));
    assert(out[..] == font);
    wrap(font, true, raw);
    assert(icon_woff::unpack(raw[..], out));
    let face, ok = kgpui::truetype(out[..]);
    assert(ok && kgpui::glyph_id(face, 65) > 0 && out.len == font.len + 80);
    for i in 64 { assert(out[out.len - 64 + i] == 0); }
    write_stdout("PASS WOFF1 TrueType round trip, physical table order, raw and compressed data\n");
    let last = raw.len - 1;
    for i in [0, 4, 11, 12, 14, 18, 24, 28, 32, 36, 40, 51, 52, 56, 63, last - 10, last] {
        raw[i] ^= 1;
        reject(raw[..], out);
        raw[i] ^= 1;
    }
    for i in [0, 43, 44, 63, 128, last] { reject(raw[..i], out); }
    put(raw[..], 68, binary::u32be(raw[..], 48));
    reject(raw[..], out);
    wrap(font, false, raw);
    put(raw[..], 64, binary::u32be(raw[..], 44));
    reject(raw[..], out);
    // Shift every table past an unclaimed four-byte gap after the directory.
    wrap(font, false, raw);
    let n: i64 = binary::u16be(raw[..], 12);
    let first = 44 + 20 * n;
    for i in n { put(raw[..], 48 + 20 * i, binary::u32be(raw[..], 48 + 20 * i) + 4); }
    raw.resize(first + 4, 0);
    raw.append(font[12 + 16 * n..]);
    put(raw[..], 8, raw.len);
    reject(raw[..], out);
    // Metadata and private bytes have no effect on the sfnt. A private
    // block must start at the aligned end of the metadata block.
    wrap(font, false, raw);
    let end = raw.len;
    raw.append("abc\x00private");
    put(raw[..], 8, raw.len);
    put(raw[..], 24, end);
    put(raw[..], 28, 3);
    put(raw[..], 32, 16);
    put(raw[..], 36, end + 4);
    put(raw[..], 40, 7);
    assert(icon_woff::unpack(raw[..], out) && out[..] == font);
    raw[end + 3] = 1;
    reject(raw[..], out);
    raw[end + 3] = 0;
    put(raw[..], 36, end);
    reject(raw[..], out);
    for i in 4 { assert(icon_woff::align4(4194304 - i) == 4194304); }
    assert(icon_woff::header_fits(4194304, 128, 4194304) && !icon_woff::header_fits(4194304, 129, 4194304));
    assert(!icon_woff::header_fits(4194305, 1, 28) && !icon_woff::header_fits(64, 1, 4194305));
    assert(icon_woff::span(4194303, 1, 4194304) && !icon_woff::span(1, 9223372036854775807, 4194304));
    assert(!icon_woff::stored_size(0, 32) && !icon_woff::stored_size(33, 32) && !icon_woff::stored_size(8, 4194305));
    write_stdout("PASS WOFF1 invalid lengths, overlap, padding, metadata, tag order, zlib, checksum, bounds and empty failure output\n");
    let argv = args();
    if argv.len > 1 {
        raw.clear();
        assert(os::read_file(argv[1], raw));
        assert(icon_woff::unpack(raw[..], out));
        let real, valid = kgpui::truetype(out[..]);
        assert(valid && real.count > 1);
        if argv.len == 3 {
            var reference: u8[>..] = [];
            assert(os::read_file(argv[2], reference) && out[..] == reference[..]);
        }
        print("PASS real WOFF1 ", raw.len, " bytes to ", out.len, " sfnt bytes, glyphs=", real.count, "\n");
    }
}
