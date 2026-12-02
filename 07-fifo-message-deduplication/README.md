# Lab 07 — Amazon SQS FIFO Message Deduplication

**Production-Style AWS Cloud Engineering & Cloud Security Engineering Troubleshooting**

## Overview

This lab demonstrates how incorrect FIFO message deduplication configuration can cause Amazon SQS to accept messages successfully without making them available for consumer processing.

Amazon Simple Queue Service (SQS) supports two queue types:

- Standard queues.
- First-In-First-Out (FIFO) queues.

FIFO queues support ordered message processing within message groups and deduplication of repeated sends.

However, incorrect application logic can cause legitimate business events to be suppressed.

A common production problem occurs when an application reuses the same `MessageDeduplicationId` for different orders.

The Amazon SQS SendMessage API returns a successful response, but a subsequent send with the same deduplication ID within the five-minute interval does not introduce another deliverable message.

This can result in missing business operations even though producer logs report successful API calls.

In this lab, we create an SQS FIFO queue named `sqs-lab07-orders.fifo` in the `us-east-1` Region.

We first establish a healthy messaging baseline.

Next, we deliberately reproduce a deduplication ID collision by sending two different orders with the same MessageDeduplicationId.

We investigate why ORD-7001 is delivered while ORD-7002 is suppressed.

We then correct the producer configuration by assigning distinct deduplication IDs to distinct business operations.

Next, we enable content-based deduplication and reproduce another failure: two messages with identical bodies but different message attributes are treated as duplicates.

We remediate the problem by including unique business identifiers in the message bodies.

Finally, we test FIFO message-group ordering, review AWS CLI evidence, investigate CloudWatch metrics, analyze security and cost considerations, and clean up the temporary AWS resources.

### Primary Learning Outcome

A successful SQS FIFO SendMessage response does not guarantee that the request introduced another deliverable message.

Correct MessageDeduplicationId design and content-based deduplication configuration are essential for reliable business workflows.

---

## 01. Incident Metadata

| Item | Configuration |
|---|---|
| Incident ID | INC-SQS-007 |
| Lab Name | FIFO Message Deduplication |
| Difficulty | Intermediate |
| Primary AWS Service | Amazon SQS |
| Supporting Services | IAM, STS, CloudWatch |
| AWS Region | `us-east-1` |
| Operating System | WSL2 Ubuntu |
| Tools | AWS CLI v2, Bash, jq |
| Queue Name | `sqs-lab07-orders.fifo` |
| Queue Type | FIFO |
| Initial Content-Based Deduplication | Disabled |
| Deduplication Window | 5 minutes |
| Default Visibility Timeout | 30 seconds |
| Receive Wait Time | 10 seconds |
| Primary Message Group | `orders-lab07` |
| Fault 01 | Reused explicit deduplication ID |
| Fault 02 | Identical message bodies |
| Additional Investigation | FIFO message ordering |
| Primary Symptom | Successful sends, missing deliveries |
| Root Cause | Incorrect deduplication strategy |
| Remediation | Distinct IDs or bodies for distinct operations |
| Verification | Message bodies and FIFO attributes |
| Project Tag | SQS-Troubleshooting-Lab07 |
| Cleanup | Delete temporary FIFO queue |

### Learning Objectives

- Understand SQS FIFO queues.
- Understand MessageGroupId.
- Understand MessageDeduplicationId.
- Understand the five-minute deduplication interval.
- Investigate successful sends that do not produce deliveries.
- Reproduce explicit deduplication ID collisions.
- Configure content-based deduplication.
- Understand SHA-256-based message body deduplication.
- Understand why message attributes are excluded from the hash.
- Correct producer deduplication logic.
- Verify FIFO ordering.
- Inspect SequenceNumber.
- Use AWS CLI for FIFO troubleshooting.
- Implement Bash-based consumer verification.
- Review relevant CloudWatch metrics.
- Understand producer idempotency.
- Apply least-privilege IAM.
- Perform production incident root cause analysis.
- Clean up temporary resources.

---

## 02. Production Incident Scenario

### Business Context

An e-commerce platform uses an Amazon SQS FIFO queue to process orders.

The application requires messages belonging to a particular processing group to be handled in order.

The producer assigns:

- A MessageGroupId.
- A MessageDeduplicationId.
- A JSON message body.

The intended architecture is:

```text
Customer Order
      |
      v
Order Producer
      |
      v
SendMessage
      |
      v
Amazon SQS FIFO
      |
      v
Order Consumer
      |
      v
Process Order
      |
      v
DeleteMessage
```

### Production Failure

A developer introduces a bug that assigns the same deduplication ID to two different orders.

Example:

```text
ORD-7001
MessageDeduplicationId = DUPLICATE-ID-7001

ORD-7002
MessageDeduplicationId = DUPLICATE-ID-7001
```

Both SendMessage requests succeed.

However, the second order is treated as a duplicate during the deduplication interval.

Only the first message becomes available for delivery.

### Production Symptoms

- SendMessage returns success.
- MessageId is returned.
- Producer logs report both orders as sent.
- Consumer receives ORD-7001.
- Consumer does not receive ORD-7002.
- No corresponding business operation occurs for ORD-7002.
- The queue itself remains operational.

### Potential Business Impact

- Missing order-processing events.
- Delayed customer transactions.
- Incomplete inventory synchronization.
- Missing workflow steps.
- Inconsistent producer and consumer records.
- Difficult incident investigation.
- Reduced reliability of event-driven applications.

### Incident Objective

Identify the incorrectly reused deduplication identifier and ensure distinct business operations are not unintentionally suppressed.

---

## 03. AWS Architecture

### Broken Architecture — Explicit Deduplication ID Collision

```text
               Order Producer
                     |
            +--------+--------+
            |                 |
            v                 v
        ORD-7001          ORD-7002
            |                 |
            v                 v
       DedupId=A          DedupId=A
            |                 |
            +--------+--------+
                     |
                     v
               SQS FIFO Queue
                     |
              +------+------+
              |             |
              v             v
        ORD-7001 Stored  ORD-7002 Suppressed
              |
              v
            Consumer
              |
              v
       Processes ORD-7001 Only
```

### Recovered Architecture

