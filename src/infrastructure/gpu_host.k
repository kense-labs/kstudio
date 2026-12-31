// Kense Infrastructure Layer: Native Metal/Vulkan/D3D12 GPU Renderer for KUI + KGPUI.
// Renders official `kui_ui::DrawList` produced by `kui` + `kgpui::Tree` using `gfx` + `ui::FontAtlas`,
// with exact subpixel CJK-to-Latin optical vertical alignment and crisp high-DPI typography.

namespace gpu_host;

import std;
import vec;
import math;
import gfx;
import ui;
import kgpui;
import kgpui.desktop;
import kui;
import src.infrastructure.icon_labels;
import src.infrastructure.coretext_text;

let FONT_LATIN_MEDIUM:   const u8[:] = embed_file("../../assets/fonts/LatinMedium.ttf");
let FONT_LATIN_SEMIBOLD: const u8[:] = embed_file("../../assets/fonts/LatinSemiBold.ttf");
let FONT_MONO_REGULAR:   const u8[:] = embed_file("../../assets/fonts/FiraCode-Regular.ttf");
let FONT_CJK_SANS:       const u8[:] = embed_file("../../assets/fonts/KUIInputSans.ttf");

struct ViewportUniform {
    viewport: float4,
}

struct QuadClip {
    rect: float4,
    radii: float4,
}

struct QuadUniform {
    rect: float4,
    radii: float4,
    fill: float4,
    fill_end: float4,
    border_color: float4,
    border_w: float4,
    extra: float4,
}

struct ShadowUniform {
    rect: float4,
    radii: float4,
    color: float4,
    params: float4,
}

struct GlowUniform {
    bounds: float4,
    color: float4,
    profile: float4,
}

struct WipeUniform {
    params: float4, // x = reveal edge [0..1], y = feather UV, z = dir (+1 L->R, -1 R->L), w = unused
    hole:   float4, // x = hx0, y = hy0, z = hx1, w = hy1 in normalized UV (live theme button opening)
}

struct UnitVert {
    pos: float2,
}

struct GlyphVert {
    pos: float2,
    uv: float2,
    color: float4,
}

// The atlas API takes ascent-to-descent height. KUI specifies the em size.
// Factors are (hhea.ascent - hhea.descent) / head.unitsPerEm in these faces.
const LATIN_EM_HEIGHT: f32 = 2478.0 / 2048.0;
const SYSTEM_EM_HEIGHT: f32 = 2412.0 / 2048.0;
const MONO_EM_HEIGHT: f32 = 2624.0 / 2000.0;
const CJK_EM_HEIGHT: f32 = 1448.0 / 1000.0;

struct GpuFontSlot {
    em_height: f32 = LATIN_EM_HEIGHT,
    font: ui::Font = ui::Font { id: 0 },
    size_px: f32 = 14.0,
    weight: kui_ui::FontWeight = kui_ui::FontWeight.Regular,
    family: kui_ui::FontFamily = kui_ui::FontFamily.Sans,
    // Measured optical midpoint of Latin capital 'H' in unscaled font pixels
    cap_mid_y: f32 = 0.0,
    // 128-entry flat ASCII glyph cache (eliminates thousands of per-frame ui::find_glyph FFI calls)
    ascii_ok: bool[128] = [false; 128],
    ascii_g:  ui::FontGlyph[128] = [ui::FontGlyph { .. }; 128],
}

root struct GpuRenderer {
    initialized: bool = false,
    quad_pipe: gfx::Pipeline = gfx::Pipeline { id: 0 },
    shadow_pipe: gfx::Pipeline = gfx::Pipeline { id: 0 },
    glow_pipe: gfx::Pipeline = gfx::Pipeline { id: 0 },
    path_pipe: gfx::Pipeline = gfx::Pipeline { id: 0 },
    glyph_pipe: gfx::Pipeline = gfx::Pipeline { id: 0 },
    wipe_pipe: gfx::Pipeline = gfx::Pipeline { id: 0 },
    wipe_tex: gfx::Texture = gfx::Texture { id: 0 },
    wipe_w: i64 = 0,
    wipe_h: i64 = 0,
    unit_vb: gfx::Buffer = gfx::Buffer { id: 0 },
    linear_sampler: gfx::Sampler = gfx::Sampler { id: 0 },
    nearest_sampler: gfx::Sampler = gfx::Sampler { id: 0 },

    atlas: ui::FontAtlas = ui::FontAtlas { id: 0 },
    atlas_tex: gfx::Texture = gfx::Texture { id: 0 },
    coretext_tex: gfx::Texture = gfx::Texture { id: 0 },
    coretext_ready: bool = false,
    images: gfx::Texture[>..] = [],
    image_sizes: int2[>..] = [],
    image_offsets: i64[>..] = [],
    image_tints: float4[>..] = [],
    image_pixels: u8[>..] = [],
    atlas_scale: f32 = 1.0,
    fonts: GpuFontSlot[>..] = [],
    cjk_font: ui::Font = ui::Font { id: 0 },
    cjk_size: f32 = 18.0,
    // Measured optical midpoint of CJK ideograph '中' (U+4E2D) in unscaled cjk_font pixels
    cjk_mid_y: f32 = 0.0,
    // macOS Symbol/Dingbat fallback font (renders ➜ U+279C, ❯ U+276F, ✔, ✘, ⚡ crisply in terminal!)
    sym_font: ui::Font = ui::Font { id: 0 },
    sym_size: f32 = 18.0,
    sym_mid_y: f32 = 0.0,
    // 4096-entry direct-mapped O(1) CJK glyph cache (eliminates per-frame FFI find_glyph misses on Chinese UI)
    cjk_cache_cp: u32[4096] = [0; 4096],
    cjk_cache_ok: bool[4096] = [false; 4096],
    cjk_cache_g:  ui::FontGlyph[4096] = [ui::FontGlyph { .. }; 4096],

    // Triple-buffered Metal vertex/instance ring (eliminates cycle=false GPU/CPU pipeline stalls at 120Hz)
    ring_idx: i64 = 0,
    path_vb: gfx::Buffer[3] = [gfx::Buffer { id: 0 }; 3],
    path_vb_cap: i64[3] = [0; 3],
    glyph_vb: gfx::Buffer[3] = [gfx::Buffer { id: 0 }; 3],
    glyph_vb_cap: i64[3] = [0; 3],
    quad_inst_vb: gfx::Buffer[3] = [gfx::Buffer { id: 0 }; 3],
    quad_inst_cap: i64[3] = [0; 3],
    quad_inst_scratch: QuadUniform[>..] = [],
    quad_op_inst: i64[>..] = [],
    quad_clips: QuadClip[>..] = [],
    clip_stack_scratch: kui_ui::Bounds[>..] = [],
    glyph_cache_serial: i64 = 0,
    glyph_verts_scratch: GlyphVert[>..] = [],
    cached_text_ranges: int2[>..] = [],
    cached_raster_start: i32 = 0,
    last_draw_calls: i64 = 0,
    reused_clear: bool = false,
    // Zero-copy caller-owned external GPU render targets (exact Z-order via 4-byte Raster sentinel)
    ext_surfaces: gfx::Texture[8] = [gfx::Texture { id: 0 }; 8],
    ext_rects: kui_ui::Bounds[8] = [kui_ui::Bounds { .. }; 8],
    raster_ext_slots: i32[>..] = [],
}

fn gpu_bind_external_surface(r: GpuRenderer&, slot: i32, tex: gfx::Texture) {
    if slot < 0 || slot >= 8 { return; }
    r.ext_surfaces[slot] = tex;
}

fn gpu_ext_surface_rect(r: const GpuRenderer&, slot: i32) -> kui_ui::Bounds {
    if slot < 0 || slot >= 8 { return kui_ui::Bounds { .. }; }
    return r.ext_rects[slot];
}

var g_last_ui_cursor: i64 = -1;
var g_mono_adv_ratio: f32 = 0.600; // Fira Code advance / unitsPerEm before the first bake
var g_cjk_adv_ratio:  f32 = 1.000; // Measured exact CJK '中' advance / font_sz

fn mono_cell_width(font_sz: f32) -> f32 {
    return font_sz * g_mono_adv_ratio;
}

fn is_wide_codepoint(cp: u32) -> bool {
    return (cp >= 0x1100 && cp <= 0x115F) ||
           (cp >= 0x2E80 && cp <= 0xA4CF) ||
           (cp >= 0xAC00 && cp <= 0xD7A3) ||
           (cp >= 0xF900 && cp <= 0xFAFF) ||
           (cp >= 0xFE10 && cp <= 0xFE6F) ||
           (cp >= 0xFF00 && cp <= 0xFF60) ||
           (cp >= 0xFFE0 && cp <= 0xFFE6) ||
           (cp >= 0x1F300 && cp <= 0x1FAFF);
}

fn measure_mono_width(font_sz: f32, text: const u8[:]) -> f32 {
    let cw = font_sz * g_mono_adv_ratio;
    let cjk_w = font_sz * g_cjk_adv_ratio;
    var w: f32 = 0.0;
    var i: i64 = 0;
    while i < text.len {
        let b = text[i];
        if b < 0x80 {
            w += if b == '\t' { cw * 4.0 } else { cw };
            i += 1;
        } else {
            let cp, nxt = kui_ui::utf8_next(text, i);
            w += if is_wide_codepoint(cp) { cjk_w } else { cw };
            i = if nxt > i { nxt } else { i + 1 };
        }
    }
    return w;
}

fn byte_col_from_pixel_x(font_sz: f32, text: const u8[:], rel_x: f32) -> i64 {
    if rel_x <= 0.0 || text.len == 0 { return 0; }
    let cw = font_sz * g_mono_adv_ratio;
    let cjk_w = font_sz * g_cjk_adv_ratio;
    var acc: f32 = 0.0;
    var i: i64 = 0;
    while i < text.len {
        let b = text[i];
        var adv = cw;
        var nxt = i + 1;
        if b < 0x80 {
            adv = if b == '\t' { cw * 4.0 } else { cw };
        } else {
            let cp, n2 = kui_ui::utf8_next(text, i);
            adv = if is_wide_codepoint(cp) { cjk_w } else { cw };
            nxt = if n2 > i { n2 } else { i + 1 };
        }
        if rel_x < acc + adv * 0.5 { return i; }
        acc += adv;
        i = nxt;
    }
    return text.len;
}

