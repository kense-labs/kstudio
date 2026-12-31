// macOS CoreText text pipeline matching GPUI gpui_fast_v2 glyph coverage.
// Linux and Windows keep the existing KUI atlas path when CoreText is absent.
namespace coretext_text;

import std;
import ffi;
import math;

const ATLAS_SIDE: i64 = 2048;
const TAN12_F32: f32 = 0.21255657076835632;
const TAN12_F64: f64 = 0.21255656167002213;

struct Rect { x: f64, y: f64, w: f64, h: f64 }

struct Face {
    ct: u64 = 0,
    upem: i64 = 2048,
    pt: f32 = 16.0,
    ascent_units: f32 = 0.0,
    descent_units: f32 = 0.0,
    synthetic: bool = false,
    ps_len: i64 = 0,
    ps: u8[64] = [0; 64],
}

struct Sprite {
    ox: i64 = 0,
    oy: i64 = 0,
    bw: i64 = 0,
    bh: i64 = 0,
    atlas_x: i64 = 0,
    atlas_y: i64 = 0,
    pix_off: i64 = 0,
}

struct ShapedGlyph {
    face: i64 = 0,
    gid: u32 = 0,
    x: f32 = 0.0,
    y: f32 = 0.0,
}

extern ptr fn call_u64_3u(fp: u64, a: u64, b: u64, c: u64) -> u64;
extern ptr fn call_u64_1u(fp: u64, a: u64) -> u64;
extern ptr fn call_u64_2u(fp: u64, a: u64, b: u64) -> u64;
extern ptr fn call_u64_0(fp: u64) -> u64;
extern ptr fn call_u64_u_f64_u(fp: u64, a: u64, b: f64, c: u64) -> u64;
extern ptr fn call_u64_u_f64_2u(fp: u64, a: u64, b: f64, c: u64, d: u64) -> u64;
extern ptr fn call_u64_u32_f64_u(fp: u64, a: u32, b: f64, c: u64) -> u64;
extern ptr fn call_u64_2u_2i64(fp: u64, a: u64, b: u64, c: i64, d: i64) -> u64;
extern ptr fn call_u64_u_i64(fp: u64, a: u64, b: i64) -> u64;
extern ptr fn call_u64_7u(fp: u64, a: u64, b: u64, c: u64, d: u64, e: u64, f: u64, g: u64) -> u64;
extern ptr fn call_u32_1u(fp: u64, a: u64) -> u32;
extern ptr fn call_f64_1u(fp: u64, a: u64) -> f64;
extern ptr fn call_i32_1u(fp: u64, a: u64) -> i32;
extern ptr fn call_i64_1u(fp: u64, a: u64) -> i64;
extern ptr fn call_rect_5u(fp: u64, a: u64, b: u64, c: u64, d: u64, e: u64) -> Rect;
extern ptr fn call_bool_str(fp: u64, a: u64, b: u64, c: i64, d: u32) -> u8;
extern ptr fn cf_dict(fp: u64, a: u64, b: u64, c: u64, d: i64, e: u64, f: u64) -> u64;
extern ptr fn cf_array(fp: u64, a: u64, b: u64, c: i64, d: u64) -> u64;
extern ptr fn attr_replace(fp: u64, a: u64, b: i64, c: i64, d: u64);
extern ptr fn attr_set(fp: u64, a: u64, b: i64, c: i64, d: u64, e: u64);
extern ptr fn run_glyphs(fp: u64, a: u64, b: i64, c: i64, d: u64);
extern ptr fn run_pos(fp: u64, a: u64, b: i64, c: i64, d: u64);
extern ptr fn cg_translate(fp: u64, a: u64, b: f64, c: f64);
extern ptr fn cg_scale(fp: u64, a: u64, b: f64, c: f64);
extern ptr fn cg_gray(fp: u64, a: u64, b: f64, c: f64);
extern ptr fn cg_bool(fp: u64, a: u64, b: u8);
extern ptr fn cg_i32(fp: u64, a: u64, b: i32);
extern ptr fn ct_draw(fp: u64, a: u64, b: u64, c: u64, d: u64, e: u64);
extern ptr fn call_void_1u(fp: u64, a: u64);
extern ptr fn call_u64_1u_i64(fp: u64, a: u64, b: i64) -> u64;