```text
                Order Producer
                      |
             +--------+--------+
             |                 |
             v                 v
         ORD-7003          ORD-7004
             |                 |
             v                 v
       DedupId=7003      DedupId=7004
             |                 |
             +--------+--------+
                      |
                      v
                SQS FIFO Queue
                      |
                      v
              Both Messages Stored
                      |
                      v
               FIFO Consumer
                      |
                      v
              Process ORD-7003
                      |
                      v
              Process ORD-7004
```

### AWS Components

| Component | Purpose |
|---|---|
| SQS FIFO Queue | Ordered and deduplicated messaging |
| MessageGroupId | Identifies message ordering group |
| MessageDeduplicationId | Identifies repeated sends |
| ContentBasedDeduplication | Generates deduplication IDs from message bodies |
| SequenceNumber | FIFO send sequence identifier |
| SendMessage | Publishes messages |
| ReceiveMessage | Retrieves messages |
| DeleteMessage | Deletes processed messages |
| SetQueueAttributes | Modifies queue configuration |
| GetQueueAttributes | Retrieves configuration |
| AWS STS | Verifies caller identity |
| IAM | Controls access |
| CloudWatch | Provides operational metrics |
| AWS CLI | Executes troubleshooting commands |
| Bash | Automates receiving and deletion |
| jq | Processes JSON evidence |

---

## 04. Understanding Standard vs. FIFO Queues

### Standard Queue

Standard queues provide:

- At-least-once message delivery.
- Best-effort ordering.
- High-throughput messaging.
- Support for duplicate deliveries.

### FIFO Queue

FIFO queues provide:

- Ordered delivery within message groups.
- Five-minute send deduplication.
- MessageGroupId support.
- MessageDeduplicationId support.
- Content-based deduplication options.

### Comparison

| Feature | Standard Queue | FIFO Queue |
|---|---|---|
| Ordering | Best effort | Preserved within message group |
| Duplicate Delivery | Possible | Send deduplication within defined window |
| MessageGroupId Required | No | Yes |
| MessageDeduplicationId | Not the normal Standard queue deduplication mechanism | Required unless content-based deduplication supplies it |
| Queue Name | General name | Must end with `.fifo` |
| Processing Model | At least once | Ordering and deduplication controls with consumer retry considerations |

### Important Limitation

FIFO send deduplication does not make every downstream business operation exactly once.

Applications must still handle processing failures, retries, and operations outside the deduplication interval.

---

## 05. Understanding MessageGroupId

MessageGroupId identifies a logical message group.

Messages within the same group are delivered in order.

### Example

```text
MessageGroupId = customer-1001

ORD-7009
    |
    v
ORD-7010
    |
    v
ORD-7011
```

### Multiple Groups

```text
                 SQS FIFO Queue
                      |
            +---------+---------+
            |                   |
            v                   v
       customer-1001       customer-2002
            |                   |
            v                   v
          Order A             Order X
            |                   |
            v                   v
          Order B             Order Y
```

Different groups can make progress independently.

### Important Lesson

MessageGroupId controls ordering and processing coordination.

MessageDeduplicationId controls deduplication.

They are not interchangeable.

---

## 06. Understanding MessageDeduplicationId

A MessageDeduplicationId identifies messages for FIFO send deduplication.

### Example

```text
Send ORD-7001
DeduplicationId = ORDER-7001
        |
        v
Message Accepted

Send ORD-7001 Again
DeduplicationId = ORDER-7001
        |
        v
Duplicate Suppressed
```

### Five-Minute Window

SQS FIFO tracks deduplication identifiers for a five-minute interval.

Within this interval, repeated sends with the same deduplication ID can return successful responses without introducing another deliverable message.

### Critical Behavior

Deleting the first message does not immediately reset the deduplication tracking.

If the same ID is reused within the window, the new send can still be suppressed.

### Production Guidance

Use a stable ID for retries of the same logical operation.

Use a different ID for genuinely different business operations.

---

## 07. Understanding Content-Based Deduplication

Content-based deduplication lets SQS generate deduplication IDs automatically.

The generated identifier is based on a SHA-256 hash of the message body.

### Example

```text
Message Body:
{"event":"PAYMENT_PENDING","amount":100}

                 |
                 v
           SHA-256 Hash
                 |
                 v
        Generated Deduplication ID
```

### Important Limitation

Message attributes are not included in the generated content-based hash.

Two messages can have different attributes but identical bodies and therefore be treated as duplicates.

### Explicit Override

When content-based deduplication is enabled, an explicitly supplied MessageDeduplicationId takes precedence over the automatically generated identifier.

### Production Lesson

Content-based deduplication works best when the message body contains the information necessary to distinguish different logical events.

---

## 08. Prerequisites and Safety

### Required Tools

- WSL2 Ubuntu.
- AWS CLI v2.
- Bash.
- jq.
- Valid AWS credentials.
- Permissions to create and manage a dedicated FIFO queue.

### Relevant IAM Actions

```text
sts:GetCallerIdentity

sqs:CreateQueue
sqs:GetQueueUrl
sqs:GetQueueAttributes
sqs:SetQueueAttributes
sqs:ListQueueTags
sqs:SendMessage
sqs:ReceiveMessage
sqs:DeleteMessage
sqs:DeleteQueue

cloudwatch:GetMetricStatistics
```

These are relevant IAM actions, not a complete deployable IAM policy.

### Safety Requirements

- Use a disposable lab queue.
- Do not modify production resources.
- Verify AWS account and Region.
- Use fabricated order data.
- Keep polling loops bounded.
- Delete successfully processed messages.
- Review evidence before publishing.
- Verify project tags before cleanup.
- Do not change account-wide IAM policies.

### Project Tag

```text
Project = SQS-Troubleshooting-Lab07
```

---

## 09. Prepare WSL2 Ubuntu

### Step 1 — Create Lab Directory

```bash
cd ~/aws-sqs-troubleshooting-labs

mkdir -p 07-fifo-message-deduplication

cd 07-fifo-message-deduplication

mkdir -p evidence
```

### Step 2 — Verify Tools

```bash
aws --version
jq --version
```

### Step 3 — Verify Authentication

```bash
aws sts get-caller-identity
```

### Step 4 — Configure Environment Variables

```bash
export AWS_REGION="us-east-1"
export AWS_DEFAULT_REGION="$AWS_REGION"
export AWS_PAGER=""

export ACCOUNT_ID=$(aws sts get-caller-identity \
  --query Account \
  --output text)

export QUEUE_NAME="sqs-lab07-orders.fifo"

export PROJECT_TAG="SQS-Troubleshooting-Lab07"

export QUEUE_ARN="arn:aws:sqs:${AWS_REGION}:${ACCOUNT_ID}:${QUEUE_NAME}"

export MESSAGE_GROUP_ID="orders-lab07"
```