fn bake_renderer_atlas(r: GpuRenderer&, scale: f32) -> bool {
    if r.atlas_tex.id != 0 { gfx::release(r.atlas_tex); r.atlas_tex = gfx::Texture { id: 0 }; }
    if r.atlas.id != 0 { ui::destroy(r.atlas); r.atlas = ui::FontAtlas { id: 0 }; }
    r.atlas = ui::create_font_atlas();
    r.atlas_scale = max(1.0, scale);
    r.fonts.resize(0);

    // Bake crisp Retina Inter & FiraCode sizes across all UI typography scales
    let sizes: f32[6] = [14.0, 16.0, 18.0, 22.0, 28.0, 32.0 * LATIN_EM_HEIGHT];
    let system_face = os::file_exists("/System/Library/Fonts/SFNS.ttf");
    for sz in sizes {
        var f_reg = ui::Font { id: 0 };
        if system_face { f_reg = ui::add_font_from_file(r.atlas, "/System/Library/Fonts/SFNS.ttf", sz); }
        let from_system = f_reg.id != 0;
        if !from_system { f_reg = ui::add_font_from_memory(r.atlas, icon_labels::FONT_LATIN_REGULAR, sz); }
        r.fonts.push(GpuFontSlot { font: f_reg, size_px: sz, weight: kui_ui::FontWeight.Regular,
            family: kui_ui::FontFamily.Sans, em_height: if from_system { SYSTEM_EM_HEIGHT } else { LATIN_EM_HEIGHT } });
        let f_med  = ui::add_font_from_memory(r.atlas, FONT_LATIN_MEDIUM, sz);
        r.fonts.push(GpuFontSlot { font: f_med,  size_px: sz, weight: kui_ui::FontWeight.Medium,   family: kui_ui::FontFamily.Sans });
        let f_semi = ui::add_font_from_memory(r.atlas, FONT_LATIN_SEMIBOLD, sz);
        r.fonts.push(GpuFontSlot { font: f_semi, size_px: sz, weight: kui_ui::FontWeight.SemiBold, family: kui_ui::FontFamily.Sans });
        let f_bold = ui::add_font_from_memory(r.atlas, icon_labels::FONT_LATIN_BOLD, sz);
        r.fonts.push(GpuFontSlot { font: f_bold, size_px: sz, weight: kui_ui::FontWeight.Bold,     family: kui_ui::FontFamily.Sans });
    }
    // Even-length [lo, hi] pairs (ui_font.c appends the NUL terminator automatically!)
    let mono_ranges: u32[10] = [0x0020, 0x007E, 0x00A0, 0x00FF, 0x2010, 0x2027, 0x2190, 0x21FF, 0x2500, 0x25FF];
    let mono_sizes: f32[4] = [14.0, 16.0, 18.0, 22.0];
    for msz in mono_sizes {
        let f_mono = ui::add_font_from_memory(r.atlas, FONT_MONO_REGULAR, msz, ui::FontConfig {}, mono_ranges[..]);
        r.fonts.push(GpuFontSlot { font: f_mono, size_px: msz, weight: kui_ui::FontWeight.Regular, family: kui_ui::FontFamily.Mono, em_height: MONO_EM_HEIGHT });
    }

    let cjk_cfg = ui::FontConfig { ranges: ui::RANGE_CHINESE, .. };
    r.cjk_size = 13.0 * CJK_EM_HEIGHT;
    r.cjk_font = ui::add_font_from_memory(r.atlas, FONT_CJK_SANS, r.cjk_size, cjk_cfg);

    // Load macOS Dingbats/Symbols font for shell prompt glyphs (➜ U+279C, ❯ U+276F, ✔, ✘, ⚡)
    // fallback_glyph MUST lie inside sym_ranges per ui_font.c:274!
    let sym_ranges: u32[4] = [0x2600, 0x27BF, 0x2190, 0x21FF];
    let sym_cfg = ui::FontConfig { fallback_glyph: 0x279C, .. };
    r.sym_size = 18.0;
    r.sym_font = ui::Font { id: 0 };
    if os::file_exists("/System/Library/Fonts/ZapfDingbats.ttf") {
        r.sym_font = ui::add_font_from_file(r.atlas, "/System/Library/Fonts/ZapfDingbats.ttf", r.sym_size, sym_cfg, sym_ranges[..]);
    } else if os::file_exists("/System/Library/Fonts/Apple Symbols.ttf") {
        r.sym_font = ui::add_font_from_file(r.atlas, "/System/Library/Fonts/Apple Symbols.ttf", r.sym_size, sym_cfg, sym_ranges[..]);
    }

    if !ui::bake(r.atlas, r.atlas_scale) { return false; }

    for i in 0..r.fonts.len {
        for ch in 32..127 {
            let gch, cok = ui::find_glyph(r.fonts[i].font, ch as u32);
            r.fonts[i].ascii_ok[ch] = cok;
            if cok { r.fonts[i].ascii_g[ch] = gch; }
        }
        if r.fonts[i].ascii_ok['H'] {
            let gh = r.fonts[i].ascii_g['H'];
            r.fonts[i].cap_mid_y = (gh.y0 + gh.y1) * 0.5;
        }
        if r.fonts[i].family == kui_ui::FontFamily.Mono && abs(r.fonts[i].size_px - 16.0) < 0.5 && r.fonts[i].ascii_ok['M'] {
            let gm = r.fonts[i].ascii_g['M'];
            if gm.xadvance > 1.0 {
                g_mono_adv_ratio = (gm.xadvance / r.fonts[i].size_px) * r.fonts[i].em_height;
            }
        }
    }
    let g_cjk, cjk_ok = ui::find_glyph(r.cjk_font, 0x4E2D);
    if cjk_ok {
        r.cjk_mid_y = (g_cjk.y0 + g_cjk.y1) * 0.5;
        if g_cjk.xadvance > 1.0 {
            g_cjk_adv_ratio = (g_cjk.xadvance / r.cjk_size) * CJK_EM_HEIGHT;
        }
    }
    r.sym_mid_y = 0.0;
    if r.sym_font.id != 0 {
        let g_sym, sym_ok = ui::find_glyph(r.sym_font, 0x279C);
        if sym_ok { r.sym_mid_y = (g_sym.y0 + g_sym.y1) * 0.5; }
    }

    let asz = ui::atlas_size(r.atlas);
    let apx = ui::atlas_pixels(r.atlas);
    r.atlas_tex = gfx::texture2d(asz.x, asz.y, gfx::RGBA8, gfx::SAMPLED);
    gfx::update_texture(r.atlas_tex, apx);
    r.glyph_cache_serial = 0;
    for ci in 0..4096 { r.cjk_cache_cp[ci] = 0; r.cjk_cache_ok[ci] = false; }
    return true;
}

fn gpu_rebuild_atlas(r: GpuRenderer&, scale: f32) -> bool {
    if !r.initialized { return false; }
    return bake_renderer_atlas(r, scale);
}

