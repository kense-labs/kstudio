// KStudio Infrastructure Layer: Pure-K Streaming HTTPS SSE LLM Client.
// Supports Anthropic Messages, OpenAI-compatible Chat Completions, and Gemini SSE endpoints
// using K stdlib `http::stream_start`/`http::stream_read` with instant cooperative cancellation.

namespace llm_http;

import std;
import src.infrastructure.worker_lifetime;
import http.client;
import json;
import sync;
import time;
import src.domain.json_codec;
import src.infrastructure.storage;

fn resolve_key(name: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if env(name, out) && out.len > 4 { return true; }
    var home: u8[>..] = [];
    if kense_storage::data_dir(home) {
        return kense_storage::load_cloud_secret(home[..], name, out) && out.len > 4;
    }
    return false;
}

fn has_cloud_api_key() -> bool {
    var v: u8[>..] = [];
    if resolve_key("ANTHROPIC_API_KEY", v) { return true; }
    if resolve_key("OPENAI_API_KEY", v) { return true; }
    if resolve_key("GEMINI_API_KEY", v) { return true; }
    return false;
}

fn active_provider_name() -> const u8[:] {
    var v: u8[>..] = [];
    if resolve_key("ANTHROPIC_API_KEY", v) { return "Anthropic Cloud"; }
    if resolve_key("OPENAI_API_KEY", v) { return "OpenAI Cloud"; }
    if resolve_key("GEMINI_API_KEY", v) { return "Gemini Cloud"; }
    return "No API Key";
}

// Parse one SSE `data: {...}` JSON line and extract incremental text delta for provider `prov`
// (0=Anthropic, 1=OpenAI-compatible, 2=Gemini).
fn parse_sse_delta(prov: i32, payload: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    let trimmed = trim(payload);
    if trimmed.len == 0 || trimmed == "[DONE]" { return false; }
    var nodes: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(trimmed, nodes, dec);
    if perr.len > 0 || !root { return false; }
    if prov == 0 {
        let delta = json::member(root, "delta");
        if delta {
            if json_codec::j_str(delta, "text", out) && out.len > 0 { return true; }
        }
        return false;
    }
    if prov == 1 {
        let choices = json::member(root, "choices");
        if choices {
            var tmp: u8[>..] = [];
            var got = false;
            json::each(choices) { ch =>
                if !got {
                    let d = json::member(ch, "delta");
                    if d && json_codec::j_str(d, "content", tmp) && tmp.len > 0 { got = true; }
                }
            };
            if got { out.append(tmp[..]); }
            return got;
        }
        return false;
    }
    // Gemini SSE: candidates[0].content.parts[0].text
    let cands = json::member(root, "candidates");
    if cands {
        var tmp: u8[>..] = [];
        var got = false;
        json::each(cands) { c =>
            if !got {
                let content = json::member(c, "content");
                if content {
                    let parts = json::member(content, "parts");
                    if parts {
                        json::each(parts) { pt =>
                            if !got && json_codec::j_str(pt, "text", tmp) && tmp.len > 0 { got = true; }
                        };
                    }
                }
            }
        };
        if got { out.append(tmp[..]); }
        return got;
    }
    return false;
}

// Stream a cloud LLM completion over HTTPS SSE.
// Returns true if completed cleanly, false on error or cancellation.
// Redact common API keys/tokens (sk-*, ghp_*, AIza*, Bearer ...) before surfacing logs/errors
fn redact_secrets(src: const u8[:], out: u8[>..]&) {
    out.clear();
    var i: i64 = 0;
    while i < src.len {
        let rem = src[i..src.len];
        var skip_tok = false;
        if starts_with(rem, "sk-") || starts_with(rem, "ghp_") || starts_with(rem, "gho_") ||
           starts_with(rem, "AIza") || starts_with(rem, "xoxb-") {
            skip_tok = true;
        } else if starts_with(rem, "Bearer ") && i + 7 < src.len {
            out.append("Bearer ");
            i += 7;
            skip_tok = true;
        }
        if skip_tok {
            out.append("[REDACTED]");
            while i < src.len && src[i] != ' ' && src[i] != '\n' && src[i] != '\r' &&
                  src[i] != '"' && src[i] != '\'' && src[i] != '&' && src[i] != ',' {
                i += 1;
            }
            continue;
        }
        out.push(src[i]);
        i += 1;
    }
}

