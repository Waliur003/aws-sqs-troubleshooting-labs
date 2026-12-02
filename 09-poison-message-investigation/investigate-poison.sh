#!/usr/bin/env bash

set -euo pipefail

: "${DLQ_URL:?Missing DLQ_URL}"
: "${AWS_REGION:?Missing AWS_REGION}"

FOUND=0

for attempt in {1..24}; do

  echo "DLQ investigation attempt: $attempt"

  aws sqs receive-message \
    --queue-url "$DLQ_URL" \
    --max-number-of-messages 10 \
    --wait-time-seconds 5 \
    --message-system-attribute-names All \
    --visibility-timeout 30 \
    --region "$AWS_REGION" \
    > "evidence/dlq-poll-${attempt}.json"

  if jq -e '
    [.Messages[]?
      | .Body
      | fromjson?
      | select(.order_id == "ORD-9002")]
    | length > 0
  ' "evidence/dlq-poll-${attempt}.json" \
    >/dev/null; then

    cp "evidence/dlq-poll-${attempt}.json" \
       evidence/poison-in-dlq.json

    echo "SUCCESS: ORD-9002 found in DLQ."

    FOUND=1
    break
  fi

  sleep 5

done

if [[ "$FOUND" -ne 1 ]]; then
  echo "Poison message not observed in DLQ."
  echo "Inspect Lambda errors and redrive configuration."
  exit 1
fi