fn gpu_init(r: GpuRenderer&, scale: f32 = 2.0) -> bool {
    // Instanced SDF Rounded Quad Pipeline: slot 0 = unit quad UV (loc 0), slot 1 = QuadUniform per instance (loc 1..7)
    let quad_vs = embed_shader("vert", """
        layout(location = 0) in vec2 a_uv;
        layout(location = 1) in vec4 i_rect;
        layout(location = 2) in vec4 i_radii;
        layout(location = 3) in vec4 i_fill;
        layout(location = 4) in vec4 i_fill_end;
        layout(location = 5) in vec4 i_border_color;
        layout(location = 6) in vec4 i_border_w;
        layout(location = 7) in vec4 i_extra;
        layout(set = 1, binding = 0) uniform Viewport { vec4 u_vp; };
        layout(location = 0) out vec2 v_local;
        layout(location = 1) flat out vec4 v_rect;
        layout(location = 2) flat out vec4 v_radii;
        layout(location = 3) flat out vec4 v_fill;
        layout(location = 4) flat out vec4 v_fill_end;
        layout(location = 5) flat out vec4 v_border_color;
        layout(location = 6) flat out vec4 v_border_w;
        layout(location = 7) flat out vec4 v_extra;
        layout(location = 8) flat out float v_scale;
        void main() {
            // Round the endpoints together so adjacent rounded panels share an edge.
            vec2 lo = i_rect.xy;
            vec2 hi = lo + i_rect.zw;
            float density = max(0.001, u_vp.z);
            if (any(greaterThan(i_radii, vec4(0.0))) && min(i_rect.z, i_rect.w) * density >= 1.0) {
                lo = floor(lo * density + 0.5) / density;
                hi = floor(hi * density + 0.5) / density;
            }
            vec2 pad_pos = mix(lo, hi, a_uv);
            v_local = a_uv * (hi - lo);
            v_rect = vec4(lo, hi - lo);
            v_radii = i_radii;
            v_fill = i_fill;
            v_fill_end = i_fill_end;
            v_border_color = i_border_color;
            v_border_w = i_border_w;
            v_extra = i_extra;
            v_scale = max(0.001, u_vp.z);
            vec2 ndc = vec2((pad_pos.x / u_vp.x) * 2.0 - 1.0, 1.0 - (pad_pos.y / u_vp.y) * 2.0);
            gl_Position = vec4(ndc, 0.0, 1.0);
        }
    """);

    let quad_fs = embed_shader("frag", """
        layout(location = 0) in vec2 v_local;
        layout(location = 1) flat in vec4 v_rect;
        layout(location = 2) flat in vec4 v_radii;
        layout(location = 3) flat in vec4 v_fill;
        layout(location = 4) flat in vec4 v_fill_end;
        layout(location = 5) flat in vec4 v_border_color;
        layout(location = 6) flat in vec4 v_border_w;
        layout(location = 7) flat in vec4 v_extra;
        layout(location = 8) flat in float v_scale;
        layout(set = 3, binding = 0) uniform QuadClipParams {
            vec4 clip_rect;
            vec4 clip_radii;
        };
        layout(location = 0) out vec4 o_color;
        float rounded_box_sdf(vec2 p, vec2 b, vec4 r) {
            vec2 rr = (p.x > 0.0) ? vec2(r.y, r.z) : vec2(r.x, r.w);
            float rad = (p.y > 0.0) ? rr.y : rr.x;
            vec2 q = abs(p) - b + vec2(rad);
            return min(max(q.x, q.y), 0.0) + length(max(q, vec2(0.0))) - rad;
        }
        // Signed distance in device pixels from the implicit circle, with
        // linear falloff beyond the tangent at 45 degrees.
        float corner_alpha(vec2 edge, float radius) {
            vec2 q = edge + radius;
            float excess = max(0.0, dot(q, vec2(0.70710678)) - radius);
            q -= excess * 0.70710678;
            float d = radius - max(q.x, q.y);
            if (min(q.x, q.y) > 0.0) {
                float rho = length(q);
                d = min(d, 0.5 * (radius * radius / rho - rho));
            }
            return clamp(0.5 + d - excess, 0.0, 1.0);
        }
        float inner_sample(vec2 point, vec2 extent, vec2 stroke, vec2 radii) {
            vec2 inset = extent - abs(point) - stroke;
            if (min(inset.x, inset.y) < 0.0) { return 0.0; }
            if (any(greaterThanEqual(inset, radii))) { return 1.0; }
            // A path border uses a tessellated quarter ellipse. A sample
            // inside the ideal arc can still lie outside its last chord.
            vec2 uv = inset / radii;
            vec2 q = 1.0 - uv;
            if (dot(q, q) > 1.0) { return 0.0; }
            if (uv.x + uv.y >= 1.0) { return 1.0; }
            // Wang bound for a rational quadratic, weight sqrt(1/2),
            // at quarter-pixel precision. Cap the subdivision work.
            float span = length(radii);
            float n2 = 1.41421356 * span + 0.29289322 * max(2.0 * span - 1.0, 0.0);
            float n = exp2(clamp(ceil(0.5 * log2(n2)), 0.0, 6.0));
            // Locate the chord by its monotone x coordinate, then test
            // the sample against the inward normal in unit space.
            vec2 lo = vec2(0.0, 1.0);
            vec2 hi = vec2(1.0, 0.0);
            float t = 0.0;
            for (float stride = 0.5; stride * n >= 1.0; stride *= 0.5) {
                float u = t + stride;
                float v = 1.0 - u;
                vec2 mid = vec2(u * u, v * v) / (1.0 - 0.58578644 * u * v);
                if (mid.x < uv.x) { lo = mid; t = u; }
                else { hi = mid; }
            }
            return step(0.0, dot(uv - lo, vec2(lo.y - hi.y, hi.x - lo.x)));
        }
        void main() {
            vec2 half_sz = v_rect.zw * 0.5;
            vec2 p = v_local - half_sz;
            vec2 extent = half_sz * v_scale;
            vec2 center = p * v_scale;
            vec2 edge = abs(center) - extent;
            vec2 pair = p.x > 0.0 ? v_radii.yz : v_radii.xw;
            float radius = (p.y > 0.0 ? pair.y : pair.x) * v_scale;
            float outer_alpha = corner_alpha(edge, radius);
            // Rectangular scissoring alone misses the inside of a rounded
            // parent. Intersect the child with its nearest curved clip.
            // Identical outlines already carry their own edge coverage.
            if (any(greaterThan(clip_radii, vec4(0.0))) &&
                (any(notEqual(clip_rect, v_rect)) || any(notEqual(clip_radii, v_radii)))) {
                vec2 clip_half = clip_rect.zw * 0.5;
                vec2 local = v_rect.xy + v_local - clip_rect.xy - clip_half;
                float distance = rounded_box_sdf(local, clip_half, clip_radii);
                outer_alpha *= clamp(0.5 - distance * v_scale, 0.0, 1.0);
            }
            if (outer_alpha <= 0.001) { discard; }
            vec4 fill_c = v_fill;
            if (v_extra.y > 0.5) {
                float ang = v_extra.z;
                vec2 dir = vec2(cos(ang), sin(ang));
                vec2 uv = clamp(v_local / max(v_rect.zw, vec2(1.0)), 0.0, 1.0) - vec2(0.5);
                float t = clamp(dot(uv, dir) + 0.5, 0.0, 1.0);
                if (v_extra.w > 0.5) { t = smoothstep(0.0, 1.0, t); }
                fill_c = mix(v_fill, v_fill_end, t);
            }
            vec4 col = fill_c;
            float max_bw = max(max(v_border_w.x, v_border_w.y), max(v_border_w.z, v_border_w.w));
            if (max_bw > 0.001 && v_border_color.a > 0.001) {
                vec2 inner_min = vec2(v_border_w.w, v_border_w.x);
                vec2 inner_max = v_rect.zw - vec2(v_border_w.y, v_border_w.z);
                vec2 inner_sz = max(inner_max - inner_min, vec2(0.0));
                vec2 inner_center = (inner_min + inner_max) * 0.5;
                vec4 inner_r = max(v_radii - vec4(max_bw), vec4(0.0));
                float idist = rounded_box_sdf(v_local - inner_center, inner_sz * 0.5, inner_r);
                float border_mix = clamp(0.5 + idist * v_scale, 0.0, 1.0);
                // Thin translucent and one-sided borders use a rotated four-sample grid.
                if (radius > 0.0 && min(edge.x, edge.y) > -radius &&
                    (v_border_color.a < 1.0 || any(notEqual(v_border_w, vec4(max_bw))))) {
                    vec2 width = vec2(p.x < 0.0 ? v_border_w.w : v_border_w.y,
                                      p.y < 0.0 ? v_border_w.x : v_border_w.z) * v_scale;
                    vec2 rad = max(vec2(radius) - width, vec2(0.0));
                    vec2 a = vec2(0.125, 0.375);
                    vec2 b = vec2(0.375, -0.125);
                    float inside = inner_sample(center + a, extent, width, rad)
                                 + inner_sample(center - a, extent, width, rad)
                                 + inner_sample(center + b, extent, width, rad)
                                 + inner_sample(center - b, extent, width, rad);
                    border_mix = 1.0 - 0.25 * inside;
                }
                float ba = v_border_color.a * border_mix;
                float fa = fill_c.a * (1.0 - ba);
                float oa = ba + fa;
                col = (oa > 0.0001) ? vec4((v_border_color.rgb * ba + fill_c.rgb * fa) / oa, oa) : vec4(0.0);
            }
            col.a *= outer_alpha * v_extra.x;
            if (fill_c.a > 0.0 && fill_c.a < 1.0) {
                float alpha_byte = floor(col.a * 255.0 + 0.5);
                col.rgb = floor(col.rgb * alpha_byte + 0.5) / max(alpha_byte, 1.0);
                col.a = alpha_byte / 255.0;
            }
            o_color = col;
        }
    """);

    let shadow_vs = embed_shader("vert", """
        layout(location = 0) in vec2 a_uv;
        layout(set = 1, binding = 0) uniform Viewport { vec4 u_vp; };
        layout(set = 1, binding = 1) uniform ShadowParams {
            vec4 u_rect; vec4 u_radii; vec4 u_color; vec4 u_params;
        };
        layout(location = 0) out vec2 v_world;
        void main() {
            float margin = u_params.z * 3.0 + abs(u_params.w) + 2.0;
            vec2 origin = u_rect.xy + u_params.xy - vec2(margin);
            vec2 extent = u_rect.zw + vec2(margin * 2.0);
            vec2 pos = origin + a_uv * extent;
            v_world = pos;
            vec2 ndc = vec2((pos.x / u_vp.x) * 2.0 - 1.0, 1.0 - (pos.y / u_vp.y) * 2.0);
            gl_Position = vec4(ndc, 0.0, 1.0);
        }
    """);

    let shadow_fs = embed_shader("frag", """
        layout(location = 0) in vec2 v_world;
        layout(set = 3, binding = 0) uniform ShadowParams {
            vec4 u_rect; vec4 u_radii; vec4 u_color; vec4 u_params;
        };
        layout(location = 0) out vec4 o_color;
        float rounded_box_sdf(vec2 p, vec2 b, vec4 r) {
            vec2 rr = (p.x > 0.0) ? vec2(r.y, r.z) : vec2(r.x, r.w);
            float rad = (p.y > 0.0) ? rr.y : rr.x;
            vec2 q = abs(p) - b + vec2(rad);
            return min(max(q.x, q.y), 0.0) + length(max(q, vec2(0.0))) - rad;
        }
        void main() {
            vec2 center = u_rect.xy + u_params.xy + u_rect.zw * 0.5;
            vec2 half_sz = max(u_rect.zw * 0.5 + vec2(u_params.w), vec2(0.5));
            float dist = rounded_box_sdf(v_world - center, half_sz, u_radii);
            float sigma = max(u_params.z * 0.5, 0.5);
            float a = 1.0 - smoothstep(-sigma, sigma * 2.2, dist);
            a = a * a;
            if (a <= 0.001) { discard; }
            o_color = vec4(u_color.rgb, u_color.a * a);
        }
    """);

    let path_vs = embed_shader("vert", """
        layout(location = 0) in vec2 a_pos;
        layout(location = 1) in vec4 a_color;
        layout(set = 1, binding = 0) uniform Viewport { vec4 u_vp; };
        layout(location = 0) out vec4 v_color;
        void main() {
            v_color = a_color;
            vec2 ndc = vec2((a_pos.x / u_vp.x) * 2.0 - 1.0, 1.0 - (a_pos.y / u_vp.y) * 2.0);
            gl_Position = vec4(ndc, 0.0, 1.0);
        }
    """);

    let path_fs = embed_shader("frag", """
        layout(location = 0) in vec4 v_color;
        layout(location = 0) out vec4 o_color;
        void main() { o_color = v_color; }
    """);

    let glyph_vs = embed_shader("vert", """
        layout(location = 0) in vec2 a_pos;
        layout(location = 1) in vec2 a_uv;
        layout(location = 2) in vec4 a_color;
        layout(set = 1, binding = 0) uniform Viewport { vec4 u_vp; };
        layout(location = 0) out vec2 v_uv;
        layout(location = 1) out vec4 v_color;
        void main() {
            v_uv = a_uv;
            v_color = a_color;
            vec2 ndc = vec2((a_pos.x / u_vp.x) * 2.0 - 1.0, 1.0 - (a_pos.y / u_vp.y) * 2.0);
            gl_Position = vec4(ndc, 0.0, 1.0);
        }
    """);

    let glyph_fs = embed_shader("frag", """
        layout(location = 0) in vec2 v_uv;
        layout(location = 1) in vec4 v_color;
        layout(set = 2, binding = 0) uniform sampler2D u_atlas;
        layout(location = 0) out vec4 o_color;
        void main() {
            vec4 tex = texture(u_atlas, v_uv);
            float alpha = tex.a * v_color.a;
            if (alpha <= 0.002) { discard; }
            o_color = vec4(v_color.r < 0.0 ? tex.rgb : v_color.rgb, alpha);
        }
    """);

    let glow_vs = embed_shader("vert", """
        layout(location = 0) in vec2 a_uv;
        layout(set = 1, binding = 0) uniform Viewport { vec4 u_vp; };
        layout(set = 1, binding = 1) uniform GlowParams {
            vec4 u_bounds; vec4 u_color; vec4 u_profile;
        };
        layout(location = 0) out vec2 v_norm;
        void main() {
            v_norm = a_uv * 2.0 - vec2(1.0);
            vec2 pos = u_bounds.xy + v_norm * u_bounds.zw;
            vec2 ndc = vec2((pos.x / u_vp.x) * 2.0 - 1.0, 1.0 - (pos.y / u_vp.y) * 2.0);
            gl_Position = vec4(ndc, 0.0, 1.0);
        }
    """);

    let glow_fs = embed_shader("frag", """
        layout(location = 0) in vec2 v_norm;
        layout(set = 3, binding = 0) uniform GlowParams {
            vec4 u_bounds; vec4 u_color; vec4 u_profile;
        };
        layout(location = 0) out vec4 o_color;
        void main() {
            float d2 = dot(v_norm, v_norm);
            if (d2 >= 1.0) { discard; }
            float d = sqrt(d2);
            float g = u_profile.x > 0.5 ? (1.0 - d2) * (1.0 - d2)
                                       : exp(-3.4 * d2) * (1.0 - smoothstep(0.72, 1.0, d));
            float a = u_color.a * g;
            if (a <= 0.001) { discard; }
            o_color = vec4(u_color.rgb, a);
        }
    """);

    let wipe_vs = embed_shader("vert", """
        layout(location = 0) in vec2 a_uv;
        layout(location = 0) out vec2 v_uv;
        void main() {
            v_uv = a_uv;
            vec2 ndc = vec2(a_uv.x * 2.0 - 1.0, 1.0 - a_uv.y * 2.0);
            gl_Position = vec4(ndc, 0.0, 1.0);
        }
    """);

    let wipe_fs = embed_shader("frag", """
        layout(location = 0) in vec2 v_uv;
        layout(set = 2, binding = 0) uniform sampler2D u_frozen;
        layout(set = 3, binding = 0) uniform WipeParams {
            vec4 u_wipe;
            vec4 u_hole;
        };
        layout(location = 0) out vec4 o_color;
        void main() {
            if (u_wipe.w > 0.5) {
                // Agents <-> IDE directional spatial glide + crisp crossfade below persistent 40px topbar
                float top_uv = u_hole.y;
                if (v_uv.y < top_uv) { discard; }
                float t = clamp(u_wipe.x, 0.0, 1.0);
                float alpha = (1.0 - t) * (1.0 - t);
                if (alpha <= 0.002) { discard; }
                vec2 center = vec2(0.5, 0.5 * (1.0 + top_uv));
                float scale = 1.0 + 0.012 * t;
                vec2 uv_s = (v_uv - center) * scale + center;
                uv_s.x += u_wipe.z * 0.024 * t;
                if (uv_s.x < 0.0 || uv_s.x > 1.0 || uv_s.y < top_uv || uv_s.y > 1.0) { discard; }
                vec4 frozen = texture(u_frozen, uv_s);
                o_color = vec4(frozen.rgb, alpha);
                return;
            }
            if (u_hole.z > u_hole.x && u_hole.w > u_hole.y) {
                if (v_uv.x >= u_hole.x && v_uv.x <= u_hole.z && v_uv.y >= u_hole.y && v_uv.y <= u_hole.w) {
                    discard;
                }
            }
            float edge = u_wipe.x;
            float feather = u_wipe.y;
            float mask = (u_wipe.z >= 0.0)
                ? smoothstep(edge - feather, edge + feather, v_uv.x)
                : (1.0 - smoothstep((1.0 - edge) - feather, (1.0 - edge) + feather, v_uv.x));
            if (mask <= 0.001) { discard; }
            vec4 frozen = texture(u_frozen, v_uv);
            o_color = vec4(frozen.rgb, mask);
        }
    """);

    let desc = gfx::PipelineDesc {
        primitive: gfx::TRIANGLES,
        cull: gfx::CULL_NONE,
        blend: gfx::BLEND_ALPHA,
        ..
    };
    let inst_quad_desc = gfx::PipelineDesc {
        primitive: gfx::TRIANGLES,
        cull: gfx::CULL_NONE,
        blend: gfx::BLEND_ALPHA,
        instance_location: 1,
        ..
    };
    r.quad_pipe   = gfx::pipeline(quad_vs, quad_fs, inst_quad_desc);
    r.shadow_pipe = gfx::pipeline(shadow_vs, shadow_fs, desc);
    r.glow_pipe   = gfx::pipeline(glow_vs, glow_fs, desc);
    r.path_pipe   = gfx::pipeline(path_vs, path_fs, desc);
    r.glyph_pipe  = gfx::pipeline(glyph_vs, glyph_fs, desc);
    r.wipe_pipe   = gfx::pipeline(wipe_vs, wipe_fs, desc);

    let unit_verts: UnitVert[6] = [
        UnitVert { pos: float2 { 0.0, 0.0 } },
        UnitVert { pos: float2 { 1.0, 0.0 } },
        UnitVert { pos: float2 { 1.0, 1.0 } },
        UnitVert { pos: float2 { 0.0, 0.0 } },
        UnitVert { pos: float2 { 1.0, 1.0 } },
        UnitVert { pos: float2 { 0.0, 1.0 } },
    ];
    r.unit_vb = gfx::vertex_buffer(bytes_of(unit_verts));
    r.linear_sampler = gfx::sampler(gfx::LINEAR, gfx::CLAMP);
    r.nearest_sampler = gfx::sampler(gfx::NEAREST, gfx::CLAMP);

    if !bake_renderer_atlas(r, scale) { return false; }
    r.coretext_ready = coretext_text::ensure_init();
    if r.coretext_ready {
        let side = coretext_text::atlas_side();
        r.coretext_tex = gfx::texture2d(side, side, gfx::RGBA8, gfx::SAMPLED);
        if gfx::update_texture(r.coretext_tex, coretext_text::atlas_pixels()) {
            coretext_text::atlas_mark_clean();
        }
    }

    // Pre-allocate frozen-viewport wipe render target + triple-buffered Metal vertex/instance ring
    // once at startup so live 120Hz frames & animations have zero mid-flight GPU buffer allocation hitches.
    let sinfo = gfx::texture_info(gfx::screen());
    if sinfo.width > 0 && sinfo.height > 0 {
        r.wipe_tex = gfx::render_target(sinfo.width, sinfo.height, sinfo.format);
        r.wipe_w = sinfo.width;
        r.wipe_h = sinfo.height;
    }
    var zero_seed: u8[64] = [0; 64];
    for ri in 0..3 {
        r.quad_inst_cap[ri] = 65536;
        r.quad_inst_vb[ri] = gfx::buffer(gfx::BUFFER_VERTEX, 65536, zero_seed[..]);
        r.glyph_vb_cap[ri] = 262144;
        r.glyph_vb[ri] = gfx::buffer(gfx::BUFFER_VERTEX, 262144, zero_seed[..]);
        r.path_vb_cap[ri] = 131072;
        r.path_vb[ri] = gfx::buffer(gfx::BUFFER_VERTEX, 131072, zero_seed[..]);
    }

    r.initialized = true;
    return true;
}