### Step 5 — Verify Variables

```bash
echo "$AWS_REGION"
echo "$ACCOUNT_ID"
echo "$QUEUE_NAME"
echo "$QUEUE_ARN"
echo "$MESSAGE_GROUP_ID"
```

### Step 6 — Create `.gitignore`

```bash
cat > .gitignore <<'EOF'
evidence/
lab07-resources.env

*.log
.env
.env.*
*.pem
*.key

__pycache__/
*.pyc
EOF
```

---

## 10. Verify AWS Identity and Existing Resources

### Step 1 — Verify Caller

```bash
aws sts get-caller-identity \
  --output json
```

### Step 2 — Verify Region

```bash
echo "$AWS_REGION"
```

Expected:

```text
us-east-1
```

### Step 3 — Check Queue Existence

```bash
aws sqs get-queue-url \
  --queue-name "$QUEUE_NAME" \
  --region "$AWS_REGION"
```

Expected for a new lab:

```text
QueueDoesNotExist
```

### Step 4 — Check Matching Queues

```bash
aws sqs list-queues \
  --queue-name-prefix "$QUEUE_NAME" \
  --region "$AWS_REGION"
```

If the queue already exists, confirm ownership before modifying it.

---

## 11. Create the SQS FIFO Queue

### Step 1 — Create Queue

```bash
aws sqs create-queue \
  --queue-name "$QUEUE_NAME" \
  --attributes \
    FifoQueue=true,ContentBasedDeduplication=false,VisibilityTimeout=30,ReceiveMessageWaitTimeSeconds=10 \
  --tags "Project=$PROJECT_TAG" \
  --region "$AWS_REGION"
```

### Step 2 — Retrieve Queue URL

```bash
export QUEUE_URL=$(aws sqs get-queue-url \
  --queue-name "$QUEUE_NAME" \
  --query QueueUrl \
  --output text \
  --region "$AWS_REGION")
```

### Step 3 — Verify URL

```bash
echo "$QUEUE_URL"
```

Expected structure:

```text
https://sqs.us-east-1.amazonaws.com/ACCOUNT_ID/sqs-lab07-orders.fifo
```

### Step 4 — Inspect Queue Attributes

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names \
    QueueArn \
    FifoQueue \
    ContentBasedDeduplication \
    VisibilityTimeout \
    ReceiveMessageWaitTimeSeconds \
  --region "$AWS_REGION"
```

Expected:

```text
FifoQueue = true
ContentBasedDeduplication = false
VisibilityTimeout = 30
ReceiveMessageWaitTimeSeconds = 10
```

### Step 5 — Verify Resource Tag

```bash
aws sqs list-queue-tags \
  --queue-url "$QUEUE_URL" \
  --region "$AWS_REGION"
```

### Step 6 — Save Baseline Evidence

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names All \
  --region "$AWS_REGION" \
  > evidence/healthy-queue-attributes.json
```

---

## 12. Establish Healthy Messaging Baseline

### Step 1 — Send ORD-7000

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-group-id "$MESSAGE_GROUP_ID" \
  --message-deduplication-id "BASELINE-7000" \
  --message-body '{"order_id":"ORD-7000","status":"PENDING"}' \
  --region "$AWS_REGION" \
  > evidence/baseline-send.json
```

### Step 2 — Inspect SendMessage Response

```bash
jq . evidence/baseline-send.json
```

Expected fields:

```text
MessageId
MD5OfMessageBody
SequenceNumber
```

### Step 3 — Receive ORD-7000

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 1 \
  --wait-time-seconds 10 \
  --message-system-attribute-names All \
  --region "$AWS_REGION" \
  > evidence/baseline-receive.json
```

### Step 4 — Verify Order

```bash
jq -e '
  .Messages[0].Body
  | fromjson
  | .order_id == "ORD-7000"
' evidence/baseline-receive.json
```

Expected:

```text
true
```

### Step 5 — Inspect FIFO Attributes

```bash
jq '
  .Messages[0]
  | {
      MessageId,
      MessageGroupId: .Attributes.MessageGroupId,
      MessageDeduplicationId: .Attributes.MessageDeduplicationId,
      SequenceNumber: .Attributes.SequenceNumber
    }
' evidence/baseline-receive.json
```

### Step 6 — Delete Message

```bash
BASELINE_RECEIPT=$(jq -r \
  '.Messages[0].ReceiptHandle // empty' \
  evidence/baseline-receive.json)

aws sqs delete-message \
  --queue-url "$QUEUE_URL" \
  --receipt-handle "$BASELINE_RECEIPT" \
  --region "$AWS_REGION"
```

### Baseline Result

| Operation | Expected |
|---|---|
| SendMessage | Successful |
| ReceiveMessage | Successful |
| MessageGroupId | Present |
| MessageDeduplicationId | Present |
| SequenceNumber | Present |
| DeleteMessage | Successful |

---

## 13. Fault Injection 01 — Duplicate Deduplication IDs

### Fault Description

Two distinct business orders use the same MessageDeduplicationId.

### Step 1 — Send ORD-7001

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-group-id "$MESSAGE_GROUP_ID" \
  --message-deduplication-id "DUPLICATE-ID-7001" \
  --message-body '{"order_id":"ORD-7001","amount":100}' \
  --region "$AWS_REGION" \
  > evidence/fault-first-send.json
```

### Step 2 — Send ORD-7002 With Same ID

Execute promptly within five minutes of the previous send.

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-group-id "$MESSAGE_GROUP_ID" \
  --message-deduplication-id "DUPLICATE-ID-7001" \
  --message-body '{"order_id":"ORD-7002","amount":200}' \
  --region "$AWS_REGION" \
  > evidence/fault-second-send.json
```

### Step 3 — Inspect Responses

```bash
jq . evidence/fault-first-send.json

jq . evidence/fault-second-send.json
```

### Step 4 — Verify Both API Requests Succeeded

```bash
jq -e '.MessageId != null' \
  evidence/fault-first-send.json

jq -e '.MessageId != null' \
  evidence/fault-second-send.json
```

Expected:

```text
true
true
```

