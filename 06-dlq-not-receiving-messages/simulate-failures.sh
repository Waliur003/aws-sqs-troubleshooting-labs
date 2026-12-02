#!/usr/bin/env bash

set -euo pipefail

: "${SOURCE_QUEUE_URL:?SOURCE_QUEUE_URL not set}"
: "${AWS_REGION:?AWS_REGION not set}"

for attempt in 1 2 3; do

  echo "=== Failed processing attempt $attempt ==="

  aws sqs receive-message \
    --queue-url "$SOURCE_QUEUE_URL" \
    --max-number-of-messages 1 \
    --wait-time-seconds 5 \
    --visibility-timeout 2 \
    --message-system-attribute-names All \
    --region "$AWS_REGION" \
    > "evidence/fault-receive-${attempt}.json"

  COUNT=$(jq -r \
    '(.Messages // [] | length)' \
    "evidence/fault-receive-${attempt}.json")

  if [[ "$COUNT" -eq 0 ]]; then
    echo "No message received; check visibility."
    exit 1
  fi

  jq -r '
    .Messages[0] |
    "MessageId: \(.MessageId)
ReceiveCount: \(.Attributes.ApproximateReceiveCount)
Body: \(.Body)"
  ' "evidence/fault-receive-${attempt}.json"

  echo "Simulated application error: invalid order."
  echo "Intentionally NOT deleting the message."

  sleep 3

done