fn gpu_destroy(r: GpuRenderer&) {
    if !r.initialized { return; }
    for ri in 0..3 {
        if r.path_vb[ri].id != 0 { gfx::release(r.path_vb[ri]); r.path_vb[ri] = gfx::Buffer { id: 0 }; }
        if r.glyph_vb[ri].id != 0 { gfx::release(r.glyph_vb[ri]); r.glyph_vb[ri] = gfx::Buffer { id: 0 }; }
        if r.quad_inst_vb[ri].id != 0 { gfx::release(r.quad_inst_vb[ri]); r.quad_inst_vb[ri] = gfx::Buffer { id: 0 }; }
    }
    for img in r.images { if img.id != 0 { gfx::release(img); } }
    r.images.resize(0);
    r.image_sizes.resize(0);
    r.image_offsets.clear();
    r.image_tints.clear();
    r.image_pixels.clear();
    if r.atlas_tex.id != 0 { gfx::release(r.atlas_tex); r.atlas_tex = gfx::Texture { id: 0 }; }
    if r.coretext_tex.id != 0 { gfx::release(r.coretext_tex); r.coretext_tex = gfx::Texture { id: 0 }; }
    if r.atlas.id != 0 { ui::destroy(r.atlas); r.atlas = ui::FontAtlas { id: 0 }; }
    if r.unit_vb.id != 0 { gfx::release(r.unit_vb); }
    if r.linear_sampler.id != 0 { gfx::release(r.linear_sampler); }
    if r.nearest_sampler.id != 0 { gfx::release(r.nearest_sampler); }
    if r.quad_pipe.id != 0 { gfx::release(r.quad_pipe); }
    if r.shadow_pipe.id != 0 { gfx::release(r.shadow_pipe); }
    if r.glow_pipe.id != 0 { gfx::release(r.glow_pipe); }
    if r.path_pipe.id != 0 { gfx::release(r.path_pipe); }
    if r.glyph_pipe.id != 0 { gfx::release(r.glyph_pipe); }
    if r.wipe_pipe.id != 0 { gfx::release(r.wipe_pipe); }
    if r.wipe_tex.id != 0 { gfx::release(r.wipe_tex); r.wipe_tex = gfx::Texture { id: 0 }; }
    r.initialized = false;
}

fn pick_gpu_font_idx(r: const GpuRenderer&, size: f32, weight: kui_ui::FontWeight, family: kui_ui::FontFamily) -> i64, f32, f32 {
    var best_idx: i64 = 0;
    var best_score: f32 = 1000000.0;
    for i in 0..r.fonts.len {
        let f = r.fonts[i];
        var score = abs(f.size_px - size * f.em_height);
        if f.family != family { score += 500.0; }
        if f.weight != weight { score += 8.0; }
        if score < best_score {
            best_score = score;
            best_idx = i;
        }
    }
    let chosen = r.fonts[best_idx];
    let scale = size * chosen.em_height / max(1.0, chosen.size_px);
    return best_idx, scale, chosen.cap_mid_y * scale;
}

fn find_cjk_glyph_fast(r: GpuRenderer&, cp: u32) -> ui::FontGlyph, bool {
    if r.cjk_font.id == 0 || cp == 0 { return ui::FontGlyph { .. }, false; }
    let idx = ((cp * 2654435761) >> 20) & 4095;
    if r.cjk_cache_cp[idx] == cp {
        return r.cjk_cache_g[idx], r.cjk_cache_ok[idx];
    }
    let cg, cok = ui::find_glyph(r.cjk_font, cp);
    r.cjk_cache_cp[idx] = cp;
    r.cjk_cache_ok[idx] = cok;
    if cok { r.cjk_cache_g[idx] = cg; }
    return cg, cok;
}

fn find_glyph_fast(r: const GpuRenderer&, slot_idx: i64, cp: u32) -> ui::FontGlyph, bool {
    if cp >= 32 && cp < 127 {
        if r.fonts[slot_idx].ascii_ok[cp] {
            return r.fonts[slot_idx].ascii_g[cp], true;
        }
        return ui::FontGlyph { .. }, false;
    }
    if cp >= 0x2E80 {
        return ui::FontGlyph { .. }, false;
    }
    return ui::find_glyph(r.fonts[slot_idx].font, cp);
}

fn ensure_quad_inst_buffer(r: GpuRenderer&, insts: const QuadUniform[:], slot: i64) {
    if insts.len == 0 { return; }
    let raw = bytes_of(insts);
    if raw.len > r.quad_inst_cap[slot] {
        if r.quad_inst_vb[slot].id != 0 { gfx::release(r.quad_inst_vb[slot]); }
        let cap = max(raw.len, max(16384, r.quad_inst_cap[slot] * 2));
        r.quad_inst_vb[slot] = gfx::buffer(gfx::BUFFER_VERTEX, cap, raw);
        r.quad_inst_cap[slot] = cap;
    } else {
        gfx::update_buffer(r.quad_inst_vb[slot], 0, raw);
    }
}

fn ensure_path_buffer(r: GpuRenderer&, verts: const kui_ui::PathVertex[:], slot: i64) {
    if verts.len == 0 { return; }
    let raw = bytes_of(verts);
    if raw.len > r.path_vb_cap[slot] {
        if r.path_vb[slot].id != 0 { gfx::release(r.path_vb[slot]); }
        let cap = max(raw.len, max(4096, r.path_vb_cap[slot] * 2));
        r.path_vb[slot] = gfx::buffer(gfx::BUFFER_VERTEX, cap, raw);
        r.path_vb_cap[slot] = cap;
    } else {
        gfx::update_buffer(r.path_vb[slot], 0, raw);
    }
}

fn ensure_glyph_buffer(r: GpuRenderer&, verts: const GlyphVert[:], slot: i64) {
    if verts.len == 0 { return; }
    let raw = bytes_of(verts);
    if raw.len > r.glyph_vb_cap[slot] {
        if r.glyph_vb[slot].id != 0 { gfx::release(r.glyph_vb[slot]); }
        let cap = max(raw.len, max(8192, r.glyph_vb_cap[slot] * 2));
        r.glyph_vb[slot] = gfx::buffer(gfx::BUFFER_VERTEX, cap, raw);
        r.glyph_vb_cap[slot] = cap;
    } else {
        gfx::update_buffer(r.glyph_vb[slot], 0, raw);
    }
}

fn hsla_to_f4(c: kgpui::Hsla) -> float4 {
    let rg = kui_ui::to_rgba(c);
    float4 { rg.r, rg.g, rg.b, rg.a }
}

