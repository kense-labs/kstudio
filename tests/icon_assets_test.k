import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.icon_assets;

fn test_reads(tmp: const u8[:], root: const u8[:]) {
    var data: u8[>..] = [];
    let outside = str(tmp, "/extension-other");
    assert(os::make_dir_all(str(root, "/icons")) && os::make_dir_all(outside));
    assert(os::write_file_atomic(str(root, "/icons/图标.txt"), "bytes"));
    assert(os::write_file_atomic(str(outside, "/secret"), "private"));
    assert(icon_assets::read_asset(root, "./dist/../icons/图标.txt", 5, data));
    assert(data[..] == "bytes");
    assert(!icon_assets::read_asset(root, "./icons/图标.txt", 4, data) && data.len == 0);
    assert(!icon_assets::read_asset(root, "./icons/图标.txt", -1, data));
    assert(!icon_assets::read_asset(root, "../extension-other/secret", 256, data));
    assert(!icon_assets::read_asset(root, "icons/../../extension-other/secret", 256, data));
    assert(!icon_assets::read_asset(root, str(outside, "/secret"), 256, data));
    assert(!icon_assets::read_asset(root, "https://local.test/图标.txt", 128, data));
    assert(!icon_assets::read_asset(root, "C:\\extension\\icons\\图标.txt", 128, data));
    assert(!icon_assets::read_asset(root, "icons/图标.txt\x00.js", 256, data));
    assert(!icon_assets::read_asset(str(root, "\x00.js"), "icons/图标.txt", 256, data));
    assert(!icon_assets::read_asset(root, "icons", 512, data));
    assert(!icon_assets::read_asset(root, "./icons/图标.txt/", 256, data));
    assert(!icon_assets::read_asset(root, "", 256, data));
    assert(symlink(outside, str(root, "/linked")));
    assert(symlink(str(outside, "/secret"), str(root, "/icons/here")));
    assert(!icon_assets::read_asset(root, "linked/secret", 256, data));
    assert(!icon_assets::read_asset(root, "icons/here", 256, data));
    assert(!icon_assets::read_asset(str(root, "/linked/"), "secret", 256, data));
    let fifo = str(root, "/icons/fifo");
    let id = spawn(str("/usr/bin/mkfifo\x00", fifo, "\x00\x00"), "", "", 2000);
    assert(id >= 0 && wait(id as u64) == 0);
    child_close(id as u64);
    assert(!icon_assets::read_asset(root, "icons/fifo", 256, data) && data.len == 0);
    write_stdout("PASS local reads allow relative parent references inside the extension, reject escapes, symlinks, NUL, FIFO and oversize input\n");
}

fn test_svg(root: const u8[:]) {
    let path = str(root, "/icons/图标.svg");
    var data: u8[>..] = [];
    let svg = "<svg viewBox='0 0 2 1'><rect width='1' height='1' fill='#dc0d96' opacity='0.5'/><rect x='1' width='1' height='1' fill='#0128b4'/></svg>";
    assert(os::write_file_atomic(path, svg));
    assert(icon_assets::decode_icon(root, "./dist/../icons/图标.svg", data));
    assert(data.len == 16384);
    let left = 4 * (32 * 64 + 16);
    let right = 4 * (32 * 64 + 48);
    assert(data[3] == 0 && data[data.len - 1] == 0);
    assert(data[left] == 220 && data[left + 1] == 13 && data[left + 2] == 150 && data[left + 3] == 128);
    assert(data[right] == 1 && data[right + 1] == 40 && data[right + 2] == 180 && data[right + 3] == 255);
    let styled = "<svg viewBox='0 0 2 1'><title>VSIX</title><g><rect width='1' height='1' fill='#fff' style='fill:#333;fill:#dc0d96; opacity: 0.5;'/></g><rect x='1' width='1' height='1' style='fill:#0128b4'/></svg>";
    assert(os::write_file_atomic(path, styled));
    assert(icon_assets::decode_icon(root, "icons/图标.svg", data));
    assert(data[left] == 220 && data[left + 1] == 13 && data[left + 2] == 150 && data[left + 3] == 128);
    assert(data[right] == 1 && data[right + 1] == 40 && data[right + 2] == 180 && data[right + 3] == 255);
    assert(os::write_file_atomic(path, "<svg><path style='fill:url(https://invalid.example/art)'/></svg>"));
    assert(!icon_assets::decode_icon(root, "icons/图标.svg", data));
    assert(os::write_file_atomic(path, "<svg><path style='bad;fill:#bbb'/></svg>"));
    assert(!icon_assets::decode_icon(root, "icons/图标.svg", data));
    let gradient = "\xef\xbb\xbf<svg viewBox='0 0 64 64'><defs><linearGradient id='a'><stop offset='0' stop-color='#ff0000'/><stop offset='1' stop-color='#0000ff'/></linearGradient></defs><rect width='64' height='64' fill='url(#a)'/></svg>";
    assert(os::write_file_atomic(str(root, "/icons/gradient.Svg"), gradient));
    assert(icon_assets::decode_icon(root, "icons/gradient.Svg", data));
    assert(data[left] > data[right] && data[right + 2] > data[left + 2]);
    assert(os::write_file_atomic(path, "<svg><path d='M'/></svg>"));
    assert(!icon_assets::decode_icon(root, "icons/图标.svg", data) && data.len == 0);
    assert(os::write_file_atomic(path, "<svg><image href='https://invalid.example/i.png'/></svg>"));
    assert(!icon_assets::decode_icon(root, "icons/图标.svg", data));
    var large: u8[>..] = [];
    for i in 513 { large.append("<g>"); }
    assert(os::write_file_atomic(path, large[..]));
    assert(!icon_assets::decode_icon(root, "icons/图标.svg", data));
    large.resize(262145, 32);
    assert(os::write_file_atomic(path, large[..]));
    assert(!icon_assets::decode_icon(root, "icons/图标.svg", data));
    write_stdout("PASS SVG straight alpha, colors, centering, malformed and oversized inputs\n");
}