### Important Observation

Both send requests are accepted.

However, the second send does not introduce another deliverable message because the deduplication identifier is reused within the five-minute interval.

---

## 14. Investigate Missing ORD-7002

### Step 1 — Receive Available Messages

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 10 \
  --wait-time-seconds 10 \
  --message-system-attribute-names All \
  --region "$AWS_REGION" \
  > evidence/fault-receive.json
```

### Step 2 — Inspect Received Order IDs

```bash
jq -r '
  .Messages[]?
  | .Body
  | fromjson
  | .order_id
' evidence/fault-receive.json
```

Expected:

```text
ORD-7001
```

### Step 3 — Verify ORD-7002 Is Absent

```bash
jq -e '
  [.Messages[]? | .Body | fromjson | .order_id]
  | index("ORD-7002") == null
' evidence/fault-receive.json
```

Expected:

```text
true
```

For stronger evidence, also verify ORD-7001 was received:

```bash
jq -e '
  [.Messages[]? | .Body | fromjson | .order_id]
  | index("ORD-7001") != null
' evidence/fault-receive.json
```

### Step 4 — Delete Received Messages

```bash
jq -r '.Messages[]?.ReceiptHandle' \
  evidence/fault-receive.json |
while IFS= read -r receipt; do

  aws sqs delete-message \
    --queue-url "$QUEUE_URL" \
    --receipt-handle "$receipt" \
    --region "$AWS_REGION"

done
```

### Step 5 — Inspect Queue Attributes

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesNotVisible \
    ContentBasedDeduplication \
  --region "$AWS_REGION" \
  > evidence/fault-queue-attributes.json
```

### Investigation Findings

| Check | Finding |
|---|---|
| Queue exists | Yes |
| FIFO enabled | Yes |
| Content-based deduplication | Disabled |
| ORD-7001 send | Accepted |
| ORD-7002 send | Accepted |
| Shared deduplication ID | Yes |
| ORD-7001 delivered | Yes |
| ORD-7002 delivered separately | No |
| Root cause | Explicit deduplication ID collision |

### Important Detail

Deleting ORD-7001 does not reset the five-minute deduplication window.

---

## 15. Root Cause Analysis — Fault 01

### Primary Root Cause

The producer reused a MessageDeduplicationId for two distinct business operations.

### Five Whys

**Why 1 — Why did ORD-7002 not reach the consumer?**

SQS treated its send as a duplicate.

**Why 2 — Why was ORD-7002 considered a duplicate?**

Its MessageDeduplicationId matched ORD-7001.

**Why 3 — Why did both orders use the same ID?**

The simulated producer contained incorrect deduplication-ID assignment logic.

**Why 4 — Why wasn't the issue detected?**

The producer validated API success but did not verify downstream delivery.

**Why 5 — How can this be prevented?**

Use stable unique business-operation identifiers, add producer validation, and test the end-to-end message lifecycle.

### Root Cause Diagram

```text
ORD-7001 Sent
       |
       v
DedupId = DUPLICATE-ID-7001
       |
       v
Message Eligible for Delivery
       |
       v
ORD-7002 Sent
       |
       v
DedupId = DUPLICATE-ID-7001
       |
       v
SQS Detects Matching ID
       |
       v
Second Send Suppressed
       |
       v
ORD-7002 Not Delivered
```

---

## 16. Remediation 01 — Use Correct Deduplication IDs

### Step 1 — Send ORD-7003

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-group-id "$MESSAGE_GROUP_ID" \
  --message-deduplication-id "ORDER-7003" \
  --message-body '{"order_id":"ORD-7003","amount":300}' \
  --region "$AWS_REGION" \
  > evidence/recovery-first-send.json
```

### Step 2 — Send ORD-7004

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-group-id "$MESSAGE_GROUP_ID" \
  --message-deduplication-id "ORDER-7004" \
  --message-body '{"order_id":"ORD-7004","amount":400}' \
  --region "$AWS_REGION" \
  > evidence/recovery-second-send.json
```

### Step 3 — Receive Messages

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 10 \
  --wait-time-seconds 10 \
  --message-system-attribute-names All \
  --region "$AWS_REGION" \
  > evidence/recovery-receive.json
```

### Step 4 — Inspect Orders

```bash
jq -r '
  .Messages[]?
  | .Body
  | fromjson
  | .order_id
' evidence/recovery-receive.json
```

Expected: ORD-7003 and ORD-7004 are deliverable.

A single receive call is not guaranteed to return every available message.

If only one arrives, receive the remaining message in another request.

### Step 5 — Delete Received Messages

```bash
jq -r '.Messages[]?.ReceiptHandle' \
  evidence/recovery-receive.json |
while IFS= read -r receipt; do

  aws sqs delete-message \
    --queue-url "$QUEUE_URL" \
    --receipt-handle "$receipt" \
    --region "$AWS_REGION"

done
```

### Remediation Result

Distinct deduplication IDs allow distinct business operations to be delivered separately.

---

## 17. Create Reusable FIFO Consumer Script

A reusable consumer makes it easier to verify message delivery and delete successfully received messages.

### Step 1 — Create `receive-and-delete.sh`

```bash
cat > receive-and-delete.sh <<'EOF'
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
    .Messages[]?
    | {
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
EOF

chmod +x receive-and-delete.sh
```

### Step 2 — Validate Bash Syntax

```bash
bash -n receive-and-delete.sh
```

### Script Responsibilities

| Component | Purpose |
|---|---|
| Expected count | Specifies number of messages to verify |
| Prefix | Organizes evidence files |
| Long polling | Reduces empty responses |
| JSONL output | Records received messages |
| FIFO attributes | Preserves group and deduplication evidence |
| DeleteMessage | Acknowledges received messages |
| Bounded attempts | Prevents unlimited polling |

### Limitation

The script is intended for an isolated lab queue without other producers or consumers.

It is not a production consumer with business processing, idempotency, concurrency management, and full retry handling.

---

## 18. Fault Injection 02 — Content-Based Deduplication

### Production Fault

A producer sends two different business events with identical message bodies.

The producer distinguishes them using message attributes.

However, SQS content-based deduplication does not include message attributes in the generated hash.

### Step 1 — Enable Content-Based Deduplication

```bash
aws sqs set-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attributes ContentBasedDeduplication=true \
  --region "$AWS_REGION"
```

### Step 2 — Verify Configuration

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names ContentBasedDeduplication \
  --region "$AWS_REGION"
```

Expected after propagation:

```text
ContentBasedDeduplication = true
```

### Step 3 — Save Evidence

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names All \
  --region "$AWS_REGION" \
  > evidence/content-based-attributes.json
```

### Step 4 — Send ORD-7005 Event

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-group-id "$MESSAGE_GROUP_ID" \
  --message-body '{"event":"PAYMENT_PENDING","amount":100}' \
  --message-attributes '{
    "OrderId": {
      "DataType": "String",
      "StringValue": "ORD-7005"
    }
  }' \
  --region "$AWS_REGION" \
  > evidence/content-first-send.json
```

### Step 5 — Send ORD-7006 Event

Run promptly within the deduplication interval.

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-group-id "$MESSAGE_GROUP_ID" \
  --message-body '{"event":"PAYMENT_PENDING","amount":100}' \
  --message-attributes '{
    "OrderId": {
      "DataType": "String",
      "StringValue": "ORD-7006"
    }
  }' \
  --region "$AWS_REGION" \
  > evidence/content-second-send.json
