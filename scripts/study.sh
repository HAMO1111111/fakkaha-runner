#!/usr/bin/env bash
# Run one craft-anything study job. Args: TARGET KIND OUTDIR
# KIND is "site" (http/https URL) or "repo" (a public GitHub repo URL to clone
# and inspect). Output: $OUTDIR/summary.md (human report) and raw JSON files.
set -u

TARGET="${1:?target required}"
KIND="${2:?kind required}"
OUT="${3:-out}"
mkdir -p "$OUT"

CA=./ca
PROJ="$OUT/project"
LOG="$OUT/run.log"
: > "$LOG"

step() { echo "== $* ==" | tee -a "$LOG"; }

# Cap every individual tool run so one stuck target cannot eat the job.
run_tool() {
  timeout 240 "$CA" --deep --allow-run --project "$PROJ" "$@" >>"$LOG" 2>&1
}

if [ "$KIND" = "site" ]; then
  case "$TARGET" in
    http://*|https://*) ;;
    *) echo "refused: site kind needs http/https target" >>"$LOG"; exit 2 ;;
  esac
  step "launch browser (no-sandbox)"
  run_tool web-browser-connect --json '{"launch":true,"no_sandbox":true,"headless":true}' || { tail -50 "$LOG"; exit 3; }
  step "open $TARGET"
  run_tool web-site-open --json "{\"url\":\"$TARGET\"}" || { tail -50 "$LOG"; exit 3; }
  step "page summary"
  run_tool web-page-show --json '{"scripts":true}' || true
  step "js analysis"
  run_tool web-page-js-analyze || true
elif [ "$KIND" = "repo" ]; then
  case "$TARGET" in
    https://github.com/*) ;;
    *) echo "refused: repo kind needs a github.com URL" >>"$LOG"; exit 2 ;;
  esac
  step "clone $TARGET"
  git clone --depth 1 "$TARGET" "$OUT/clone" >>"$LOG" 2>&1 || exit 3
  step "triage"
  run_tool core-target-open --path "$OUT/clone" || exit 3
  run_tool core-overview-show || true
else
  echo "unknown kind: $KIND" >>"$LOG"
  exit 2
fi

step "report"
timeout 120 "$CA" --project "$PROJ" report --format md >"$OUT/summary.md" 2>>"$LOG" || \
  echo "(report generation failed; see run.log)" >"$OUT/summary.md"

# Hard caps so the callback body always fits under the bot's request limit.
head -c 60000 "$OUT/summary.md" >"$OUT/summary.trim.md" && mv "$OUT/summary.trim.md" "$OUT/summary.md"
tail -c 40000 "$LOG" >"$OUT/run.trim.log" && mv "$OUT/run.trim.log" "$OUT/run.log"
exit 0