var g_ready: bool = false;
var g_tried: bool = false;
var g_faces: Face[>..] = [];
var g_family: i64[>..] = [];
var g_family_weight: f32[>..] = [];
var g_mono_face: i64 = -1;
var g_shaped: ShapedGlyph[>..] = [];
var g_ascent: f32 = 0.0;
var g_descent: f32 = 0.0;
var g_sprites: Sprite[>..] = [];
var g_sprite_face: i64[>..] = [];
var g_sprite_gid: u32[>..] = [];
var g_sprite_size: f32[>..] = [];
var g_sprite_dil: i64[>..] = [];
var g_sprite_vx: i64[>..] = [];
var g_sprite_italic: bool[>..] = [];
var g_sprite_pix: u8[>..] = [];
var g_atlas: u8[>..] = [];
var g_atlas_x: i64 = 1;
var g_atlas_y: i64 = 1;
var g_atlas_row_h: i64 = 0;
var g_atlas_dirty: bool = false;
var g_atlas_full: bool = false;
var g_atlas_scale: f32 = 0.0;

var g_cfstr: u64 = 0;
var g_cfrel: u64 = 0;
var g_get_cstr: u64 = 0;
var g_dict_create: u64 = 0;
var g_array_create: u64 = 0;
var g_array_count: u64 = 0;
var g_array_at: u64 = 0;
var g_dict_get: u64 = 0;
var g_kcb: u64 = 0;
var g_vcb: u64 = 0;
var g_acb: u64 = 0;
var g_fam_attr: u64 = 0;
var g_font_attr: u64 = 0;
var g_desc_attrs: u64 = 0;
var g_coll_descs: u64 = 0;
var g_coll_match: u64 = 0;
var g_font_desc: u64 = 0;
var g_copy_ps: u64 = 0;
var g_ct_copy: u64 = 0;
var g_ct_upem: u64 = 0;
var g_ct_size: u64 = 0;
var g_ct_ascent: u64 = 0;
var g_ct_descent: u64 = 0;
var g_ct_bound: u64 = 0;
var g_ct_draw: u64 = 0;
var g_ct_ui: u64 = 0;
var g_attr_new: u64 = 0;
var g_attr_replace: u64 = 0;
var g_attr_set: u64 = 0;
var g_attr_len: u64 = 0;
var g_line_new: u64 = 0;
var g_line_runs: u64 = 0;
var g_run_attrs: u64 = 0;
var g_run_count: u64 = 0;
var g_run_glyphs: u64 = 0;
var g_run_pos: u64 = 0;
var g_cspace: u64 = 0;
var g_cs_release: u64 = 0;
var g_cctx: u64 = 0;
var g_ctx_release: u64 = 0;
var g_translate: u64 = 0;
var g_scale: u64 = 0;
var g_gray: u64 = 0;
var g_aa_allow: u64 = 0;
var g_aa_should: u64 = 0;
var g_sp_pos_allow: u64 = 0;
var g_sp_pos_should: u64 = 0;
var g_sp_q_allow: u64 = 0;
var g_sp_q_should: u64 = 0;
var g_smooth: u64 = 0;
var g_draw_mode: u64 = 0;

fn available() -> bool {
    return g_ready;
}

fn atlas_side() -> i64
    ensures result == 2048
{
    return ATLAS_SIDE;
}

fn atlas_pixels() -> const u8[:] {
    return g_atlas[..];
}

fn atlas_dirty() -> bool {
    return g_atlas_dirty;
}

fn atlas_mark_clean() {
    g_atlas_dirty = false;
}

fn ui_weight(weight_code: i64) -> f32
    requires weight_code >= 0 && weight_code <= 3
    ensures regular_medium: (weight_code == 0 || weight_code == 1) == (result == 400.0)
    ensures semibold: (weight_code == 2) == (result == 600.0)
    ensures bold: (weight_code == 3) == (result == 700.0)
{
    if weight_code == 2 { return 600.0; }
    if weight_code == 3 { return 700.0; }
    return 400.0;
}

fn preview_tab_italic(text: const u8[:]) -> bool {
    if text.len == 7 && text[0] == 'W' && text[1] == 'e' && text[2] == 'l' && text[3] == 'c' && text[4] == 'o' && text[5] == 'm' && text[6] == 'e' {
        return true;
    }
    if text.len == 6 && text[0] == 0xE6 && text[1] == 0xAC && text[2] == 0xA2 && text[3] == 0xE8 && text[4] == 0xBF && text[5] == 0x8E {
        return true;
    }
    return false;
}

fn clamp_dilation(level: i64) -> i64
    ensures bounded: result >= 0 && result <= 4
{
    if level < 0 { return 0; }
    if level > 4 { return 4; }
    return level;
}