```

### Step 6 — Inspect Both Responses

```bash
jq . evidence/content-first-send.json

jq . evidence/content-second-send.json
```

Expected: both sends succeed.

### Step 7 — Receive Messages

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 10 \
  --wait-time-seconds 10 \
  --message-system-attribute-names All \
  --message-attribute-names All \
  --region "$AWS_REGION" \
  > evidence/content-fault-receive.json
```

### Step 8 — Inspect Attributes

```bash
jq '
  .Messages[]?
  | {
      Body,
      OrderId: .MessageAttributes.OrderId.StringValue,
      DeduplicationId: .Attributes.MessageDeduplicationId
    }
' evidence/content-fault-receive.json
```

Expected: ORD-7005's message is delivered; ORD-7006's identically hashed message is suppressed.

### Step 9 — Delete Received Message

```bash
jq -r '.Messages[]?.ReceiptHandle' \
  evidence/content-fault-receive.json |
while IFS= read -r receipt; do

  aws sqs delete-message \
    --queue-url "$QUEUE_URL" \
    --receipt-handle "$receipt" \
    --region "$AWS_REGION"

done
```

### Fault Finding

Two different business events can be treated as duplicates if the producer relies on different attributes while sending identical message bodies.

---

## 19. Root Cause Analysis — Content-Based Deduplication

### Primary Root Cause

The producer stored its distinguishing order identifier in message attributes instead of the body.

Content-based deduplication used only the identical message bodies to generate the deduplication IDs.

### Five Whys

**Why 1 — Why was ORD-7006 not delivered?**

SQS suppressed it as a duplicate.

**Why 2 — Why was it considered a duplicate?**

Its generated deduplication ID matched the first event.

**Why 3 — Why did the generated IDs match?**

The message bodies were identical.

**Why 4 — Why didn't different OrderId attributes prevent suppression?**

Content-based deduplication does not hash message attributes.

**Why 5 — How can it be prevented?**

Include unique operation identifiers in message bodies or supply explicit deduplication IDs.

### Root Cause Diagram

```text
ORD-7005 Event
     |
     v
Body = Payment Pending, Amount 100
     |
     v
Generated Hash = X
     |
     v
Message Delivered

ORD-7006 Event
     |
     v
Same Body
     |
     v
Generated Hash = X
     |
     v
Message Suppressed
```

---

## 20. Remediation 02 — Unique Message Bodies

### Remediation Objective

Make distinct business events distinguishable under content-based deduplication.

### Step 1 — Send ORD-7007

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-group-id "$MESSAGE_GROUP_ID" \
  --message-body '{"order_id":"ORD-7007","event":"PAYMENT_PENDING","amount":100}' \
  --region "$AWS_REGION" \
  > evidence/content-recovery-first-send.json
```

### Step 2 — Send ORD-7008

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-group-id "$MESSAGE_GROUP_ID" \
  --message-body '{"order_id":"ORD-7008","event":"PAYMENT_PENDING","amount":100}' \
  --region "$AWS_REGION" \
  > evidence/content-recovery-second-send.json
```

### Step 3 — Receive and Delete Two Messages

```bash
./receive-and-delete.sh 2 content-recovery
```

Expected:

```text
Final received count: 2
SUCCESS: expected message count received.
```

### Step 4 — Verify Orders

```bash
jq -s -e '
  [.[] | .Body | fromjson | .order_id]
  | sort == ["ORD-7007", "ORD-7008"]
' evidence/content-recovery-received.jsonl
```

Expected:

```text
true
```

### Alternative Remediation

Use explicit MessageDeduplicationId values derived from unique business-operation identifiers.

Explicit IDs override content-based generation.

### Remediation Result

Both distinct business operations become eligible for delivery.

---

## 21. Verify FIFO Message Ordering

### Objective

Demonstrate that messages sent to the same MessageGroupId preserve their sending order.

### Step 1 — Send Three Ordered Messages

```bash
for order in 7009 7010 7011; do

  aws sqs send-message \
    --queue-url "$QUEUE_URL" \
    --message-group-id "customer-ordering-test" \
    --message-deduplication-id "ORDER-$order" \
    --message-body \
      "{\"order_id\":\"ORD-$order\",\"status\":\"PENDING\"}" \
    --region "$AWS_REGION" \
    > "evidence/ordering-send-$order.json"

done
```

### Step 2 — Receive and Delete Messages

```bash
./receive-and-delete.sh 3 ordering
```

Expected:

```text
Final received count: 3
SUCCESS: expected message count received.
```

### Step 3 — Inspect Order IDs

```bash
jq -r '
  .Body
  | fromjson
  | .order_id
' evidence/ordering-received.jsonl
```

Expected:

```text
ORD-7009
ORD-7010
ORD-7011
```

### Step 4 — Verify Order

```bash
jq -s -e '
  [.[] | .Body | fromjson | .order_id]
  == ["ORD-7009", "ORD-7010", "ORD-7011"]
' evidence/ordering-received.jsonl
```

Expected:

```text
true
```

### Step 5 — Inspect Message Groups

```bash
jq -r '
  .MessageGroupId
' evidence/ordering-received.jsonl
```

Expected:

```text
customer-ordering-test
customer-ordering-test
customer-ordering-test
```

### Verification Finding