// Align only unscaled glyph bitmaps to the physical texel grid. Preserve
// fractional advances for both layout and hit testing.
fn glyph_origin(value: f32, density: f32, atlas: f32, scale: f32) -> f32 {
    if density < 1.0 || abs(scale * density - atlas) > 0.001 { return value; }
    return round(value * density) / density;
}

fn can_snap_icon(width: i32, height: i32, exact_scale: bool) -> bool
    ensures square: !result || width == height
    ensures bounded: !result || (width > 1 && width <= 256)
    ensures unscaled: !result || exact_scale
    ensures eligible: !exact_scale || width != height || width <= 1 || width > 256 || result
{
    return exact_scale && width == height && width > 1 && width <= 256;
}

// A square 2x coverage mask is sampled at the center of each 2x2 texel
// block. Preserve fractional positions for scaled artwork and surfaces.
fn icon_origin_px(value: f32, density: f32) -> f32 {
    if density < 1.0 { return value; }
    return coretext_text::rhtz(value * density) / density;
}

fn can_reuse_clear(drawn: i64, full_rect: bool, opaque: bool, plain: bool, same_rgb: bool) -> bool
    ensures untouched: !result || drawn == 0
    ensures background: !result || (full_rect && opaque && plain && same_rgb)
    ensures reuse: drawn != 0 || !full_rect || !opaque || !plain || !same_rgb || result
{
    return drawn == 0 && full_rect && opaque && plain && same_rgb;
}

// Half-open prefix range for a contiguous batch, after any clear reuse.
fn batch_length(first: i64, end: i64) -> i64
    ensures nonnegative: result >= 0
    ensures empty: (result == 0) == (first < 0 || end <= first)
    ensures exact: first < 0 || end <= first || result == end - first
{
    if first < 0 || end <= first { return 0; }
    return end - first;
}

// KUI paints the root after assigning the same solid background as the
// render-pass clear. Only elide that initial opaque, borderless fill.
fn matches_clear(q: const kui_ui::QuadCmd&, dl: const kui_ui::DrawList&, drawn: i64) -> bool {
    let fill = hsla_to_f4(q.fill);
    let clear = hsla_to_f4(dl.clear_color);
    let full_rect = q.rect.origin.x == 0.0 && q.rect.origin.y == 0.0 &&
                    q.rect.size.width == dl.viewport_w && q.rect.size.height == dl.viewport_h;
    let plain = !q.has_gradient && q.corners.top_left == 0.0 && q.corners.top_right == 0.0 &&
                q.corners.bottom_left == 0.0 && q.corners.bottom_right == 0.0 &&
                q.border_widths.left == 0.0 && q.border_widths.right == 0.0 &&
                q.border_widths.top == 0.0 && q.border_widths.bottom == 0.0;
    return can_reuse_clear(drawn, full_rect, fill.w == 1.0 && q.opacity == 1.0, plain,
                           fill.x == clear.x && fill.y == clear.y && fill.z == clear.z);
}

fn coretext_weight_code(weight: kui_ui::FontWeight) -> i64
    ensures range: result >= 0 && result <= 3
{
    if weight == kui_ui::FontWeight.Medium { return 1; }
    if weight == kui_ui::FontWeight.SemiBold { return 2; }
    if weight == kui_ui::FontWeight.Bold { return 3; }
    return 0;
}

fn paint_coretext_text(r: GpuRenderer&, cmd: const kui_ui::TextCmd&, raw: const u8[:], scale: f32) -> bool {
    if raw.len == 0 { return true; }
    let italic = coretext_text::preview_tab_italic(raw) && cmd.size >= 12.5 && cmd.size <= 13.5;
    let mono = cmd.family == kui_ui::FontFamily.Mono;
    if !coretext_text::layout_line_ex(raw, cmd.size, coretext_weight_code(cmd.weight), italic, mono) { return false; }
    let lh = if cmd.line_height > 0.0 { cmd.line_height } else { cmd.size * 1.4 };
    let baseline = coretext_text::chromium_baseline(lh, coretext_text::layout_ascent(), coretext_text::layout_descent(), scale);
    let c4 = hsla_to_f4(cmd.color);
    let dil = coretext_text::dilation_for_rgb(kgpui::color_byte(c4.x), kgpui::color_byte(c4.y), kgpui::color_byte(c4.z));
    let side = coretext_text::atlas_side() as f32;
    var start_x = cmd.x;
    if cmd.max_width > 0.0 && cmd.max_width < 900000.0 {
        match cmd.align {
            Center => { start_x = cmd.x; },
            Right => { start_x = cmd.x; },
            _ => {},
        }
    }
    var prev_x: f32 = 0.0;
    var gx = start_x;
    var i: i64 = 0;
    let n = coretext_text::shaped_count();
    while i < n {
        let g = coretext_text::shaped_glyph(i);
        gx = gx + (g.x - prev_x);
        let gy = cmd.y + baseline + g.y;
        prev_x = g.x;
        let sx = gx * scale;
        let sy = gy * scale;
        let ix, vx = coretext_text::quantize_axis(sx, 4);
        let iy, _ = coretext_text::quantize_axis(sy, 1);
        let sid = coretext_text::raster_sprite_scaled(g.face, g.gid, cmd.size, dil, vx, italic, scale);
        if coretext_text::g_atlas_full { return false; }
        if sid >= 0 {
            let sp = coretext_text::sprite_at(sid);
            if sp.bw > 0 && sp.bh > 0 {
                let x0 = (ix + sp.ox) / scale;
                let y0 = (iy + sp.oy) / scale;
                let x1 = x0 + sp.bw / scale;
                let y1 = y0 + sp.bh / scale;
                let u0 = sp.atlas_x / side;
                let v0 = sp.atlas_y / side;
                let u1 = (sp.atlas_x + sp.bw) / side;
                let v1 = (sp.atlas_y + sp.bh) / side;
                r.glyph_verts_scratch.push(GlyphVert { pos: float2 { x0, y0 }, uv: float2 { u0, v0 }, color: c4 });
                r.glyph_verts_scratch.push(GlyphVert { pos: float2 { x1, y0 }, uv: float2 { u1, v0 }, color: c4 });
                r.glyph_verts_scratch.push(GlyphVert { pos: float2 { x1, y1 }, uv: float2 { u1, v1 }, color: c4 });
                r.glyph_verts_scratch.push(GlyphVert { pos: float2 { x0, y0 }, uv: float2 { u0, v0 }, color: c4 });
                r.glyph_verts_scratch.push(GlyphVert { pos: float2 { x1, y1 }, uv: float2 { u1, v1 }, color: c4 });
                r.glyph_verts_scratch.push(GlyphVert { pos: float2 { x0, y1 }, uv: float2 { u0, v1 }, color: c4 });
            }
        }
        i += 1;
    }
    return true;
}

// If old pages leave too little space, rebuild from this frame's visible
// text once. A larger frame or a failed upload uses the KUI atlas instead.
fn prepare_coretext(r: GpuRenderer&, dl: const kui_ui::DrawList&, scale: f32) -> bool {
    if !r.coretext_ready || r.coretext_tex.id == 0 { return false; }
    for attempt in 2 {
        if attempt > 0 || coretext_text::g_atlas_scale != scale || coretext_text::g_atlas_full {
            coretext_text::reset_atlas(scale);
        }
        for ti in dl.texts.len {
            let cmd = dl.texts[ti];
            let first = r.glyph_verts_scratch.len as i32;
            if !paint_coretext_text(r, cmd, dl.text_slice(cmd), scale) {
                if coretext_text::g_atlas_full { break; }
                return false;
            }
            r.cached_text_ranges.push(int2 { first, (r.glyph_verts_scratch.len as i32) - first });
        }
        if !coretext_text::g_atlas_full {
            if coretext_text::atlas_dirty() {
                if !gfx::update_texture(r.coretext_tex, coretext_text::atlas_pixels()) { return false; }
                coretext_text::atlas_mark_clean();
            }
            return true;
        }
        r.glyph_verts_scratch.clear();
        r.cached_text_ranges.clear();
    }
    return false;
}

// The GPU requires positive integer extents even for an empty clip.
fn scissor_extent_px(pixels: i64) -> i64
    ensures minimum: result >= 1
    ensures empty: pixels > 0 || result == 1
    ensures preserve: pixels <= 0 || result == pixels
{
    return max(1, pixels);
}

fn apply_scissor(rect: kui_ui::Bounds, sx: f32, sy: f32) {
    gfx::scissor(
        max(0, floor(rect.origin.x * sx) as i64),
        max(0, floor(rect.origin.y * sy) as i64),
        scissor_extent_px(floor(rect.size.width * sx) as i64),
        scissor_extent_px(floor(rect.size.height * sy) as i64),
    );
}

