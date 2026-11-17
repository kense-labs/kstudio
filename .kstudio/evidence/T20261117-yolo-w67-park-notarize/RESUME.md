# Parked slice · notarize / formal publish

**Why parked:** Apple notarize credentials / user push intent still required (W28–W35 lineage).

**Does not stop YOLO:** overall goal remains 日常可装可用 without claiming notarized distribution.

**Resume needs:**
1. User provides notarize profile / Apple credentials path
2. Explicit push/release authorization

**Meanwhile productive paths:** companion browser P0 (W66 done), L3 green, share skill names aligned, Gatekeeper tips already in DMG/About.

## Re-probe 2026-11-17 (W110)

- `notarytool --keychain-profile kstudio` → no password item
- `APPLE_API_KEY_PATH` unset
- Signed dual-arch DMGs exist (`notarized:false`) under `dist/`
- Resume: store-credentials or set API key env, then `scripts/notarize-macos.sh` (without `--no-notarize`)