Messages belonging to the same FIFO message group were received in their sending order.

---

## 22. Production Troubleshooting Decision Tree

```text
FIFO Message Missing
        |
        v
Verify AWS Account and Region
        |
        v
Verify Queue URL
        |
        v
Verify FIFO Configuration
        |
        v
Verify SendMessage Response
        |
        v
Inspect MessageGroupId
        |
        v
Inspect MessageDeduplicationId
        |
        +----------------------+
        |                      |
        v                      v
Explicit ID Used       Content-Based Enabled
        |                      |
        v                      v
Check ID Reuse          Compare Message Bodies
        |                      |
        v                      v
Correct Business       Add Distinct Business
Operation IDs          Identifiers to Body
        |                      |
        +-----------+----------+
                    |
                    v
            Retest SendMessage
                    |
                    v
           Verify Consumer Delivery
                    |
                    v
              DeleteMessage
                    |
                    v
                 Resolved
```

### Additional Production Checks

If the deduplication configuration is correct, investigate:

- Message-group blocking caused by in-flight messages.
- Consumer visibility timeouts.
- Incorrect queue URLs.
- Missing IAM permissions.
- Application-side filtering.
- Consumers polling different queues.
- Message retention expiration.
- Unexpected producer retries.

Not every missing FIFO message is caused by deduplication.

---

## 23. CloudWatch Investigation

Amazon SQS publishes queue metrics under the `AWS/SQS` namespace.

### Relevant Metrics

| Metric | Purpose |
|---|---|
| NumberOfMessagesSent | Successful message sends counted by SQS |
| NumberOfMessagesReceived | Messages returned by receive operations |
| NumberOfMessagesDeleted | Message deletion activity |
| ApproximateNumberOfMessagesVisible | Available messages |
| ApproximateNumberOfMessagesNotVisible | In-flight messages |
| NumberOfEmptyReceives | Empty receive operations |

### Step 1 — Configure Monitoring Window

```bash
export START_TIME=$(date -u -d '30 minutes ago' \
  '+%Y-%m-%dT%H:%M:%SZ')

export END_TIME=$(date -u \
  '+%Y-%m-%dT%H:%M:%SZ')
```

### Step 2 — Query Message Sends

```bash
aws cloudwatch get-metric-statistics \
  --namespace AWS/SQS \
  --metric-name NumberOfMessagesSent \
  --dimensions Name=QueueName,Value="$QUEUE_NAME" \
  --start-time "$START_TIME" \
  --end-time "$END_TIME" \
  --period 60 \
  --statistics Sum \
  --region "$AWS_REGION" \
  > evidence/messages-sent-cloudwatch.json
```

### Step 3 — Query Message Receives

```bash
aws cloudwatch get-metric-statistics \
  --namespace AWS/SQS \
  --metric-name NumberOfMessagesReceived \
  --dimensions Name=QueueName,Value="$QUEUE_NAME" \
  --start-time "$START_TIME" \
  --end-time "$END_TIME" \
  --period 60 \
  --statistics Sum \
  --region "$AWS_REGION" \
  > evidence/messages-received-cloudwatch.json
```

### Step 4 — Inspect Results

```bash
jq . evidence/messages-sent-cloudwatch.json

jq . evidence/messages-received-cloudwatch.json
```

### Monitoring Interpretation

CloudWatch metrics may appear with a delay and do not provide a complete business-level audit of suppressed sends.

In particular, NumberOfMessagesSent is not a reliable count of successful SendMessage API responses that include deduplicated requests.

For this lab, use producer send evidence, deduplication identifiers, and actual consumer message bodies as the primary investigation evidence.

### Production Recommendation

Track application-level events such as:

- Orders submitted.
- Distinct order IDs sent.
- Orders received.
- Orders successfully processed.
- Orders missing expected completion events.

These measurements can expose logical message suppression that ordinary queue metrics may not reveal.

---

## 24. Cloud Security Engineering Considerations

### Data Integrity

Incorrect deduplication can suppress legitimate business operations without an API error.

### IAM Least Privilege

Producers should receive appropriate permissions such as:

```text
sqs:SendMessage
```

Consumers should receive only the permissions needed to receive, process, and delete messages.

### Configuration Security

Restrict who can change queue attributes and deduplication settings.

### Business Identifiers

Use stable, non-sensitive business-operation identifiers for deduplication where possible.

### Application Idempotency

FIFO deduplication does not replace durable application-level idempotency.

### Retry Safety

A retry within the deduplication window is different from a retry after the window expires.

The application should account for both.

### Monitoring

Acknowledge that SQS API success does not necessarily mean a new business event was made available for processing.

### Security Principle

**Reliable FIFO messaging requires correct deduplication keys, message-group design, appropriate permissions, and application-level verification of business outcomes.**

---

## 25. Production Prevention and Best Practices

### Deduplication ID Strategy

Use the same deduplication ID for retries of the same logical operation.

Use distinct IDs for different business operations.

### Content-Based Deduplication

Use content-based deduplication only when the message body provides a reliable basis for distinguishing logical events.

### Message Group Design

Choose MessageGroupId values according to ordering requirements.

Avoid forcing unrelated workloads into one group unnecessarily.

### End-to-End Testing

Verify that a successful send results in the expected consumer processing outcome.

### Application Logging

Record safe, non-sensitive deduplication identifiers and business operation IDs.

### Idempotency

Implement durable duplicate protection when repeating business operations could be harmful.

### Monitoring

Track both messaging activity and application-level business completion.

### Change Management

Review producer changes that affect MessageGroupId, MessageDeduplicationId, or message-body structure.

---

## 26. Cost Management

### Potential AWS Charges

| Component | Cost Consideration |
|---|---|
| SQS FIFO Queue | Request usage |
| SendMessage | API request usage |
| ReceiveMessage | API request usage |
| DeleteMessage | API request usage |
| CloudWatch | Applicable monitoring charges |
| AWS CLI | No separate CLI fee |

### Cost Risks

Incorrect producer retries can increase request volume without delivering additional messages.

Unexpectedly broad message groups can also constrain processing concurrency and indirectly affect application costs.

### Lab Cost Controls

- Create one temporary FIFO queue.
- Send only fabricated messages.
- Keep polling loops bounded.
- Avoid excessive retries.
- Do not create EC2 or Lambda resources.
- Delete the queue after completion.

Actual charges depend on AWS pricing and account usage.