fn dilation_for_rgb(r: u8, g: u8, b: u8) -> i64 {
    let rf = (r as f32) / 255.0;
    let gf = (g as f32) / 255.0;
    let bf = (b as f32) / 255.0;
    let lum = ((0.2126 * rf) + (0.7152 * gf)) + (0.0722 * bf);
    // Native VC cannot interpret floor in every entry; clamp_dilation proves the 0..4 bound.
    return clamp_dilation(floor((4.0 * lum) + 0.5) as i64);
}

fn sprite_bitmap_width(bounds_w: i64, vx: i64) -> i64
    requires bounds_w >= 0 && bounds_w <= 4096 && vx >= 0 && vx <= 3
    ensures nonneg: result >= 0
    ensures at_most: result <= 4097
{
    if vx == 0 { return bounds_w; }
    return bounds_w + 1;
}

fn rust_round_f32(v: f32) -> f32 {
    let fl = floor(v);
    let diff = v - fl;
    if diff < 0.5 { return fl; }
    if diff > 0.5 { return fl + 1.0; }
    if v >= 0.0 { return fl + 1.0; }
    return ceil(v) - 1.0;
}

fn rhtz(v: f32) -> f32 {
    let a = abs(v) - 0.5;
    let c = ceil(a);
    if v < 0.0 { return -c; }
    return c;
}

fn quantize_axis(value: f32, variants: i64) -> f32, i64
    requires variants >= 1 && variants <= 4
{
    let whole = floor(value);
    let steps = rhtz((value - whole) * variants) as i64;
    var carry = steps / variants;
    if steps < 0 && (steps % variants) != 0 { carry = carry; }
    let rem = steps - carry * variants;
    return whole + carry, rem;
}

fn chromium_baseline(line_height: f32, ascent: f32, descent: f32, scale: f32) -> f32
    requires scale > 0.0
{
    let a = rust_round_f32(ascent * scale);
    let d = rust_round_f32(descent * scale);
    let lh = line_height * scale;
    let inner = ((lh - a) - d) / 2.0;
    let b_phys = floor(inner) + a;
    return b_phys / scale;
}

fn min4(a: f32, b: f32, c: f32, d: f32) -> f32 {
    var m = a;
    if b < m { m = b; }
    if c < m { m = c; }
    if d < m { m = d; }
    return m;
}

fn max4(a: f32, b: f32, c: f32, d: f32) -> f32 {
    var m = a;
    if b > m { m = b; }
    if c > m { m = c; }
    if d > m { m = d; }
    return m;
}

fn cfstring(text: const u8[:]) -> u64 {
    var buf: u8[>..] = [];
    buf.append(text);
    buf.push(0);
    return call_u64_3u(g_cfstr, 0, ffi::slice_ptr(buf[..]), 0x08000100);
}

fn release(p: u64) {
    if p != 0 { let _ = call_i32_1u(g_cfrel, p); }
}

fn read_ps(font: u64, face: Face&) -> bool {
    let s = call_u64_1u(g_copy_ps, font);
    if s == 0 { return false; }
    var buf: u8[64] = [0; 64];
    let ok = call_bool_str(g_get_cstr, s, ffi::slice_ptr(buf[..]), 64, 0x08000100);
    release(s);
    if ok == 0 { return false; }
    var n: i64 = 0;
    while n < 63 && buf[n] != 0 {
        face.ps[n] = buf[n];
        n += 1;
    }
    face.ps_len = n;
    return n > 0;
}

fn ps_eq_face(face: const Face&, other: u64) -> bool {
    var tmp = Face {};
    if !read_ps(other, tmp) { return false; }
    if tmp.ps_len != face.ps_len { return false; }
    var i: i64 = 0;
    while i < face.ps_len {
        if tmp.ps[i] != face.ps[i] { return false; }
        i += 1;
    }
    return true;
}

fn fill_metrics(face: Face&) {
    face.upem = call_u32_1u(g_ct_upem, face.ct);
    face.pt = call_f64_1u(g_ct_size, face.ct) as f32;
    if face.pt <= 0.0 { face.pt = 16.0; }
    if face.upem <= 0 { face.upem = 2048; }
    let upp = face.upem / face.pt;
    face.ascent_units = (call_f64_1u(g_ct_ascent, face.ct) as f32) * upp;
    face.descent_units = (-(call_f64_1u(g_ct_descent, face.ct) as f32)) * upp;
}

