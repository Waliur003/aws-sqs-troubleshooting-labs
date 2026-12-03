#!/usr/bin/env bash

set -euo pipefail

PHASE="${1:?Usage: $0 PHASE}"
MAX_CHECKS=45

: "${QUEUE_URL:?Missing QUEUE_URL}"
: "${AWS_REGION:?Missing AWS_REGION}"

OUTPUT="evidence/${PHASE}-backlog.jsonl"

: > "$OUTPUT"

START=$(date +%s)

for ((attempt=1; attempt<=MAX_CHECKS; attempt++)); do

  RESPONSE=$(aws sqs get-queue-attributes \
    --queue-url "$QUEUE_URL" \
    --attribute-names \
      ApproximateNumberOfMessages \
      ApproximateNumberOfMessagesNotVisible \
    --region "$AWS_REGION")

  VISIBLE=$(jq -r \
    '.Attributes.ApproximateNumberOfMessages // "0"' \
    <<< "$RESPONSE")

  INFLIGHT=$(jq -r \
    '.Attributes.ApproximateNumberOfMessagesNotVisible // "0"' \
    <<< "$RESPONSE")

  ELAPSED=$(($(date +%s) - START))

  jq -nc \
    --arg phase "$PHASE" \
    --argjson elapsed "$ELAPSED" \
    --argjson visible "$VISIBLE" \
    --argjson inflight "$INFLIGHT" \
    '{
      phase: $phase,
      elapsed_seconds: $elapsed,
      visible_messages: $visible,
      inflight_messages: $inflight
    }' >> "$OUTPUT"

  echo "Time=${ELAPSED}s Visible=$VISIBLE InFlight=$INFLIGHT"

  if (( VISIBLE == 0 && INFLIGHT == 0 )); then
    echo "Queue appears drained."
    break
  fi

  sleep 3
done

END=$(date +%s)

echo "$((END - START))" \
  > "evidence/${PHASE}-monitor-duration.txt"