---

## 27. Save Environment and Cleanup

### Step 1 — Save Resource Variables

```bash
cat > lab07-resources.env <<EOF
export AWS_REGION="$AWS_REGION"
export AWS_DEFAULT_REGION="$AWS_REGION"
export ACCOUNT_ID="$ACCOUNT_ID"
export QUEUE_NAME="$QUEUE_NAME"
export QUEUE_URL="$QUEUE_URL"
export QUEUE_ARN="$QUEUE_ARN"
export PROJECT_TAG="$PROJECT_TAG"
export MESSAGE_GROUP_ID="$MESSAGE_GROUP_ID"
EOF

chmod 600 lab07-resources.env
```

### Step 2 — Restore Variables

```bash
source lab07-resources.env
```

### Step 3 — Verify Queue ARN

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names QueueArn \
  --region "$AWS_REGION"
```

### Step 4 — Verify Project Tag

```bash
aws sqs list-queue-tags \
  --queue-url "$QUEUE_URL" \
  --region "$AWS_REGION"
```

Confirm:

```text
Project = SQS-Troubleshooting-Lab07
```

### Step 5 — Delete Temporary Queue

After confirming ownership:

```bash
aws sqs delete-queue \
  --queue-url "$QUEUE_URL" \
  --region "$AWS_REGION"
```

### Step 6 — Verify Deletion

```bash
aws sqs get-queue-url \
  --queue-name "$QUEUE_NAME" \
  --region "$AWS_REGION"
```

Expected after deletion propagates:

```text
QueueDoesNotExist
```

Queue deletion may take up to 60 seconds to complete.

### Cleanup Summary

| Resource | Expected Final State |
|---|---|
| SQS FIFO Queue | Deleted |
| Test Messages | Deleted with queue |
| FIFO Configuration | Deleted with queue |
| IAM Policies | Unchanged |
| Lambda Functions | None created |
| EC2 Instances | None created |
| Local Bash Scripts | Retained |
| Local Evidence | Retained privately |

---

## 28. Incident Report

### Incident Summary

| Field | Value |
|---|---|
| Incident ID | INC-SQS-007 |
| AWS Service | Amazon SQS |
| AWS Region | us-east-1 |
| Queue | sqs-lab07-orders.fifo |
| Severity | Simulated missing-business-event incident |
| Primary Symptom | Successful send but missing delivery |
| Fault 01 | Explicit ID collision |
| Fault 02 | Identical content-based hashes |
| Root Cause | Incorrect producer deduplication logic |
| Remediation 01 | Unique explicit IDs |
| Remediation 02 | Distinct bodies or explicit IDs |
| Ordering Test | ORD-7009 to ORD-7011 |
| Verification | Received message bodies and FIFO attributes |
| Status | Resolved upon successful verification |

### Simulated Incident Timeline

| Stage | Activity |
|---|---|
| Preparation | Created FIFO queue |
| Baseline | Processed ORD-7000 |
| Fault 01 | Reused deduplication ID |
| Detection | ORD-7002 suppressed |
| Investigation | Inspected producer requests |
| Remediation 01 | Used distinct IDs |
| Fault 02 | Enabled content-based deduplication |
| Detection | Identical bodies suppressed |
| Remediation 02 | Included order IDs in bodies |
| Ordering Test | Verified FIFO group order |
| Monitoring | Reviewed CloudWatch |
| Closure | Deleted temporary queue |

The timeline represents the simulated workflow, not recorded incident timestamps.

---

## 29. Interview Questions and Answers

**Q1. What is an SQS FIFO queue?**

An SQS queue designed to support ordered message delivery within message groups and FIFO send deduplication.

**Q2. What is MessageGroupId?**

An identifier that organizes messages into ordering groups.

**Q3. What is MessageDeduplicationId?**

An identifier SQS uses to recognize repeated FIFO sends during the deduplication interval.

**Q4. How long is the FIFO deduplication window?**

Five minutes.

**Q5. Can SendMessage succeed without introducing another message?**

Yes. A repeated deduplication ID can be accepted while the additional message is suppressed.

**Q6. Does deleting the original message reset the deduplication interval?**

No.

**Q7. What is content-based deduplication?**

SQS generates a deduplication ID using a SHA-256 hash of the message body.

**Q8. Are message attributes included in the generated hash?**

No.

**Q9. Can explicit deduplication IDs override content-based deduplication?**

Yes.

**Q10. Why was ORD-7002 suppressed?**

Its explicit deduplication ID matched ORD-7001 within the deduplication interval.

**Q11. Why was ORD-7006 suppressed?**

Its message body matched ORD-7005, so content-based deduplication generated the same identifier.

**Q12. What is SequenceNumber?**

A FIFO sequence identifier returned for sent messages and available in relevant message metadata.

**Q13. Why use different MessageGroupId values?**

To organize independently ordered streams of messages.

**Q14. Is FIFO ordering guaranteed across unrelated message groups?**

No global ordering guarantee exists across all independent message groups.

**Q15. Does FIFO deduplication guarantee exactly-once business processing?**

No. Applications must still handle retries, processing failures, and idempotency.

**Q16. Why might a FIFO message appear missing even with correct deduplication IDs?**

Possible causes include message-group blocking, in-flight messages, incorrect queue configuration, or consumer behavior.

**Q17. How would you troubleshoot successful sends with missing consumer messages?**

Verify queue identity, deduplication IDs, message bodies, group IDs, and actual receives.

**Q18. Why can producer-only monitoring miss this incident?**

A successful API response does not prove that a distinct business event was delivered.

**Q19. How would you prevent deduplication collisions?**

Use stable identifiers that are unique for distinct logical business operations.

**Q20. How would you explain this lab in an interview?**

I created an Amazon SQS FIFO queue and established a healthy messaging baseline using AWS CLI.

I intentionally sent two different orders using the same MessageDeduplicationId.

Both SendMessage requests succeeded, but SQS suppressed the second order during the five-minute deduplication interval.

I investigated the producer requests, deduplication IDs, message bodies, and consumer delivery results.

I corrected the configuration using distinct deduplication IDs.

Next, I enabled content-based deduplication and demonstrated that two messages with identical bodies could be treated as duplicates even when their message attributes differed.

I corrected this by including unique order identifiers in the message bodies.

Finally, I verified ordering within a message group, reviewed CloudWatch monitoring, investigated IAM security considerations, and deleted the temporary queue.

This lab demonstrated FIFO message deduplication troubleshooting, producer reliability, message-group ordering, and production incident remediation.

---

## 30. Repository Structure, Lessons Learned, and Final Outcome

### Repository Structure

```text
aws-sqs-troubleshooting-labs/
│
├── README.md
├── .gitignore
│
├── 01-queue-does-not-exist/
│   └── README.md
│
├── 02-sendmessage-access-denied/
│   └── README.md
│
├── 03-messages-not-being-received/
│   └── README.md
│
├── 04-visibility-timeout-misconfiguration/
│   └── README.md
│
├── 05-messages-processed-multiple-times/
│   ├── README.md
│   └── consumer.py
│
├── 06-dlq-not-receiving-messages/
│   ├── README.md
│   ├── simulate-failures.sh
│   └── verify-redrive.sh
│
├── 07-fifo-message-deduplication/
│   ├── README.md
│   ├── .gitignore
│   ├── receive-and-delete.sh
│   ├── lab07-resources.env
│   │
│   └── evidence/
│       ├── healthy-queue-attributes.json
│       ├── baseline-send.json
│       ├── baseline-receive.json
│       ├── fault-first-send.json
│       ├── fault-second-send.json
│       ├── fault-receive.json
│       ├── fault-queue-attributes.json
│       ├── recovery-first-send.json
│       ├── recovery-second-send.json
│       ├── recovery-receive.json
│       ├── content-based-attributes.json
│       ├── content-first-send.json
│       ├── content-second-send.json
│       ├── content-fault-receive.json
│       ├── content-recovery-first-send.json
│       ├── content-recovery-second-send.json
│       ├── content-recovery-received.jsonl
│       ├── ordering-send-7009.json
│       ├── ordering-send-7010.json
│       ├── ordering-send-7011.json
│       ├── ordering-received.jsonl
│       ├── messages-sent-cloudwatch.json
│       └── messages-received-cloudwatch.json
│
├── 08-lambda-sqs-event-source-failure/
├── 09-poison-message-investigation/
└── 10-queue-backlog-processing-delay/
```

### Recommended Public GitHub Structure

```text
07-fifo-message-deduplication/
├── README.md
├── receive-and-delete.sh
└── .gitignore
```

### Recommended `.gitignore`

```gitignore
# Evidence
evidence/