fn sized_copy(font: u64, size: f32, italic: bool) -> u64 {
    if !italic { return call_u64_u_f64_2u(g_ct_copy, font, size, 0, 0); }
    var matrix: u8[48] = [0; 48];
    let p = ffi::slice_ptr(matrix[..]);
    ffi::store_f64(p, 1.0);
    ffi::store_f64(p + 8, 0.0);
    ffi::store_f64(p + 16, TAN12_F64);
    ffi::store_f64(p + 24, 1.0);
    ffi::store_f64(p + 32, 0.0);
    ffi::store_f64(p + 40, 0.0);
    return call_u64_u_f64_2u(g_ct_copy, font, size, p, 0);
}

fn find_face_ps(font: u64) -> i64 {
    var i: i64 = 0;
    while i < g_faces.len {
        if !g_faces[i].synthetic && ps_eq_face(g_faces[i], font) { return i; }
        i += 1;
    }
    return -1;
}

fn register_face(font: u64, synthetic: bool) -> i64 {
    var face = Face { ct: font, synthetic: synthetic, .. };
    let _ = read_ps(font, face);
    fill_metrics(face);
    g_faces.push(face);
    return g_faces.len - 1;
}

fn select_family_weight(weight: f32) -> i64 {
    var best: i64 = 0;
    var best_d: f32 = 10000.0;
    var i: i64 = 0;
    while i < g_family.len {
        let d = abs(g_family_weight[i] - weight);
        if d < best_d {
            best_d = d;
            best = g_family[i];
        }
        i += 1;
    }
    return best;
}

fn italic_face(base: i64) -> i64 {
    if base < 0 || base >= g_faces.len { return base; }
    var i: i64 = 0;
    while i < g_faces.len {
        if g_faces[i].synthetic && g_faces[i].ct == g_faces[base].ct { return i; }
        i += 1;
    }
    let id = register_face(g_faces[base].ct, true);
    return id;
}

fn load_family() -> bool {
    let family = cfstring(".AppleSystemUIFont");
    if family == 0 { return false; }
    var keys: u8[8] = [0; 8];
    var vals: u8[8] = [0; 8];
    ffi::store_u64(ffi::slice_ptr(keys[..]), g_fam_attr);
    ffi::store_u64(ffi::slice_ptr(vals[..]), family);
    let dict = cf_dict(g_dict_create, 0, ffi::slice_ptr(keys[..]), ffi::slice_ptr(vals[..]), 1, g_kcb, g_vcb);
    let desc = call_u64_1u(g_desc_attrs, dict);
    var items: u8[8] = [0; 8];
    ffi::store_u64(ffi::slice_ptr(items[..]), desc);
    let qarr = cf_array(g_array_create, 0, ffi::slice_ptr(items[..]), 1, g_acb);
    let coll = call_u64_2u(g_coll_descs, qarr, 0);
    let matched = call_u64_2u(g_coll_match, coll, 0);
    release(family);
    release(dict);
    release(desc);
    release(qarr);
    release(coll);
    if matched == 0 { return false; }
    let n = call_i64_1u(g_array_count, matched);
    var i: i64 = 0;
    while i < n {
        let fd = call_u64_u_i64(g_array_at, matched, i);
        let font = call_u64_u_f64_u(g_font_desc, fd, 16.0, 0);
        if font != 0 {
            let id = register_face(font, false);
            g_family.push(id);
            var w: f32 = 400.0;
            // CoreText family order is not weight-sorted; recover weight from the PostScript stem.
            if g_faces[id].ps_len >= 12 {
                // default Regular; named stems override below
            }
            let ps = g_faces[id].ps;
            let nps = g_faces[id].ps_len;
            if nps >= 13 && ps[6] == 'S' && ps[7] == 'e' && ps[8] == 'm' { w = 600.0; }
            else if nps >= 11 && ps[6] == 'M' && ps[7] == 'e' && ps[8] == 'd' { w = 530.0; }
            else if nps >= 10 && ps[6] == 'B' && ps[7] == 'o' && ps[8] == 'l' { w = 700.0; }
            g_family_weight.push(w);
        }
        i += 1;
    }
    release(matched);
    return g_family.len > 0;
}

fn ensure_atlas() {
    if g_atlas.len == ATLAS_SIDE * ATLAS_SIDE * 4 { return; }
    g_atlas.resize(ATLAS_SIDE * ATLAS_SIDE * 4, 0);
    g_atlas_dirty = true;
}

// Never recycle a coordinate while a pending vertex still references it.
// The renderer discards the whole text batch before resetting this cache.
fn reset_atlas(scale: f32) {
    g_sprites.clear();
    g_sprite_face.clear();
    g_sprite_gid.clear();
    g_sprite_size.clear();
    g_sprite_dil.clear();
    g_sprite_vx.clear();
    g_sprite_italic.clear();
    g_sprite_pix.clear();
    g_atlas.clear();
    g_atlas_x = 1;
    g_atlas_y = 1;
    g_atlas_row_h = 0;
    g_atlas_full = false;
    g_atlas_scale = scale;
    ensure_atlas();
}

