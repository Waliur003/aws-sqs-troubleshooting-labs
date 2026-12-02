#!/usr/bin/env bash

set -euo pipefail

: "${SOURCE_QUEUE_URL:?Missing source URL}"
: "${DLQ_URL:?Missing DLQ URL}"
: "${AWS_REGION:?Missing AWS Region}"

FOUND=0

for attempt in {1..12}; do

  echo "==================================="
  echo "Source processing attempt $attempt"

  aws sqs receive-message \
    --queue-url "$SOURCE_QUEUE_URL" \
    --max-number-of-messages 1 \
    --wait-time-seconds 5 \
    --visibility-timeout 2 \
    --message-system-attribute-names All \
    --region "$AWS_REGION" \
    > "evidence/recovery-source-${attempt}.json"

  COUNT=$(jq -r \
    '(.Messages // [] | length)' \
    "evidence/recovery-source-${attempt}.json")

  if [[ "$COUNT" -gt 0 ]]; then

    jq -r '
      .Messages[0] |
      "ReceiveCount=\(.Attributes.ApproximateReceiveCount)
MessageId=\(.MessageId)"
    ' "evidence/recovery-source-${attempt}.json"

    echo "Simulated processing failure."
    echo "Message intentionally NOT deleted."

  else
    echo "No source message returned."
  fi

  sleep 3

  aws sqs receive-message \
    --queue-url "$DLQ_URL" \
    --max-number-of-messages 10 \
    --wait-time-seconds 5 \
    --message-system-attribute-names All \
    --region "$AWS_REGION" \
    > "evidence/recovery-dlq-${attempt}.json"

  if jq -e '
    [.Messages[]? | .Body | fromjson
     | select(.order_id == "ORD-6002")]
    | length > 0
  ' "evidence/recovery-dlq-${attempt}.json" \
    >/dev/null; then

    cp "evidence/recovery-dlq-${attempt}.json" \
       evidence/dlq-success.json

    echo "SUCCESS: ORD-6002 reached the DLQ."

    FOUND=1
    break
  fi

done

if [[ "$FOUND" -ne 1 ]]; then
  echo "ORD-6002 not observed in DLQ."
  echo "Inspect RedrivePolicy, RedriveAllowPolicy, and queue metrics."
  exit 1
fi
