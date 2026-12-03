#!/usr/bin/env bash

set -euo pipefail

PHASE="${1:?Usage: $0 PHASE COUNT}"
COUNT="${2:?Usage: $0 PHASE COUNT}"

: "${QUEUE_URL:?Missing QUEUE_URL}"
: "${AWS_REGION:?Missing AWS_REGION}"

if ! [[ "$COUNT" =~ ^[0-9]+$ ]] || (( COUNT < 1 )); then
  echo "COUNT must be a positive integer."
  exit 1
fi

mkdir -p evidence

for ((start=1; start<=COUNT; start+=10)); do

  end=$((start + 9))

  if (( end > COUNT )); then
    end=$COUNT
  fi

  FILE="evidence/${PHASE}-batch-${start}.json"

  jq -n \
    --arg phase "$PHASE" \
    --argjson start "$start" \
    --argjson end "$end" \
    '[
      range($start; $end + 1)
      | {
          Id: ("msg-" + tostring),
          MessageBody: ({
            order_id: ($phase + "-ORD-" + tostring),
            phase: $phase,
            status: "PENDING"
          } | tojson)
        }
    ]' > "$FILE"

  echo "Sending orders $start through $end"

  aws sqs send-message-batch \
    --queue-url "$QUEUE_URL" \
    --entries "file://$FILE" \
    --region "$AWS_REGION" \
    > "evidence/${PHASE}-send-${start}.json"

  # Batch API can succeed at the request level
  # while individual entries fail.
  FAILED=$(jq -r \
    '(.Failed // [] | length)' \
    "evidence/${PHASE}-send-${start}.json")

  if (( FAILED > 0 )); then
    echo "ERROR: $FAILED messages failed to send."
    jq '.Failed' "evidence/${PHASE}-send-${start}.json"
    exit 1
  fi

done

echo "Producer completed $COUNT send attempts."