fn fits_atlas_axis(origin: i64, extent: i64) -> bool
    ensures bounds: !result || (origin > 0 && origin < 2047 && extent > 0 && extent <= 2047 - origin)
    ensures available: !(origin > 0 && origin < 2047 && extent > 0 && extent <= 2047 - origin) || result
{
    return origin > 0 && origin < ATLAS_SIDE - 1 && extent > 0 && extent <= ATLAS_SIDE - 1 - origin;
}

fn pack_sprite(sprite: Sprite&, pix: const u8[:]) -> bool {
    ensure_atlas();
    let w = sprite.bw;
    let h = sprite.bh;
    if !fits_atlas_axis(1, w) || !fits_atlas_axis(1, h) || pix.len < w * h { return false; }
    if !fits_atlas_axis(g_atlas_x, w) {
        g_atlas_x = 1;
        g_atlas_y += g_atlas_row_h + 1;
        g_atlas_row_h = 0;
    }
    if !fits_atlas_axis(g_atlas_y, h) {
        g_atlas_full = true;
        return false;
    }
    sprite.atlas_x = g_atlas_x;
    sprite.atlas_y = g_atlas_y;
    var y: i64 = 0;
    while y < h {
        var x: i64 = 0;
        while x < w {
            let cov = pix[y * w + x];
            let dst = ((sprite.atlas_y + y) * ATLAS_SIDE + (sprite.atlas_x + x)) * 4;
            g_atlas[dst] = 255;
            g_atlas[dst + 1] = 255;
            g_atlas[dst + 2] = 255;
            g_atlas[dst + 3] = cov;
            x += 1;
        }
        y += 1;
    }
    g_atlas_x += w + 1;
    if h > g_atlas_row_h { g_atlas_row_h = h; }
    g_atlas_dirty = true;
    return true;
}

fn raster_bounds(face: const Face&, gid: u32, font_size: f32, scale: f32, italic: bool) -> i64, i64, i64, i64 {
    var glyph: u8[8] = [0; 8];
    ffi::store_u32(ffi::slice_ptr(glyph[..]), gid);
    let r = call_rect_5u(g_ct_bound, face.ct, 0, ffi::slice_ptr(glyph[..]), 0, 1);
    let upp32 = face.upem / face.pt;
    let ux = (r.x as f32) * upp32;
    let uy = (r.y as f32) * upp32;
    let uw = (r.w as f32) * upp32;
    let uh = (r.h as f32) * upp32;
    let s = font_size / face.upem;
    let tx = ux * s;
    let ty = uy * s;
    let tw = uw * s;
    let th = uh * s;
    let nx = tx;
    let ny = (-ty) - th;
    let rx = nx + tw;
    let by = ny + th;
    var m01: f32 = 0.0;
    if italic { m01 = -(scale * TAN12_F32); }
    let x00 = (scale * nx) + (m01 * ny);
    let y00 = scale * ny;
    let x10 = (scale * rx) + (m01 * ny);
    let y10 = scale * ny;
    let x01 = (scale * nx) + (m01 * by);
    let y01 = scale * by;
    let x11 = (scale * rx) + (m01 * by);
    let y11 = scale * by;
    let min_x = min4(x00, x10, x01, x11);
    let max_x = max4(x00, x10, x01, x11);
    let min_y = min4(y00, y10, y01, y11);
    let max_y = max4(y00, y10, y01, y11);
    let lr_x = min_x + (max_x - min_x);
    let lr_y = min_y + (max_y - min_y);
    let x0 = floor(min_x) as i64;
    let y0 = floor(min_y) as i64;
    let x1 = ceil(lr_x) as i64;
    let y1 = ceil(lr_y) as i64;
    return x0 - 1, y0 - 1, (x1 - x0) + 2, (y1 - y0) + 2;
}

fn find_sprite(face: i64, gid: u32, size: f32, dil: i64, vx: i64, italic: bool) -> i64 {
    var i: i64 = 0;
    while i < g_sprites.len {
        if g_sprite_face[i] == face && g_sprite_gid[i] == gid && g_sprite_size[i] == size && g_sprite_dil[i] == dil && g_sprite_vx[i] == vx && g_sprite_italic[i] == italic {
            return i;
        }
        i += 1;
    }
    return -1;
}

fn raster_sprite(face_id: i64, gid: u32, font_size: f32, dil: i64, vx: i64, italic: bool) -> i64 {
    return raster_sprite_scaled(face_id, gid, font_size, dil, vx, italic, 2.0);
}