fn test_png(root: const u8[:]) {
    // Two source pixels, one translucent. Their channels must remain straight.
    var png = [137 as u8, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 2, 0, 0, 0, 1,
        8, 6, 0, 0, 0, 244, 34, 127, 138, 0, 0, 0, 17, 73, 68, 65, 84, 120, 156, 99, 184, 195, 59, 173, 129,
        81, 99, 203, 127, 0, 16, 43, 3, 220, 159, 133, 175, 196, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130];
    let path = str(root, "/icons/color.png");
    var data: u8[>..] = [];
    assert(os::write_file_atomic(path, png));
    assert(icon_assets::decode_icon(root, "icons/color.png", data));
    assert(data.len == 16384);
    for y in 64 {
        for x in 64 {
            let i = 4 * (y * 64 + x);
            if y < 16 || y >= 48 { assert(data[i + 3] == 0); }
            else if x < 32 { assert(data[i] == 220 && data[i + 1] == 13 && data[i + 2] == 150 && data[i + 3] == 128); }
            else { assert(data[i] == 1 && data[i + 1] == 40 && data[i + 2] == 180 && data[i + 3] == 255); }
        }
    }
    assert(os::write_file_atomic(path, png[..31]));
    assert(!icon_assets::decode_icon(root, "icons/color.png", data) && data.len == 0);
    assert(icon_assets::image_fits(1024, 1024) && !icon_assets::image_fits(0, 1));
    assert(!icon_assets::image_fits(1, 1025) && !icon_assets::image_fits(4294967295, 1));
    png[16] = 127;
    assert(os::write_file_atomic(path, png));
    assert(!icon_assets::decode_icon(root, "icons/color.png", data));
    // A one-pixel-high stripe alternates orange and fully transparent green.
    // Shrinking it by half must retain the line without any green fringe.
    let stripe = [137 as u8, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 128, 0, 0, 0, 1,
        8, 6, 0, 0, 0, 22, 210, 166, 182, 0, 0, 0, 22, 73, 68, 65, 84, 120, 156, 99, 248, 159, 194, 250, 159,
        225, 89, 10, 195, 40, 205, 58, 34, 105, 0, 112, 164, 236, 65, 223, 43, 212, 111, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130];
    assert(os::write_file_atomic(path, stripe));
    assert(icon_assets::decode_icon(root, "icons/color.png", data));
    for x in 64 {
        let i = 4 * (31 * 64 + x);
        assert(data[i] == 255 && data[i + 1] == 100 && data[i + 2] == 5 && data[i + 3] == 128);
        assert(data[i - 256 + 3] == 0 && data[i + 256 + 3] == 0);
    }
    write_stdout("PASS PNG exact RGBA colors, centering, truncation and size limits\n");
}

// Optional compatibility pass over an existing theme's artwork. Never
// modify its source files or require a particular extension for normal CI.
fn inspect_icons(dir: const u8[:]) {
    var files: os::DirEntry[>..] = [];
    assert(os::read_dir(dir, files));
    var data: u8[>..] = [];
    var count: i64 = 0;
    var decoded: i64 = 0;
    var visible: i64 = 0;
    for i in files.len {
        let name = files[i].name[..];
        if files[i].kind != 1 || (!ends_with(name, ".png") && !ends_with(name, ".svg")) { continue; }
        count += 1;
        if icon_assets::decode_icon(dir, name, data) {
            assert(data.len == 16384);
            decoded += 1;
            var painted = false;
            for p in 4096 { if data[4 * p + 3] > 0 { painted = true; break; } }
            if painted {
                visible += 1;
                write_stdout(str("VisibleIcon: ", name, "\n"));
            }
            else { write_stdout(str("Transparent: ", name, "\n")); }
        } else {
            assert(data.len == 0);
            write_stdout(str("Fallback: ", name, "\n"));
        }
    }
    write_stdout(str("Decoded ", decoded, " of ", count, " external icons\n"));
    write_stdout(str("Visible ", visible, " of ", count, " external icons\n"));
    assert(visible > 0);
}

fn main() {
    let argv = args();
    if argv.len == 3 && argv[1] == "--inspect" { inspect_icons(argv[2]); return; }
    var tmp: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-icon-assets-", tmp));
    defer { let _ = os::remove_dir_all(tmp[..]); };
    let root = str(tmp[..], "/extension");
    test_reads(tmp[..], root);
    test_svg(root);
    test_png(root);
}