# Local AWS resources
lab07-resources.env

# Environment files
.env
.env.*

# Logs and secrets
*.log
*.pem
*.key

# Python
__pycache__/
*.pyc
.venv/
```

### Lessons Learned

This lab demonstrates how incorrect SQS FIFO deduplication strategies can suppress legitimate business events.

We created a FIFO queue and established a healthy messaging baseline.

Next, we intentionally reused the same MessageDeduplicationId for two different orders.

Both sends succeeded, but the second order was suppressed.

We investigated the requests and corrected the producer logic using distinct identifiers.

We then enabled content-based deduplication and reproduced another issue involving identical message bodies and different attributes.

We corrected the payload design by placing unique business identifiers in the message bodies.

Finally, we verified FIFO ordering, investigated CloudWatch metrics, reviewed cloud security implications, and cleaned up the AWS resources.

### Skills Demonstrated

- Amazon SQS.
- FIFO queue configuration.
- AWS CLI v2.
- WSL2 Ubuntu.
- Linux Bash.
- jq.
- MessageGroupId.
- MessageDeduplicationId.
- ContentBasedDeduplication.
- SHA-256-based deduplication.
- SequenceNumber.
- Five-minute deduplication interval.
- SendMessage troubleshooting.
- ReceiveMessage.
- DeleteMessage.
- SetQueueAttributes.
- GetQueueAttributes.
- Message ordering.
- Application idempotency.
- CloudWatch metrics.
- IAM least privilege.
- Root cause analysis.
- Production remediation.
- AWS cost management.
- Resource cleanup.

### Final Outcome

| Item | Expected Result |
|---|---|
| Incident ID | INC-SQS-007 |
| Scenario | FIFO Message Deduplication |
| AWS Region | us-east-1 |
| Queue | sqs-lab07-orders.fifo |
| Queue Type | FIFO |
| Initial Content-Based Deduplication | Disabled |
| Fault 01 | Duplicate explicit ID |
| Fault 01 Message | ORD-7002 |
| Fault 01 Result | Suppressed |
| Remediation 01 | Unique deduplication IDs |
| Recovery Messages | ORD-7003 and ORD-7004 |
| Fault 02 | Identical content-based hashes |
| Fault 02 Message | ORD-7006 |
| Fault 02 Result | Suppressed |
| Remediation 02 | Distinct message bodies |
| Recovery Messages | ORD-7007 and ORD-7008 |
| Ordering Messages | ORD-7009 to ORD-7011 |
| FIFO Ordering | Preserved within group |
| CloudWatch | Investigated |
| Security | Reviewed |
| Cleanup | Queue deleted |
| Incident Status | Resolved upon successful verification |

**Key Takeaway:** SQS FIFO deduplication improves messaging reliability when producers assign identifiers correctly. Incorrectly reused deduplication IDs or identical content-based hashes can suppress distinct business operations, even when SendMessage succeeds.

---

## Official AWS Documentation

- [Amazon SQS Developer Guide](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/welcome.html)
- [FIFO Queue Message Identifiers](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-fifo-queue-message-identifiers.html)
- [FIFO Queue Key Terms](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/FIFO-key-terms.html)
- [FIFO Queue Delivery Logic](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/FIFO-queues-understanding-logic.html)
- [FIFO Exactly-Once Processing and Deduplication](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/FIFO-queues-exactly-once-processing.html)
- [AWS CLI — CreateQueue](https://docs.aws.amazon.com/cli/latest/reference/sqs/create-queue.html)
- [AWS CLI — SendMessage](https://docs.aws.amazon.com/cli/latest/reference/sqs/send-message.html)
- [AWS CLI — ReceiveMessage](https://docs.aws.amazon.com/cli/latest/reference/sqs/receive-message.html)
- [AWS CLI — SetQueueAttributes](https://docs.aws.amazon.com/cli/latest/reference/sqs/set-queue-attributes.html)
- [SQS CloudWatch Metrics](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-available-cloudwatch-metrics.html)
- [Amazon SQS Pricing](https://aws.amazon.com/sqs/pricing/)