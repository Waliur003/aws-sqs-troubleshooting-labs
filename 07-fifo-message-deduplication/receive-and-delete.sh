#!/usr/bin/env bash

set -euo pipefail

EXPECTED="${1:?Usage: $0 EXPECTED PREFIX}"
PREFIX="${2:?Usage: $0 EXPECTED PREFIX}"

: "${QUEUE_URL:?QUEUE_URL not set}"
: "${AWS_REGION:?AWS_REGION not set}"

OUT="evidence/${PREFIX}-received.jsonl"

: > "$OUT"

TOTAL=0

for attempt in {1..10}; do

  if (( TOTAL >= EXPECTED )); then
    break
  fi

  echo "Poll $attempt"

  RESPONSE="evidence/${PREFIX}-poll-${attempt}.json"

  aws sqs receive-message \
    --queue-url "$QUEUE_URL" \
    --max-number-of-messages 10 \
    --wait-time-seconds 5 \
    --message-system-attribute-names All \
    --region "$AWS_REGION" \
    > "$RESPONSE"

  COUNT=$(jq -r \
    '(.Messages // [] | length)' \
    "$RESPONSE")

  if (( COUNT == 0 )); then
    echo "Empty poll."
    continue
  fi

  jq -c '
    .Messages[]? |
    {
      MessageId,
      Body,
      MessageGroupId: .Attributes.MessageGroupId,
      MessageDeduplicationId: .Attributes.MessageDeduplicationId,
      SequenceNumber: .Attributes.SequenceNumber
    }
  ' "$RESPONSE" >> "$OUT"

  while IFS= read -r receipt; do
    aws sqs delete-message \
      --queue-url "$QUEUE_URL" \
      --receipt-handle "$receipt" \
      --region "$AWS_REGION"
  done < <(jq -r '.Messages[]?.ReceiptHandle' "$RESPONSE")

  TOTAL=$((TOTAL + COUNT))

  echo "Received so far: $TOTAL"

done

echo "Final received count: $TOTAL"

if (( TOTAL != EXPECTED )); then
  echo "Expected $EXPECTED but received $TOTAL."
  exit 1
fi

echo "SUCCESS: expected message count received."
