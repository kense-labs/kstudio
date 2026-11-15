#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
WAVE="$(tr -d '[:space:]' < "$ROOT/HEAD")"
ROLE="" STAGE="" KIND="" NOTE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -w) WAVE="$2"; shift 2 ;;
    -r) ROLE="$2"; shift 2 ;;
    -s) STAGE="$2"; shift 2 ;;
    -k) KIND="$2"; shift 2 ;;
    --note) NOTE="$2"; shift 2 ;;
    *) echo "unknown $1" >&2; exit 2 ;;
  esac
done
AT="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
TL="$ROOT/waves/$WAVE/timeline.jsonl"
python3 -c "import json,sys; print(json.dumps({'at':sys.argv[1],'role_id':sys.argv[2],'stage':sys.argv[3],'kind':sys.argv[4],'note':sys.argv[5] or None},ensure_ascii=False))" \
  "$AT" "$ROLE" "$STAGE" "$KIND" "$NOTE" >> "$TL"