fn stream_chat<OnDelta>(
    model_idx: i32,
    prompt: const u8[:],
    cancel_seq: sync::AtomicI64,
    my_seq: i64,
    err: u8[>..]&,
) -> bool {
    err.clear();
    var api_key: u8[>..] = [];
    var prov: i32 = -1;
    // Prefer provider matching selected `model_idx` (0/1=Anthropic, 2/3=OpenAI, 4=Gemini), then fallback
    if (model_idx == 2 || model_idx == 3) && resolve_key("OPENAI_API_KEY", api_key) {
        prov = 1;
    } else if model_idx == 4 && resolve_key("GEMINI_API_KEY", api_key) {
        prov = 2;
    } else if resolve_key("ANTHROPIC_API_KEY", api_key) {
        prov = 0;
    } else if resolve_key("OPENAI_API_KEY", api_key) {
        prov = 1;
    } else if resolve_key("GEMINI_API_KEY", api_key) {
        prov = 2;
    }
    if prov < 0 {
        err.append("Cloud mode requires ANTHROPIC_API_KEY, OPENAI_API_KEY, or GEMINI_API_KEY in environment.");
        return false;
    }

    var req = http::Request { .. };
    req.method.clear(); req.method.append("POST");
    req.allow_private = true;
    req.follow_redirects = true;
    req.use_env_proxy = true;
    req.connect_timeout_ms = 8000;
    req.timeout_ms = 120000;
    req.max_response_bytes = 8388608;
    req.headers.append("Content-Type: application/json\r\n");
    req.headers.append("Accept: text/event-stream\r\n");

    var body: u8[>..] = [];
    if prov == 0 {
        var base: u8[>..] = [];
        if env("KSTUDIO_LLM_BASE_URL", base) && base.len > 8 {
            req.url.clear(); req.url.append(base[..]); req.url.append("/v1/messages");
        } else {
            req.url.clear(); req.url.append("https://api.anthropic.com/v1/messages");
        }
        req.headers.append("x-api-key: "); req.headers.append(api_key[..]); req.headers.append("\r\n");
        req.headers.append("anthropic-version: 2023-06-01\r\n");
        let mname: const u8[:] = if model_idx == 1 { "claude-opus-4-6" } else { "claude-sonnet-4-6" };
        body.append("{\"model\":"); json::format_string(body, mname);
        body.append(",\"max_tokens\":4096,\"stream\":true,\"messages\":[{\"role\":\"user\",\"content\":");
        json::format_string(body, prompt);
        body.append("}]}");
    } else if prov == 1 {
        var base: u8[>..] = [];
        if env("KSTUDIO_LLM_BASE_URL", base) && base.len > 8 {
            req.url.clear(); req.url.append(base[..]); req.url.append("/v1/chat/completions");
        } else {
            req.url.clear(); req.url.append("https://api.openai.com/v1/chat/completions");
        }
        req.headers.append("Authorization: Bearer "); req.headers.append(api_key[..]); req.headers.append("\r\n");
        let mname: const u8[:] = if model_idx == 2 { "o3-mini" } else { "gpt-4.1" };
        body.append("{\"model\":"); json::format_string(body, mname);
        body.append(",\"stream\":true,\"messages\":[{\"role\":\"user\",\"content\":");
        json::format_string(body, prompt);
        body.append("}]}");
    } else {
        req.url.clear();
        req.url.append("https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:streamGenerateContent?alt=sse");
        req.headers.append("x-goog-api-key: "); req.headers.append(api_key[..]); req.headers.append("\r\n");
        body.append("{\"contents\":[{\"parts\":[{\"text\":");
        json::format_string(body, prompt);
        body.append("}]}]}");
    }
    req.body.append(body[..]);

    var stream = http::Stream { .. };
    var herr: u8[>..] = [];
    if !http::stream_start(req, worker_lifetime::g_token, 0, stream, herr) {
        var clean_err: u8[>..] = [];
        redact_secrets(herr[..], clean_err);
        err.append("Cloud LLM stream failed: ");
        err.append(clean_err[..]);
        return false;
    }
    defer http::stream_close(stream);

    if stream.status < 200 || stream.status >= 300 {
        var err_body: u8[>..] = [];
        err_body.resize(1024, 0);
        let en = http::stream_read(stream, err_body[..], 800);
        err.append("Cloud LLM HTTP ");
        format(err, stream.status);
        if en > 0 {
            var clean_b: u8[>..] = [];
            redact_secrets(err_body[0..en], clean_b);
            err.append(": ");
            let take = if clean_b.len > 220 { 220 } else { clean_b.len };
            err.append(clean_b[0..take]);
        }
        return false;
    }

    var chunk: u8[>..] = [];
    chunk.resize(8192, 0);
    var carry: u8[>..] = [];
    var delta_txt: u8[>..] = [];
    var saw_any = false;
    var idle_polls: i32 = 0;
    loop {
        if worker_lifetime::cancelled() || sync::atomic_i64_load(cancel_seq) >= my_seq {
            err.append("cancelled");
            return false;
        }
        let n = http::stream_read(stream, chunk[..], 300);
        if n < 0 {
            if worker_lifetime::cancelled() || sync::atomic_i64_load(cancel_seq) >= my_seq { err.append("cancelled"); return false; }
            // Tolerate reasoning model pauses up to 90s (300 x 300ms polls) before timing out
            idle_polls += 1;
            if idle_polls >= 300 {
                if !saw_any { err.append("Cloud LLM stream timed out waiting for tokens"); }
                break;
            }
            continue;
        }
        idle_polls = 0;
        if n == 0 { break; }
        carry.append(chunk[0..n]);
        var ls: i64 = 0;
        for i in carry.len {
            if carry[i] == '\n' {
                let ln = trim(carry[ls..i]);
                if starts_with(ln, "data:") {
                    if parse_sse_delta(prov, ln[5..ln.len], delta_txt) && delta_txt.len > 0 {
                        OnDelta(delta_txt[..]);
                        saw_any = true;
                    }
                }
                ls = i + 1;
            }
        }
        if ls > 0 {
            var rem: u8[>..] = [];
            if ls < carry.len { rem.append(carry[ls..carry.len]); }
            carry.clear();
            carry.append(rem[..]);
        }
    }
    return saw_any || err.len == 0;
}