fn raster_sprite_scaled(face_id: i64, gid: u32, font_size: f32, dil: i64, vx: i64, italic: bool, scale: f32) -> i64 {
    if scale <= 0.0 { return -1; }
    if g_atlas_scale != scale { reset_atlas(scale); }
    let hit = find_sprite(face_id, gid, font_size, dil, vx, italic);
    if hit >= 0 { return hit; }
    if face_id < 0 || face_id >= g_faces.len { return -1; }
    let face = g_faces[face_id];
    let ox, oy, bw0, bh = raster_bounds(face, gid, font_size, scale, italic);
    if bw0 <= 0 || bh <= 0 { return -1; }
    let bw = sprite_bitmap_width(bw0, vx);
    let nbytes = bw * bh;
    if nbytes <= 0 || nbytes > 65536 { return -1; }
    let pix_ptr = ffi::alloc(nbytes);
    if pix_ptr == 0 { return -1; }
    var zi: i64 = 0;
    while zi < nbytes {
        ffi::store_u8(pix_ptr + (zi as u64), 0);
        zi += 1;
    }
    let cs = call_u64_0(g_cspace);
    let ctx = call_u64_7u(g_cctx, pix_ptr, bw as u64, bh as u64, 8, bw as u64, cs, 7);
    if ctx == 0 {
        call_void_1u(g_cs_release, cs);
        ffi::free(pix_ptr);
        return -1;
    }
    cg_translate(g_translate, ctx, -ox, oy + bh);
    cg_scale(g_scale, ctx, scale, scale);
    cg_i32(g_draw_mode, ctx, 0);
    cg_bool(g_aa_allow, ctx, 1);
    cg_bool(g_aa_should, ctx, 1);
    cg_bool(g_sp_pos_allow, ctx, 1);
    cg_bool(g_sp_pos_should, ctx, 1);
    cg_bool(g_sp_q_allow, ctx, 0);
    cg_bool(g_sp_q_should, ctx, 0);
    if dil > 0 {
        cg_bool(g_smooth, ctx, 1);
        cg_gray(g_gray, ctx, dil * 0.25, 1.0);
    } else {
        cg_gray(g_gray, ctx, 0.0, 1.0);
    }
    let draw_font = sized_copy(face.ct, font_size, italic);
    let shift_x = (vx / 4.0) / scale;
    var gbuf: u8[8] = [0; 8];
    ffi::store_u32(ffi::slice_ptr(gbuf[..]), gid);
    var pos: u8[16] = [0; 16];
    ffi::store_f64(ffi::slice_ptr(pos[..]), shift_x);
    ffi::store_f64(ffi::slice_ptr(pos[..]) + 8, 0.0);
    if draw_font != 0 {
        ct_draw(g_ct_draw, draw_font, ffi::slice_ptr(gbuf[..]), ffi::slice_ptr(pos[..]), 1, ctx);
        release(draw_font);
    }
    call_void_1u(g_ctx_release, ctx);
    call_void_1u(g_cs_release, cs);
    var pix: u8[>..] = [];
    zi = 0;
    while zi < nbytes {
        pix.push(ffi::load_u8(pix_ptr + (zi as u64)));
        zi += 1;
    }
    ffi::free(pix_ptr);
    var sprite = Sprite { ox: ox, oy: oy, bw: bw, bh: bh, pix_off: g_sprite_pix.len, .. };
    if !pack_sprite(sprite, pix[..]) { return -1; }
    g_sprite_pix.append(pix[..]);
    g_sprites.push(sprite);
    g_sprite_face.push(face_id);
    g_sprite_gid.push(gid);
    g_sprite_size.push(font_size);
    g_sprite_dil.push(dil);
    g_sprite_vx.push(vx);
    g_sprite_italic.push(italic);
    return g_sprites.len - 1;
}

fn sprite_at(idx: i64) -> Sprite {
    if idx < 0 || idx >= g_sprites.len { return Sprite {}; }
    return g_sprites[idx];
}

fn layout_line(text: const u8[:], font_size: f32, weight_code: i64, italic: bool) -> bool {
    return layout_line_ex(text, font_size, weight_code, italic, false);
}

