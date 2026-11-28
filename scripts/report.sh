#!/usr/bin/env bash
# POST the study result back to the bot. Args: PAYLOAD_JSON STUDY_OUTCOME OUTDIR
# The callback token is single-use and comes from the dispatch payload; it is
# never echoed. Body stays well under the bot's request-size limit.
set -u

PAYLOAD="${1:?payload required}"
OUTCOME="${2:-unknown}"
OUT="${3:-out}"

JOB_ID=$(echo "$PAYLOAD" | jq -r .job_id)
TOKEN=$(echo "$PAYLOAD" | jq -r .callback_token)
CALLBACK=$(echo "$PAYLOAD" | jq -r .callback_url)

if [ -z "$CALLBACK" ] || [ "$CALLBACK" = "null" ]; then
  echo "no callback_url in payload; nothing to do"
  exit 0
fi

SUMMARY=$(cat "$OUT/summary.md" 2>/dev/null || echo "(no summary produced)")
RUNLOG=$(cat "$OUT/run.log" 2>/dev/null || true)
FACTS=$(head -c 20000 "$OUT/facts.json" 2>/dev/null || echo '{}')
[ -z "$FACTS" ] && FACTS='{}'

jq -n \
  --arg job_id "$JOB_ID" \
  --arg token "$TOKEN" \
  --arg outcome "$OUTCOME" \
  --arg summary "$SUMMARY" \
  --arg runlog "$RUNLOG" \
  --arg facts "$FACTS" \
  --arg run_url "https://github.com/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID" \
  '{job_id:$job_id, token:$token, outcome:$outcome, summary:$summary, runlog:$runlog, facts:$facts, run_url:$run_url}' \
  > "$OUT/callback.json"

curl -sS -m 30 -X POST "$CALLBACK" \
  -H "Content-Type: application/json" \
  --data-binary @"$OUT/callback.json" \
  -o "$OUT/callback-response.txt" \
  -w "callback http %{http_code}\n"