fn gpu_render_to_target(
    r: GpuRenderer&,
    dl: const kui_ui::DrawList&,
    target: gfx::Texture,
    wipe_edge: f32 = -1.0,
    wipe_dir: f32 = 1.0,
    wipe_hole: float4 = float4 { 0.0, 0.0, 0.0, 0.0 },
    wipe_mode: f32 = 0.0,
) {
    if !r.initialized { return; }
    let slot = r.ring_idx;
    r.ring_idx = (r.ring_idx + 1) % 3;
    let sc = gfx::screen_size();
    let sx = sc.x / max(1.0, dl.viewport_w);
    let sy = sc.y / max(1.0, dl.viewport_h);

    let reuse_glyphs = false;
    r.glyph_verts_scratch.resize(0);
    r.cached_text_ranges.resize(0);

    let use_coretext = prepare_coretext(r, dl, max(1.0, sy));
    if !use_coretext {
        r.glyph_verts_scratch.clear();
        r.cached_text_ranges.clear();
    }
    for ti in 0..(if use_coretext { 0 } else { dl.texts.len }) {
        let cmd = dl.texts[ti];
        let start_v = r.glyph_verts_scratch.len as i32;
        let raw = dl.text_slice(cmd);
        let fidx, fscale, lat_mid_y = pick_gpu_font_idx(r, cmd.size, cmd.weight, cmd.family);
        // Align the large sans heading style without treating user text as UI.
        let title_raster_calibration = cmd.family == kui_ui::FontFamily.Sans &&
            cmd.weight == kui_ui::FontWeight.Medium && cmd.size == 32.0 && sx >= 1.5;
        let title_x_scale: f32 = if title_raster_calibration { 0.99 } else { 1.0 };
        let title_y_scale: f32 = if title_raster_calibration { 1.07 } else { 1.0 };
        let c4 = hsla_to_f4(cmd.color);
        let lh = if cmd.line_height > 0.0 { cmd.line_height } else { cmd.size * 1.4 };

        // Full-width sans glyphs occupy one em, as in KUI layout. Keep mono
        // advances in sync with measure_mono_width and byte_col_from_pixel_x.
        let cjk_ratio = if cmd.family == kui_ui::FontFamily.Sans && g_cjk_adv_ratio > 0.0 { g_cjk_adv_ratio } else { 1.0 };
        let cjk_scale = (cmd.size / max(1.0, r.cjk_size)) * CJK_EM_HEIGHT / cjk_ratio;
        let cjk_y_adj: f32 = if r.cjk_mid_y != 0.0 && lat_mid_y != 0.0 {
            lat_mid_y - (r.cjk_mid_y * cjk_scale)
        } else {
            0.0
        };
        let sym_scale = (cmd.size / max(1.0, r.sym_size)) * 1.05;
        let sym_y_adj: f32 = if r.sym_mid_y != 0.0 && lat_mid_y != 0.0 {
            lat_mid_y - (r.sym_mid_y * sym_scale)
        } else {
            0.0
        };

        let truncate = cmd.truncate && cmd.max_width > 0.0 && cmd.max_width < 900000.0;
        let need_align = cmd.max_width > 0.0 && cmd.max_width < 900000.0 && cmd.align != kui_ui::TextAlign.Left;
        var actual_w: f32 = 0.0;
        var has_nl = false;
        let dots_w = 0.92 * cmd.size;
        var cutoff: i64 = 0;
        var fitted: f32 = 0.0;
        if truncate || need_align {
            var mi: i64 = 0;
            var boundary: i64 = 0;
            while mi < raw.len {
                if truncate && mi == boundary {
                    if actual_w + dots_w <= cmd.max_width { cutoff = mi; fitted = actual_w; }
                    boundary = kgpui::next_grapheme(raw, mi);
                }
                let mcp, mnxt = kui_ui::utf8_next(raw, mi);
                mi = mnxt;
                if mcp == '\n' { has_nl = true; break; }
                var mg, mok = find_glyph_fast(r, fidx, mcp);
                var mscale = fscale;
                if !mok && r.sym_font.id != 0 && mcp >= 0x2190 && mcp <= 0x27BF {
                    let sg, sok = ui::find_glyph(r.sym_font, mcp);
                    if sok { mg = sg; mok = true; mscale = sym_scale; }
                }
                if !mok && r.cjk_font.id != 0 {
                    let cg, cok = find_cjk_glyph_fast(r, mcp);
                    if cok { mg = cg; mok = true; mscale = cjk_scale; }
                }
                if mok {
                    actual_w += mg.xadvance * mscale;
                } else {
                    actual_w += kui_ui::char_advance_ratio(mcp, cmd.family, cmd.weight) * cmd.size;
                }
            }
        }

        var shortened: u8[>..] = [];
        let clipped = truncate && !has_nl && actual_w > cmd.max_width + 0.5;
        if clipped && cmd.max_width >= dots_w {
            shortened.append(raw[0..cutoff]);
            shortened.append("...");
            actual_w = fitted + dots_w;
        }
        let content: const u8[:] = if clipped { shortened[..] } else { raw };
        var start_x = cmd.x;
        if cmd.max_width > 0.0 && cmd.max_width < 900000.0 {
            match cmd.align {
                Center => { start_x = cmd.x + max(0.0, (cmd.max_width - actual_w) * 0.5); },
                Right => { start_x = cmd.x + max(0.0, cmd.max_width - actual_w); },
                _ => {},
            }
        }

        // Align measured optical midpoint of Latin 'H' (and CJK '中') directly to line box center
        var pen_x = start_x;
        var pen_y = if lat_mid_y > 0.0 {
            cmd.y + (lh * 0.5) - lat_mid_y
        } else {
            cmd.y + max(0.0, (lh - cmd.size) * 0.5)
        };
        let can_wrap = !cmd.nowrap && !cmd.truncate && cmd.max_width > 0.0 && cmd.max_width < 900000.0;

        var i: i64 = 0;
        while i < content.len {
            if can_wrap && pen_x > start_x {
                let c0 = content[i];
                let is_word = (c0 >= 'A' && c0 <= 'Z') || (c0 >= 'a' && c0 <= 'z') || (c0 >= '0' && c0 <= '9') || c0 == '_' || c0 == '-';
                let prev_break = i == 0 || content[i - 1] == ' ' || content[i - 1] == '\t' || content[i - 1] == '\n';
                if is_word && prev_break {
                    var wi = i;
                    var word_w: f32 = 0.0;
                    while wi < content.len {
                        let wc = content[wi];
                        if wc == ' ' || wc == '\t' || wc == '\n' || wc >= 128 { break; }
                        let wg, wok = find_glyph_fast(r, fidx, wc);
                        word_w += if wok { wg.xadvance * fscale } else { kui_ui::char_advance_ratio(wc, cmd.family, cmd.weight) * cmd.size };
                        wi += 1;
                    }
                    if word_w < cmd.max_width && (pen_x - start_x) + word_w > cmd.max_width {
                        pen_x = start_x;
                        pen_y += lh;
                    }
                }
            }
            let cp, nxt = kui_ui::utf8_next(content, i);
            i = nxt;
            if cp == '\n' { pen_x = start_x; pen_y += lh; continue; }
            if cp == ' ' && can_wrap && pen_x <= start_x + 0.01 { continue; }
            var g, ok = find_glyph_fast(r, fidx, cp);
            var gscale = fscale;
            var y_adj: f32 = 0.0;
            var used_sym = false;
            if !ok && r.sym_font.id != 0 && cp >= 0x2190 && cp <= 0x27BF {
                let sg, sok = ui::find_glyph(r.sym_font, cp);
                if sok {
                    g = sg;
                    ok = true;
                    gscale = sym_scale;
                    y_adj = sym_y_adj;
                    used_sym = true;
                }
            }
            if !ok && r.cjk_font.id != 0 {
                let cg, cok = find_cjk_glyph_fast(r, cp);
                if cok {
                    g = cg;
                    ok = true;
                    gscale = cjk_scale;
                    y_adj = cjk_y_adj;
                }
            }
            if !ok {
                var sub_str: const u8[:] = "";
                var sub_y_off: f32 = 0.0;
                if cp == 0x2014 { sub_str = "--"; }
                else if cp == 0x2013 || cp == 0x2212 || cp == 0x2500 { sub_str = "-"; }
                else if cp == 0x00B7 || cp == 0x2022 { sub_str = "."; sub_y_off = -cmd.size * 0.24; }
                else if cp == 0x2026 { sub_str = "..."; }
                else if cp == 0x2018 || cp == 0x2019 { sub_str = "'"; }
                else if cp == 0x201C || cp == 0x201D { sub_str = "\""; }
                else if cp == 0x2192 { sub_str = "->"; }
                else if cp == 0x2190 { sub_str = "<-"; }
                else if cp == 0x279C || cp == 0x276F || cp == 0x27A4 || cp == 0x25B8 || cp == 0x25B6 { sub_str = ">"; }
                else if cp == 0x2714 || cp == 0x2713 { sub_str = "v"; }
                else if cp == 0x2718 || cp == 0x2717 { sub_str = "x"; }
                else if cp == 0x2502 { sub_str = "|"; }
                else if cp == 0x2318 { sub_str = "Cmd"; }
                else if cp == 0x21E7 { sub_str = "Shf"; }
                else if cp == 0x00D7 { sub_str = "x"; }
                if sub_str.len > 0 {
                    let s_scale = if sub_str.len >= 3 { fscale * 0.78 } else { fscale };
                    for si in 0..sub_str.len {
                        let sg, sok = find_glyph_fast(r, fidx, sub_str[si]);
                        if sok {
                            if sg.w > 0.0 && sg.h > 0.0 {
                                let x0 = pen_x + sg.x0 * s_scale;
                                let y0 = pen_y + sg.y0 * s_scale + sub_y_off;
                                let x1 = pen_x + sg.x1 * s_scale;
                                let y1 = pen_y + sg.y1 * s_scale + sub_y_off;
                                r.glyph_verts_scratch.push(GlyphVert { pos: float2 { x0, y0 }, uv: float2 { sg.u0, sg.v0 }, color: c4 });
                                r.glyph_verts_scratch.push(GlyphVert { pos: float2 { x1, y0 }, uv: float2 { sg.u1, sg.v0 }, color: c4 });
                                r.glyph_verts_scratch.push(GlyphVert { pos: float2 { x1, y1 }, uv: float2 { sg.u1, sg.v1 }, color: c4 });
                                r.glyph_verts_scratch.push(GlyphVert { pos: float2 { x0, y0 }, uv: float2 { sg.u0, sg.v0 }, color: c4 });
                                r.glyph_verts_scratch.push(GlyphVert { pos: float2 { x1, y1 }, uv: float2 { sg.u1, sg.v1 }, color: c4 });
                                r.glyph_verts_scratch.push(GlyphVert { pos: float2 { x0, y1 }, uv: float2 { sg.u0, sg.v1 }, color: c4 });
                            }
                            pen_x += sg.xadvance * s_scale;
                        }
                    }
                    continue;
                }
            }
            let adv = if used_sym && cmd.family == kui_ui::FontFamily.Mono {
                mono_cell_width(cmd.size)
            } else if ok {
                g.xadvance * gscale
            } else {
                kui_ui::char_advance_ratio(cp, cmd.family, cmd.weight) * cmd.size
            };
            if !cmd.nowrap && cmd.max_width > 0.0 && cmd.max_width < 900000.0 && pen_x > start_x && (pen_x - start_x) + adv > cmd.max_width {
                if cmd.truncate { break; }
                pen_x = start_x;
                pen_y += lh;
            }
            if ok && g.w > 0.0 && g.h > 0.0 {
                let raw_x = pen_x + g.x0 * gscale * title_x_scale;
                // The shared UI line box lands one physical pixel above the Rust
                // reference at 2x scale. Keep the correction in the normal glyph
                // placement path so all text states use the same baseline rule.
                let raw_y = pen_y + lat_mid_y + (g.y0 * gscale + y_adj - lat_mid_y) * title_y_scale + (0.5 / max(1.0, sy));
                let x0 = glyph_origin(raw_x, sx, r.atlas_scale, gscale * title_x_scale);
                let y0 = glyph_origin(raw_y, sy, r.atlas_scale, gscale * title_y_scale);
                let x1 = x0 + (g.x1 - g.x0) * gscale * title_x_scale;
                let y1 = y0 + (g.y1 - g.y0) * gscale * title_y_scale;
                r.glyph_verts_scratch.push(GlyphVert { pos: float2 { x0, y0 }, uv: float2 { g.u0, g.v0 }, color: c4 });
                r.glyph_verts_scratch.push(GlyphVert { pos: float2 { x1, y0 }, uv: float2 { g.u1, g.v0 }, color: c4 });
                r.glyph_verts_scratch.push(GlyphVert { pos: float2 { x1, y1 }, uv: float2 { g.u1, g.v1 }, color: c4 });
                r.glyph_verts_scratch.push(GlyphVert { pos: float2 { x0, y0 }, uv: float2 { g.u0, g.v0 }, color: c4 });
                r.glyph_verts_scratch.push(GlyphVert { pos: float2 { x1, y1 }, uv: float2 { g.u1, g.v1 }, color: c4 });
                r.glyph_verts_scratch.push(GlyphVert { pos: float2 { x0, y1 }, uv: float2 { g.u0, g.v1 }, color: c4 });
            }
            pen_x += adv;
        }
        let cnt = (r.glyph_verts_scratch.len as i32) - start_v;
        r.cached_text_ranges.push(int2 { start_v, cnt });
    }

    if !reuse_glyphs {
        r.cached_raster_start = r.glyph_verts_scratch.len as i32;
    }
    // Sampling a fixed stride on 64px icons saw only the transparent left
    // edge. Compare every byte so recycled tree rows never show stale artwork.
    r.image_offsets.resize(dl.rasters.len, -1);
    r.image_tints.resize(dl.rasters.len, float4 { -1.0, 0.0, 0.0, 1.0 });
    r.image_pixels.resize(dl.pixels.len, 0);
    r.raster_ext_slots.resize(dl.rasters.len, -1);
    for i in 0..(if reuse_glyphs { 0 } else { dl.rasters.len }) {
        let b = dl.rasters[i];
        if i >= r.images.len {
            r.images.push(gfx::Texture { id: 0 });
            r.image_sizes.push(int2 { 0, 0 });
        }
        let size = (b.width as i64) * b.height * 4;
        let pix = dl.pixels[b.offset..b.offset + size];
        // Zero-copy ExternalSurface 4-byte sentinel: 1x1 raster [0x4B='K', 0x54='T', slot, 0xFE]
        if b.width == 1 && b.height == 1 && size == 4 && pix[0] == 0x4B && pix[1] == 0x54 && pix[3] == 0xFE && pix[2] < 8 {
            let eslot = pix[2] as i32;
            r.raster_ext_slots[i] = eslot;
            r.ext_rects[eslot] = b.rect;
        } else {
            r.raster_ext_slots[i] = -1;
            let need_alloc = r.image_sizes[i].x != b.width || r.image_sizes[i].y != b.height || r.images[i].id == 0;
            if need_alloc {
                if r.images[i].id != 0 { gfx::release(r.images[i]); }
                r.images[i] = gfx::texture2d(b.width, b.height, gfx::RGBA8, gfx::SAMPLED);
                r.image_sizes[i] = int2 { b.width, b.height };
            }
            if need_alloc || r.image_offsets[i] != b.offset || r.image_pixels[b.offset..b.offset + size] != pix {
                gfx::update_texture(r.images[i], pix);
                r.image_offsets[i] = b.offset;
                // A monochrome mask carries its color separately from coverage,
                // just like text. Cache that decision with the uploaded pixels.
                var single_color = size >= 4 && size <= 262144;
                for j in size {
                    r.image_pixels[b.offset + j] = pix[j];
                    if single_color && j % 4 != 3 && pix[j] != pix[j % 4] { single_color = false; }
                }
                if single_color && pix.len >= 4 {
                    let ink = kgpui::Color { r: pix[0], g: pix[1], b: pix[2] };
                    r.image_tints[i] = hsla_to_f4(kgpui::to_hsla(kgpui::rgba(ink)));
                } else {
                    r.image_tints[i] = float4 { -1.0, 0.0, 0.0, 1.0 };
                }
            }
        }
        var tint = if r.raster_ext_slots[i] >= 0 { float4 { -1.0, 0.0, 0.0, 1.0 } } else { r.image_tints[i] };
        tint.w = b.opacity;
        var origin = b.rect.origin;
        let exact_scale = b.rect.size.width * sx * 2.0 == b.width && b.rect.size.height * sy * 2.0 == b.height;
        if can_snap_icon(b.width, b.height, exact_scale) {
            origin.x = icon_origin_px(origin.x, sx);
            origin.y = icon_origin_px(origin.y, sy);
        }
        let xs: f32[6] = [0.0, 1.0, 1.0, 0.0, 1.0, 0.0];
        let ys: f32[6] = [0.0, 0.0, 1.0, 0.0, 1.0, 1.0];
        for j in 0..6 {
            r.glyph_verts_scratch.push(GlyphVert {
                pos: float2 { origin.x + b.rect.size.width * xs[j], origin.y + b.rect.size.height * ys[j] },
                uv: float2 { xs[j], ys[j] },
                color: tint,
            });
        }
    }
    if !reuse_glyphs {
        r.glyph_cache_serial = dl.serial;
        ensure_path_buffer(r, dl.vertices, slot);
        ensure_glyph_buffer(r, r.glyph_verts_scratch, slot);
    }

    // Pack all Quad draw ops into a single flat Metal instance buffer preserving exact paint order!
    r.quad_inst_scratch.resize(0);
    r.quad_op_inst.resize(0);
    for qi in dl.ops.len {
        r.quad_op_inst.push(r.quad_inst_scratch.len);
        if dl.ops[qi].kind == kui_ui::DrawOpKind.Quad {
            let q = dl.quads[dl.ops[qi].index];
            var instance = QuadUniform {
                rect: float4 { q.rect.origin.x, q.rect.origin.y, q.rect.size.width, q.rect.size.height },
                radii: float4 { q.corners.top_left, q.corners.top_right, q.corners.bottom_right, q.corners.bottom_left },
                fill: hsla_to_f4(q.fill),
                fill_end: hsla_to_f4(q.fill_end),
                border_color: hsla_to_f4(q.border_color),
                border_w: float4 { q.border_widths.top, q.border_widths.right, q.border_widths.bottom, q.border_widths.left },
                extra: float4 { q.opacity, if q.has_gradient { 1.0 } else { 0.0 }, q.gradient_angle, if q.smooth_gradient { 1.0 } else { 0.0 } },
            };
            // A rounded outline covers the already antialiased background.
            // Keep both in one batch and apply coverage separately to each.
            let radii = instance.radii;
            let widths = instance.border_w;
            // A uniform opaque stroke obscures the fill edge, so its
            // analytic ring can still be emitted in a single instance.
            let opaque_ring = instance.border_color.w == 1.0 && widths.x == widths.y &&
                widths.y == widths.z && widths.z == widths.w;
            if !opaque_ring && q.opacity == 1.0 && instance.fill.w > 0.0 && instance.border_color.w > 0.0 &&
                max(max(radii.x, radii.y), max(radii.z, radii.w)) > 0.0 &&
                max(max(widths.x, widths.y), max(widths.z, widths.w)) > 0.0 {
                var background = instance;
                background.border_color.w = 0.0;
                r.quad_inst_scratch.push(background);
                instance.fill.w = 0.0;
                instance.fill_end.w = 0.0;
            }
            r.quad_inst_scratch.push(instance);
        }
    }
    r.quad_op_inst.push(r.quad_inst_scratch.len);
    ensure_quad_inst_buffer(r, r.quad_inst_scratch, slot);

    let clear = hsla_to_f4(dl.clear_color);
    guard gfx::begin_pass(target, gfx::Texture { id: 0 }, float4 { clear.x, clear.y, clear.z, 1.0 }) else {
        return;
    }

    let vp = ViewportUniform { viewport: float4 { dl.viewport_w, dl.viewport_h, sx, 0.0 } };
    r.quad_clips.resize(0);
    r.quad_clips.push(QuadClip { rect: float4 { 0.0, 0.0, 0.0, 0.0 }, radii: float4 { 0.0, 0.0, 0.0, 0.0 } });
    r.clip_stack_scratch.resize(0);
    r.clip_stack_scratch.push(kui_ui::bounds(0.0, 0.0, dl.viewport_w, dl.viewport_h));

    // Track active pipeline/VB/texture state to minimize redundant Metal state binds at 120Hz
    var cur_pipe: i64 = -1; // 0=shadow, 1=glow, 2=quad_inst, 3=path, 4=glyph_atlas, 5=glyph_raster
    var draw_calls: i64 = 0;
    r.reused_clear = false;
    var oi: i64 = 0;
    while oi < dl.ops.len {
        let op = dl.ops[oi];
        match op.kind {
            ClipPush => {
                let cur = r.clip_stack_scratch[r.clip_stack_scratch.len - 1];
                let next = kui_ui::intersect(cur, op.clip);
                r.clip_stack_scratch.push(next);
                let corners = op.clip_radii;
                var curve = r.quad_clips[r.quad_clips.len - 1];
                if sx > 0.0 && sy > 0.0 && max(max(corners.top_left, corners.top_right), max(corners.bottom_left, corners.bottom_right)) > 0.0 {
                    let x = round(op.clip.origin.x * sx) / sx;
                    let y = round(op.clip.origin.y * sy) / sy;
                    let w = round((op.clip.origin.x + op.clip.size.width) * sx) / sx - x;
                    let h = round((op.clip.origin.y + op.clip.size.height) * sy) / sy - y;
                    curve = QuadClip {
                        rect: float4 { x, y, w, h },
                        radii: float4 { corners.top_left, corners.top_right, corners.bottom_right, corners.bottom_left },
                    };
                }
                r.quad_clips.push(curve);
                apply_scissor(next, sx, sy);
            },
            ClipPop => {
                if r.quad_clips.len > 1 { r.quad_clips.resize(r.quad_clips.len - 1); }
                if r.clip_stack_scratch.len > 1 { r.clip_stack_scratch.resize(r.clip_stack_scratch.len - 1); }
                let cur = r.clip_stack_scratch[r.clip_stack_scratch.len - 1];
                apply_scissor(cur, sx, sy);
            },
            Shadow => {
                let scmd = dl.shadows[op.index];
                let sh = ShadowUniform {
                    rect: float4 { scmd.rect.origin.x, scmd.rect.origin.y, scmd.rect.size.width, scmd.rect.size.height },
                    radii: float4 { scmd.corners.top_left, scmd.corners.top_right, scmd.corners.bottom_right, scmd.corners.bottom_left },
                    color: hsla_to_f4(kui_ui::shadow_color_hsla(scmd.shadow).opacity(scmd.opacity)),
                    params: float4 { scmd.shadow.offset.x, scmd.shadow.offset.y, scmd.shadow.blur_radius, scmd.shadow.spread_radius },
                };
                if cur_pipe != 0 {
                    gfx::bind(r.shadow_pipe);
                    gfx::bind_vertex_buffer(r.unit_vb);
                    gfx::uniforms(gfx::VERTEX, 0, vp);
                    cur_pipe = 0;
                }
                gfx::uniforms(gfx::VERTEX, 1, sh);
                gfx::uniforms(gfx::FRAGMENT, 0, sh);
                gfx::draw(6);
                draw_calls += 1;
            },
            RadialGlow => {
                let gcmd = dl.glows[op.index];
                let gu = GlowUniform {
                    bounds: float4 { gcmd.cx, gcmd.cy, gcmd.rx, gcmd.ry },
                    color: hsla_to_f4(gcmd.color.opacity(gcmd.opacity)),
                    profile: float4 { if gcmd.compact_falloff { 1.0 } else { 0.0 }, 0.0, 0.0, 0.0 },
                };
                if cur_pipe != 1 {
                    gfx::bind(r.glow_pipe);
                    gfx::bind_vertex_buffer(r.unit_vb);
                    gfx::uniforms(gfx::VERTEX, 0, vp);
                    cur_pipe = 1;
                }
                gfx::uniforms(gfx::VERTEX, 1, gu);
                gfx::uniforms(gfx::FRAGMENT, 0, gu);
                gfx::draw(6);
                draw_calls += 1;
            },
            Quad => {
                // Coalesce contiguous Quad draw ops under the same clip into ONE instanced Metal draw call!
                var first_inst: i64 = r.quad_op_inst[oi];
                if first_inst == 0 && draw_calls == 0 && matches_clear(dl.quads[op.index], dl, draw_calls) {
                    r.reused_clear = true;
                    first_inst = 1;
                }
                while oi + 1 < dl.ops.len && dl.ops[oi + 1].kind == kui_ui::DrawOpKind.Quad {
                    oi += 1;
                }
                let q_cnt = batch_length(first_inst, r.quad_op_inst[oi + 1]);
                if q_cnt > 0 && r.quad_inst_vb[slot].id != 0 {
                    if cur_pipe != 2 {
                        gfx::bind(r.quad_pipe);
                        gfx::bind_vertex_buffer(0, r.unit_vb, 0);
                        gfx::bind_vertex_buffer(1, r.quad_inst_vb[slot], 0);
                        gfx::uniforms(gfx::VERTEX, 0, vp);
                        cur_pipe = 2;
                    }
                    gfx::uniforms(gfx::FRAGMENT, 0, r.quad_clips[r.quad_clips.len - 1]);
                    gfx::draw(6, q_cnt, 0, first_inst);
                    draw_calls += 1;
                }
            },
            Raster => {
                let eslot: i32 = if op.index >= 0 && op.index < r.raster_ext_slots.len { r.raster_ext_slots[op.index] } else { -1 };
                let rtex = if eslot >= 0 && eslot < 8 { r.ext_surfaces[eslot] } else { r.images[op.index] };
                if rtex.id != 0 && r.glyph_vb[slot].id != 0 {
                    gfx::bind(r.glyph_pipe);
                    gfx::bind_vertex_buffer(r.glyph_vb[slot]);
                    gfx::bind_texture(gfx::FRAGMENT, 0, rtex, r.linear_sampler);
                    gfx::uniforms(gfx::VERTEX, 0, vp);
                    gfx::draw(6, 1, r.cached_raster_start + 6 * op.index, 0);
                    draw_calls += 1;
                    cur_pipe = 5;
                }
            },
            TriRange => {
                let tr = dl.tri_ranges[op.index];
                var b_start = tr.first_vertex;
                var b_cnt = tr.vertex_count;
                while oi + 1 < dl.ops.len && dl.ops[oi + 1].kind == kui_ui::DrawOpKind.TriRange {
                    let nxt = dl.tri_ranges[dl.ops[oi + 1].index];
                    if b_cnt == 0 { b_start = nxt.first_vertex; b_cnt = nxt.vertex_count; oi += 1; }
                    else if nxt.vertex_count == 0 || nxt.first_vertex == b_start + b_cnt { b_cnt += nxt.vertex_count; oi += 1; }
                    else { break; }
                }
                if b_cnt > 0 && r.path_vb[slot].id != 0 {
                    if cur_pipe != 3 {
                        gfx::bind(r.path_pipe);
                        gfx::bind_vertex_buffer(r.path_vb[slot]);
                        gfx::uniforms(gfx::VERTEX, 0, vp);
                        cur_pipe = 3;
                    }
                    gfx::draw(b_cnt, 1, b_start, 0);
                    draw_calls += 1;
                }
            },
            VecPath => {
                let vcmd = dl.vec_paths[op.index];
                if vcmd.tri_range_idx >= 0 && r.path_vb[slot].id != 0 {
                    let tr = dl.tri_ranges[vcmd.tri_range_idx];
                    if tr.vertex_count > 0 {
                        if cur_pipe != 3 {
                            gfx::bind(r.path_pipe);
                            gfx::bind_vertex_buffer(r.path_vb[slot]);
                            gfx::uniforms(gfx::VERTEX, 0, vp);
                            cur_pipe = 3;
                        }
                        gfx::draw(tr.vertex_count, 1, tr.first_vertex, 0);
                        draw_calls += 1;
                    }
                }
            },
            Text => {
                // Coalesce contiguous adjacent Text draw ops under the same clip into one Metal draw call
                let tr0 = r.cached_text_ranges[op.index];
                var b_start = tr0.x;
                var b_cnt = tr0.y;
                while oi + 1 < dl.ops.len && dl.ops[oi + 1].kind == kui_ui::DrawOpKind.Text {
                    let nxt = r.cached_text_ranges[dl.ops[oi + 1].index];
                    if b_cnt == 0 {
                        b_start = nxt.x;
                        b_cnt = nxt.y;
                        oi += 1;
                    } else if nxt.y == 0 || nxt.x == b_start + b_cnt {
                        b_cnt += nxt.y;
                        oi += 1;
                    } else {
                        break;
                    }
                }
                if b_cnt > 0 && r.glyph_vb[slot].id != 0 {
                    if cur_pipe != 4 {
                        gfx::bind(r.glyph_pipe);
                        gfx::bind_vertex_buffer(r.glyph_vb[slot]);
                        gfx::bind_texture(gfx::FRAGMENT, 0, if use_coretext { r.coretext_tex } else { r.atlas_tex }, if use_coretext && r.nearest_sampler.id != 0 { r.nearest_sampler } else { r.linear_sampler });
                        gfx::uniforms(gfx::VERTEX, 0, vp);
                        cur_pipe = 4;
                    }
                    gfx::draw(b_cnt, 1, b_start, 0);
                    draw_calls += 1;
                }
            },
        }
        oi += 1;
    }
    r.last_draw_calls = draw_calls;

    // GPU Frozen-Viewport Compositor:
    // wipe_mode < 0.5: Kense website bidirectional curtain reveal wipe (Light <-> Dark)
    // wipe_mode > 0.5: Agents <-> IDE directional spatial glide + crisp crossfade below live 40px topbar
    if wipe_edge >= 0.0 && wipe_edge < 0.999 && r.wipe_tex.id != 0 {
        gfx::scissor(0, 0, max(1, sc.x as i64), max(1, sc.y as i64));
        let sc_wf: f32 = sc.x;
        let feather = max(0.0008, 1.2 / max(1.0, sc_wf));
        let wu = WipeUniform {
            params: float4 { wipe_edge, feather, wipe_dir, wipe_mode },
            hole: wipe_hole,
        };
        gfx::bind(r.wipe_pipe);
        gfx::bind_vertex_buffer(r.unit_vb);
        gfx::bind_texture(gfx::FRAGMENT, 0, r.wipe_tex, r.linear_sampler);
        gfx::uniforms(gfx::FRAGMENT, 0, wu);
        gfx::draw(6);
    }

    gfx::end_pass();
}