fn layout_line_ex(text: const u8[:], font_size: f32, weight_code: i64, italic: bool, mono: bool) -> bool {
    g_shaped.resize(0);
    g_ascent = 0.0;
    g_descent = 0.0;
    if !g_ready || text.len == 0 { return false; }
    let weight = ui_weight(weight_code);
    var base = if mono && g_mono_face >= 0 { g_mono_face } else { select_family_weight(weight) };
    if italic { base = italic_face(base); }
    if base < 0 || base >= g_faces.len { return false; }
    let face = g_faces[base];
    let fscale = font_size / face.upem;
    g_ascent = face.ascent_units * fscale;
    g_descent = -(face.descent_units * fscale);
    let attr = call_u64_1u_i64(g_attr_new, 0, 0);
    if attr == 0 { return false; }
    let s = cfstring(text);
    if s == 0 { release(attr); return false; }
    attr_replace(g_attr_replace, attr, 0, 0, s);
    let ulen = call_i64_1u(g_attr_len, attr);
    let sized = sized_copy(face.ct, font_size, italic || face.synthetic);
    if sized == 0 { release(s); release(attr); return false; }
    attr_set(g_attr_set, attr, 0, ulen, g_font_attr, sized);
    let line = call_u64_1u(g_line_new, attr);
    release(s);
    release(sized);
    release(attr);
    if line == 0 { return false; }
    let runs = call_u64_1u(g_line_runs, line);
    let rc = if runs == 0 { 0 } else { call_i64_1u(g_array_count, runs) };
    var ri: i64 = 0;
    while ri < rc {
        let run = call_u64_u_i64(g_array_at, runs, ri);
        let attrs = call_u64_1u(g_run_attrs, run);
        let rf = call_u64_2u(g_dict_get, attrs, g_font_attr);
        var run_face = find_face_ps(rf);
        if run_face < 0 { run_face = register_face(call_u64_u_f64_2u(g_ct_copy, rf, 16.0, 0, 0), false); }
        if italic { run_face = italic_face(run_face); }
        if run_face >= 0 && run_face < g_faces.len {
            let run_scale = font_size / g_faces[run_face].upem;
            let run_ascent = g_faces[run_face].ascent_units * run_scale;
            let run_descent = -(g_faces[run_face].descent_units * run_scale);
            if run_ascent > g_ascent { g_ascent = run_ascent; }
            if run_descent > g_descent { g_descent = run_descent; }
        }
        let gc = call_i64_1u(g_run_count, run);
        if gc > 0 {
            let gid_ptr = ffi::alloc(gc * 2 + 2);
            let pos_ptr = ffi::alloc(gc * 16);
            run_glyphs(g_run_glyphs, run, 0, gc, gid_ptr);
            run_pos(g_run_pos, run, 0, gc, pos_ptr);
            var gi: i64 = 0;
            while gi < gc {
                let gid = ffi::load_u32(gid_ptr + ((gi * 2) as u64)) & 0xFFFF;
                let gx = ffi::load_f64(pos_ptr + ((gi * 16) as u64)) as f32;
                let gy = ffi::load_f64(pos_ptr + ((gi * 16 + 8) as u64)) as f32;
                g_shaped.push(ShapedGlyph { face: run_face, gid: gid, x: gx, y: gy, .. });
                gi += 1;
            }
            ffi::free(gid_ptr);
            ffi::free(pos_ptr);
        }
        ri += 1;
    }
    release(line);
    return g_shaped.len > 0;
}

fn shaped_count() -> i64 { return g_shaped.len; }
fn shaped_glyph(i: i64) -> ShapedGlyph {
    if i < 0 || i >= g_shaped.len { return ShapedGlyph {}; }
    return g_shaped[i];
}
fn layout_ascent() -> f32 { return g_ascent; }
fn layout_descent() -> f32 { return g_descent; }

