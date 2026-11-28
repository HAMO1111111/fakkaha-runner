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
  # One persistent browser over CDP, so every step inspects the SAME page.
  # Each CLI call is a separate process; without a shared endpoint the
  # follow-up tools have no browser and the report comes out empty.
  EP="http://127.0.0.1:9222"
  CHROME_BIN="$(command -v google-chrome || command -v chromium || command -v chromium-browser || true)"
  if [ -z "$CHROME_BIN" ]; then
    echo "no chromium-based browser on this runner" >>"$LOG"; exit 3
  fi
  step "launch shared browser"
  # Chrome opens the target itself: web-site-open always launches its own
  # private browser, so the only way the follow-up tools see the page is to
  # have the shared browser load it as its start page.
  "$CHROME_BIN" --headless --no-sandbox --disable-gpu --disable-dev-shm-usage \
    --remote-debugging-port=9222 --user-data-dir="$OUT/chrome" "$TARGET" >>"$LOG" 2>&1 &
  CPID=$!
  trap 'kill $CPID 2>/dev/null' EXIT
  READY=0
  for i in $(seq 1 15); do
    curl -sf -m 2 "$EP/json/version" >/dev/null 2>&1 && { READY=1; break; }
    sleep 2
  done
  if [ "$READY" != "1" ]; then
    echo "browser did not open its debug endpoint in time" >>"$LOG"
    tail -30 "$LOG"; exit 3
  fi
  run_tool web-browser-connect --json "{\"cdp_endpoint\":\"$EP\"}" || { tail -50 "$LOG"; exit 3; }
  # Wait (bounded) until the target page shows up among the CDP targets.
  TID=""
  for i in 1 2 3 4 5 6; do
    TID=$(timeout 60 "$CA" --deep --allow-run --project "$PROJ" web-pages-list --json "{\"cdp_endpoint\":\"$EP\"}" 2>/dev/null | \
      jq -r '[.result.targets[] | select(.type=="page" and (.url | startswith("about:") | not))][0].id // empty')
    [ -n "$TID" ] && break
    sleep 4
  done
  TIDJSON=""
  [ -n "$TID" ] && TIDJSON=",\"target_id\":\"$TID\""
  step "open $TARGET"
  # Own-browser open: records title, load health and failed requests (this is
  # also where a block page like "Access Denied" shows up).
  run_tool web-site-open --json "{\"url\":\"$TARGET\"}" || { tail -50 "$LOG"; exit 3; }
  step "page summary (target ${TID:-auto})"
  run_tool web-page-show --json "{\"cdp_endpoint\":\"$EP\"$TIDJSON,\"with_script_text\":true}" || true
  step "js analysis"
  run_tool web-page-js-analyze --json "{\"cdp_endpoint\":\"$EP\"$TIDJSON}" || true
  kill $CPID 2>/dev/null || true
  trap - EXIT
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

step "facts"
python3 "$(dirname "$0")/facts.py" "$PROJ/evidence" "$OUT/facts.json" >>"$LOG" 2>&1 || echo '{}' > "$OUT/facts.json"

step "report"
timeout 120 "$CA" --deep --project "$PROJ" report --format md >"$OUT/summary.md" 2>>"$LOG" || \
  echo "(report generation failed; see run.log)" >"$OUT/summary.md"

# Hard caps so the callback body always fits under the bot's request limit.
head -c 60000 "$OUT/summary.md" >"$OUT/summary.trim.md" && mv "$OUT/summary.trim.md" "$OUT/summary.md"
tail -c 40000 "$LOG" >"$OUT/run.trim.log" && mv "$OUT/run.trim.log" "$OUT/run.log"
exit 0