// Capture the current pre-transition DrawList directly into a GPU render target (<0.12ms, zero CPU copy)
fn gpu_capture_wipe(r: GpuRenderer&, dl: const kui_ui::DrawList&) {
    if !r.initialized { return; }
    let sinfo = gfx::texture_info(gfx::screen());
    let tw: i64 = sinfo.width;
    let th: i64 = sinfo.height;
    if tw <= 0 || th <= 0 { return; }
    if r.wipe_tex.id == 0 || r.wipe_w != tw || r.wipe_h != th {
        if r.wipe_tex.id != 0 { gfx::release(r.wipe_tex); }
        r.wipe_tex = gfx::render_target(tw, th, sinfo.format);
        r.wipe_w = tw;
        r.wipe_h = th;
    }
    if r.wipe_tex.id != 0 {
        gpu_render_to_target(r, dl, r.wipe_tex, -1.0, 1.0, float4 { 0.0, 0.0, 0.0, 0.0 }, 0.0);
    }
}

fn gpu_render(
    r: GpuRenderer&,
    dl: const kui_ui::DrawList&,
    wipe_edge: f32 = -1.0,
    wipe_dir: f32 = 1.0,
    wipe_hole: float4 = float4 { 0.0, 0.0, 0.0, 0.0 },
    wipe_mode: f32 = 0.0,
) {
    gpu_render_to_target(r, dl, gfx::screen(), wipe_edge, wipe_dir, wipe_hole, wipe_mode);
}