fn ensure_init() -> bool {
    if g_tried { return g_ready; }
    g_tried = true;
    let ct = ffi::dlopen("/System/Library/Frameworks/CoreText.framework/CoreText");
    let cg = ffi::dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics");
    let cf = ffi::dlopen("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation");
    if ct == 0 || cg == 0 || cf == 0 { return false; }
    g_cfstr = ffi::dlsym(cf, "CFStringCreateWithCString");
    g_cfrel = ffi::dlsym(cf, "CFRelease");
    g_get_cstr = ffi::dlsym(cf, "CFStringGetCString");
    g_dict_create = ffi::dlsym(cf, "CFDictionaryCreate");
    g_array_create = ffi::dlsym(cf, "CFArrayCreate");
    g_array_count = ffi::dlsym(cf, "CFArrayGetCount");
    g_array_at = ffi::dlsym(cf, "CFArrayGetValueAtIndex");
    g_dict_get = ffi::dlsym(cf, "CFDictionaryGetValue");
    g_kcb = ffi::dlsym(cf, "kCFTypeDictionaryKeyCallBacks");
    g_vcb = ffi::dlsym(cf, "kCFTypeDictionaryValueCallBacks");
    g_acb = ffi::dlsym(cf, "kCFTypeArrayCallBacks");
    let fam_sym = ffi::dlsym(ct, "kCTFontFamilyNameAttribute");
    let font_sym = ffi::dlsym(ct, "kCTFontAttributeName");
    if fam_sym != 0 { g_fam_attr = ffi::load_u64(fam_sym); }
    if font_sym != 0 { g_font_attr = ffi::load_u64(font_sym); }
    g_desc_attrs = ffi::dlsym(ct, "CTFontDescriptorCreateWithAttributes");
    g_coll_descs = ffi::dlsym(ct, "CTFontCollectionCreateWithFontDescriptors");
    g_coll_match = ffi::dlsym(ct, "CTFontCollectionCreateMatchingFontDescriptors");
    g_font_desc = ffi::dlsym(ct, "CTFontCreateWithFontDescriptor");
    g_copy_ps = ffi::dlsym(ct, "CTFontCopyPostScriptName");
    g_ct_copy = ffi::dlsym(ct, "CTFontCreateCopyWithAttributes");
    g_ct_upem = ffi::dlsym(ct, "CTFontGetUnitsPerEm");
    g_ct_size = ffi::dlsym(ct, "CTFontGetSize");
    g_ct_ascent = ffi::dlsym(ct, "CTFontGetAscent");
    g_ct_descent = ffi::dlsym(ct, "CTFontGetDescent");
    g_ct_bound = ffi::dlsym(ct, "CTFontGetBoundingRectsForGlyphs");
    g_ct_draw = ffi::dlsym(ct, "CTFontDrawGlyphs");
    g_ct_ui = ffi::dlsym(ct, "CTFontCreateUIFontForLanguage");
    g_attr_new = ffi::dlsym(cf, "CFAttributedStringCreateMutable");
    g_attr_replace = ffi::dlsym(cf, "CFAttributedStringReplaceString");
    g_attr_set = ffi::dlsym(cf, "CFAttributedStringSetAttribute");
    g_attr_len = ffi::dlsym(cf, "CFAttributedStringGetLength");
    g_line_new = ffi::dlsym(ct, "CTLineCreateWithAttributedString");
    g_line_runs = ffi::dlsym(ct, "CTLineGetGlyphRuns");
    g_run_attrs = ffi::dlsym(ct, "CTRunGetAttributes");
    g_run_count = ffi::dlsym(ct, "CTRunGetGlyphCount");
    g_run_glyphs = ffi::dlsym(ct, "CTRunGetGlyphs");
    g_run_pos = ffi::dlsym(ct, "CTRunGetPositions");
    g_cspace = ffi::dlsym(cg, "CGColorSpaceCreateDeviceGray");
    g_cs_release = ffi::dlsym(cg, "CGColorSpaceRelease");
    g_cctx = ffi::dlsym(cg, "CGBitmapContextCreate");
    g_ctx_release = ffi::dlsym(cg, "CGContextRelease");
    g_translate = ffi::dlsym(cg, "CGContextTranslateCTM");
    g_scale = ffi::dlsym(cg, "CGContextScaleCTM");
    g_gray = ffi::dlsym(cg, "CGContextSetGrayFillColor");
    g_aa_allow = ffi::dlsym(cg, "CGContextSetAllowsAntialiasing");
    g_aa_should = ffi::dlsym(cg, "CGContextSetShouldAntialias");
    g_sp_pos_allow = ffi::dlsym(cg, "CGContextSetAllowsFontSubpixelPositioning");
    g_sp_pos_should = ffi::dlsym(cg, "CGContextSetShouldSubpixelPositionFonts");
    g_sp_q_allow = ffi::dlsym(cg, "CGContextSetAllowsFontSubpixelQuantization");
    g_sp_q_should = ffi::dlsym(cg, "CGContextSetShouldSubpixelQuantizeFonts");
    g_smooth = ffi::dlsym(cg, "CGContextSetShouldSmoothFonts");
    g_draw_mode = ffi::dlsym(cg, "CGContextSetTextDrawingMode");
    if g_cfstr == 0 || g_fam_attr == 0 || g_font_attr == 0 || g_line_new == 0 || g_ct_draw == 0 { return false; }
    if !load_family() { return false; }
    let mono = call_u64_u32_f64_u(g_ct_ui, 1, 16.0, 0);
    if mono != 0 { g_mono_face = register_face(mono, false); }
    ensure_atlas();
    g_ready = true;
    return true;
}