fn normalize_key_name(raw: const u8[:]) -> const u8[:] {
    if raw == "Comma" { return ","; }
    if raw == "Period" { return "."; }
    if raw == "Grave" || raw == "Grave Accent" { return "`"; }
    if raw == "Minus" { return "-"; }
    if raw == "Equals" { return "="; }
    if raw == "Slash" { return "/"; }
    if raw == "Backslash" { return "\\"; }
    if raw == "Semicolon" { return ";"; }
    if raw == "Left Bracket" { return "["; }
    if raw == "Right Bracket" { return "]"; }
    if raw == "Apostrophe" { return "'"; }
    return raw;
}

fn feed_gfx_events(ui: kui_ui::Ui&, lock_cursor: bool = false, density: f32 = 0.0) {
    let scale = if density > 0.0 { density } else { max(1.0, gfx::pixel_density()) };
    let evs = gfx::events();
    for ev in evs {
        if ev.kind == gfx::EVENT_MOUSE_MOTION {
            ui.push_event_key(kui_ui::UiEvent {
                kind: kui_ui::UiEventKind.MouseMove,
                x: ev.x / scale,
                y: ev.y / scale,
                ..
            }, "");
        } else if ev.kind == gfx::EVENT_MOUSE_BUTTON {
            let k = if ev.down { kui_ui::UiEventKind.MouseDown } else { kui_ui::UiEventKind.MouseUp };
            ui.push_event_key(kui_ui::UiEvent {
                kind: k,
                x: ev.x / scale,
                y: ev.y / scale,
                button: ev.button,
                clicks: ev.clicks,
                ..
            }, "");
        } else if ev.kind == gfx::EVENT_MOUSE_WHEEL {
            ui.push_event_key(kui_ui::UiEvent {
                kind: kui_ui::UiEventKind.MouseWheel,
                dx: ev.x,
                dy: ev.y,
                ..
            }, "");
        } else if ev.kind == gfx::EVENT_KEY {
            let raw_name = gfx::key_name(ev.scancode);
            let name = normalize_key_name(raw_name);
            let k = if ev.down { kui_ui::UiEventKind.KeyDown } else { kui_ui::UiEventKind.KeyUp };
            ui.push_event_key(kui_ui::UiEvent {
                kind: k,
                shift: (ev.mods & gfx::MOD_SHIFT) != 0,
                ctrl: (ev.mods & gfx::MOD_CTRL) != 0,
                alt: (ev.mods & gfx::MOD_ALT) != 0,
                meta: (ev.mods & gfx::MOD_GUI) != 0,
                ..
            }, name);
        } else if ev.kind == gfx::EVENT_TEXT {
            ui.push_event_key(kui_ui::UiEvent {
                kind: kui_ui::UiEventKind.TextInput,
                codepoint: ev.codepoint,
                ..
            }, "");
        }
    }
    if lock_cursor {
        g_last_ui_cursor = -1;
    } else {
        let cur = desktop::system_cursor(ui.active_cursor);
        if cur != g_last_ui_cursor {
            gfx::set_cursor(cur);
            g_last_ui_cursor = cur;
        }
    }
}

fn render_headless_png<R>(ui: kui_ui::Ui&, w: i64, h: i64, scale: f32, out_png: const u8[:]) -> bool {
    let pw = ((w as f32) * scale) as i64;
    let ph = ((h as f32) * scale) as i64;
    guard gfx::open_headless(pw, ph) else { return false; }
    defer gfx::close();

    var renderer = GpuRenderer { .. };
    guard renderer.gpu_init(scale) else { return false; }
    defer renderer.gpu_destroy();

    var dl = kui_ui::DrawList { .. };
    for _ in 2 {
        if !gfx::frame() { break; }
        ui.begin_frame(w, h, scale);
        let root = R(ui);
        kui_ui::finish_frame(ui, dl, root.idx);
        ui.clear_events();
        renderer.gpu_render(dl);
    }
    gfx::flush();
    return gfx::save_png(gfx::screen(), out_png);
}
