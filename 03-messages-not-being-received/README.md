# Lab 03 — Amazon SQS Messages Not Being Received

**Production-Style AWS Cloud Engineering & Cloud Security Engineering Troubleshooting**

## Overview

This lab demonstrates how to investigate and resolve situations where Amazon SQS messages are successfully sent but consumers cannot immediately receive them.

Amazon Simple Queue Service (SQS) is a fully managed messaging service used in asynchronous applications, microservices architectures, background processing systems, and event-driven workflows.

In production, an application may successfully call `SendMessage`, receive a valid MessageId, and still report that its consumers are not receiving messages.

This does not always mean the messages are lost or the queue is broken.

Common causes include:

- Messages hidden by an active visibility timeout.
- Messages waiting for a delivery delay to expire.
- Competing consumers receiving messages first.
- Short polling returning empty responses.
- Incorrect consumer configuration.
- Failed consumers that have not deleted messages.

In this lab, we create an SQS Standard queue named `sqs-lab03-orders` in `us-east-1`.

We establish a healthy messaging baseline, then reproduce three controlled scenarios where messages cannot immediately be received by an expected consumer.

**Fault 01:** Consumer A receives a message but does not delete it, leaving the message temporarily invisible.

**Fault 02:** A producer sends a message with a 45-second delivery delay.

**Fault 03:** Two consumers compete for messages, and Consumer A receives the available message before Consumer B.

We investigate each situation using AWS CLI, inspect queue attributes, identify the root cause, apply an appropriate remediation, and verify recovery.

Finally, we compare short and long polling, review CloudWatch metrics, analyze security risks, and delete the temporary queue.

### Troubleshooting Workflow

```text
Prepare WSL2 Ubuntu
         |
         v
Verify AWS Identity and Region
         |
         v
Create SQS Standard Queue
         |
         v
Establish Healthy Baseline
         |
         v
Send → Receive → Delete
         |
         v
Fault 01: Consumer Crash
         |
         v
Message Remains In-Flight
         |
         v
Consumer B Receives Nothing
         |
         v
Investigate Visibility Timeout
         |
         v
Release Message Visibility
         |
         v
Verify Recovery
         |
         v
Fault 02: Delivery Delay
         |
         v
Send Message With 45-Second Delay
         |
         v
ReceiveMessage Returns Empty
         |
         v
Investigate Delayed Messages
         |
         v
Wait for Delivery Eligibility
         |
         v
Receive and Delete Message
         |
         v
Fault 03: Competing Consumers
         |
         v
Consumer A Receives Message
         |
         v
Consumer B Receives Nothing
         |
         v
Investigate Consumer Behavior
         |
         v
Complete Processing
         |
         v
Verify Consumer B With New Message
         |
         v
Compare Short and Long Polling
         |
         v
Review SQS Attributes and CloudWatch
         |
         v
Root Cause and Security Review
         |
         v
Delete Temporary Queue
```

---

## 01. Incident Metadata

| Item | Configuration |
|---|---|
| Incident ID | INC-SQS-003 |
| Lab Name | Messages Not Being Received |
| Difficulty | Intermediate |
| Primary AWS Service | Amazon SQS |
| Supporting Services | IAM, STS, CloudWatch |
| AWS Region | `us-east-1` |
| Operating System | WSL2 Ubuntu |
| Tools | AWS CLI v2, Bash, jq |
| Queue Name | `sqs-lab03-orders` |
| Queue Type | Standard |
| Default Visibility Timeout | 30 seconds |
| Default Receive Wait Time | 10 seconds |
| Default Delivery Delay | 0 seconds |
| Fault 01 | Message hidden by visibility timeout |
| Fault 02 | Message delayed before delivery |
| Fault 03 | Competing consumers |
| Additional Investigation | Short polling vs. long polling |
| Primary API | `ReceiveMessage` |
| Remediation | Correct message visibility and consumer behavior |
| Verification | SendMessage, ReceiveMessage, DeleteMessage |
| Project Tag | SQS-Troubleshooting-Lab03 |
| Cleanup | Delete temporary SQS queue |

### Learning Objectives

- Understand the SQS message lifecycle.
- Identify visible, delayed, and in-flight messages.
- Investigate empty ReceiveMessage responses.
- Understand visibility timeouts.
- Understand per-message delivery delays.
- Simulate consumer failures.
- Understand competing consumers.
- Use ChangeMessageVisibility.
- Understand ApproximateReceiveCount.
- Compare short polling and long polling.
- Inspect queue attributes.
- Investigate SQS CloudWatch metrics.
- Understand receipt handles.
- Apply safe message deletion.
- Understand duplicate-processing risks.
- Perform production root cause analysis.
- Apply least-privilege IAM principles.
- Clean up AWS resources safely.

---

## 02. Production Incident Scenario

### Incident Description

An e-commerce company uses Amazon SQS to process customer orders asynchronously.

When a customer creates an order, the application sends an order message to SQS.

A background worker receives the message, processes the order, and deletes the message after successful processing.

The expected application architecture is:

```text
Customer Application
         |
         v
      Producer
         |
         v
    SendMessage
         |
         v
   Amazon SQS Queue
         |
         v
   Consumer Worker
         |
         v
   ReceiveMessage
         |
         v
    Process Order
         |
         v
    DeleteMessage
```

During an incident, the application team reports that the producer is successfully sending messages but background workers are not receiving them.

Application logs show:

```text
SendMessage successful.
MessageId returned.

ReceiveMessage returned no messages.
```

The Cloud Engineer verifies that:

- AWS credentials are valid.
- The queue exists.
- The queue URL is correct.
- The queue is in the intended Region.
- Messages have been successfully submitted.

The investigation reveals that messages may exist in the queue without being immediately visible to the polling consumer.

### Production Symptoms

- SendMessage succeeds.
- ReceiveMessage returns an empty response.
- Consumers report no available messages.
- Queue attributes may show in-flight messages.
- Queue attributes may show delayed messages.
- One consumer receives messages while another receives none.
- Messages become available after visibility or delivery timers expire.

### Business Impact

Potential business consequences include:

- Delayed customer order processing.
- Increased order-processing latency.
- Background worker inactivity.
- Delayed notifications.
- Processing retries.
- Duplicate operations if consumers are not idempotent.
- Unexpected queue backlogs.
- Reduced application reliability.

### Incident Objective

Identify why an expected consumer cannot immediately receive a message and restore correct processing without introducing unnecessary duplicate-processing risk.

---

## 03. AWS Architecture

### Healthy Architecture

```text
               Order Application
                       |
                       v
                  SendMessage
                       |
                       v
                   Amazon SQS
                       |
                       v
                 Visible Message
                       |
                       v
                Consumer Worker
                       |
                       v
                 ReceiveMessage
                       |
                       v
                 Process Message
                       |
                       v
                 DeleteMessage
                       |
                       v
                 Message Removed
```

### Broken Architecture — Visibility Timeout

```text
                   Amazon SQS
                       |
                       v
                  Message Visible
                       |
                       v
                   Consumer A
                       |
                       v
                  ReceiveMessage
                       |
                       v
                Message In-Flight
                       |
                       v
             Visibility Timeout Active
                       |
                       v
                   Consumer B
                       |
                       v
                 Empty Response
```

### Broken Architecture — Delivery Delay

```text
                   Producer
                      |
                      v
           SendMessage DelaySeconds=45
                      |
                      v
                  Amazon SQS
                      |
                      v
                 Delayed Message
                      |
                      v
                 Consumer Polls
                      |
                      v
                 Empty Response
                      |
                      v
                Delay Expires
                      |
                      v
                Message Visible
```

### Recovered Architecture

```text
                  Amazon SQS
                      |
                      v
              Message Becomes Visible
                      |
                      v
                Long Polling Consumer
                      |
                      v
                 ReceiveMessage
                      |
                      v
                Process Message
                      |
                      v
                 DeleteMessage
                      |
                      v
                 Processing Complete
```

### AWS Components

| Component | Purpose |
|---|---|
| SQS Standard Queue | Stores order messages |
| SendMessage | Publishes messages |
| ReceiveMessage | Retrieves available messages |
| DeleteMessage | Deletes successfully processed messages |
| ChangeMessageVisibility | Changes visibility for an in-flight message |
| GetQueueAttributes | Inspects queue configuration and approximate counts |
| AWS STS | Verifies caller identity |
| IAM | Controls queue access |
| CloudWatch | Monitors queue activity |
| AWS CLI | Executes incident investigation |
| Bash | Automates CLI operations |
| jq | Inspects and validates JSON |

---

## 04. Understanding the SQS Message Lifecycle

SQS messages move through different states.

```text
Producer Sends Message
          |
          v
   Delivery Delay?
     /         \
    Yes         No
     |           |
     v           |
   Delayed       |
     |           |
     v           |
 Delay Expires   |
     |           |
     +-----+-----+
           |
           v
       Visible
           |
           v
    ReceiveMessage
           |
           v
       In-Flight
           |
      +----+----+
      |         |
      v         v
Processing   Processing
Success      Not Completed
      |         |
      v         v
DeleteMessage  Visibility Timeout
      |           Expires
      v             |
    Removed         v
                   Visible Again
```

### Message States

| State | Meaning | Available to Receive? |
|---|---|---|
| Visible | Message is ready for consumers | Yes |
| In-flight | Message received but not deleted | Normally no during visibility timeout |
| Delayed | Message is waiting for delivery eligibility | No |
| Deleted | Message removed from the queue | No |

### Important Concept

A successful SendMessage confirms that SQS accepted the message.

It does not guarantee that a particular consumer can immediately receive it.

---

## 05. Understanding Visibility Timeout

Visibility timeout is the period during which a received message is temporarily hidden from other consumers.

### Example

```text
10:00:00 — Message received by Consumer A
10:00:01 — Visibility timeout active
10:00:05 — Consumer B polls
10:00:05 — Consumer B receives nothing
10:00:30 — Visibility timeout expires
10:00:31 — Message may be received again
```

The timestamps are illustrative and assume a 30-second visibility timeout.

### Why Visibility Timeout Exists

Visibility timeout prevents multiple consumers from normally receiving the same message while one consumer is processing it.

### Common Problems

- Processing takes longer than visibility timeout.
- Consumer crashes before deletion.
- Visibility timeout is too long.
- Consumer receives a message but never deletes it.
- Application incorrectly assumes an in-flight message has disappeared.

### Important Production Consideration

A message becoming visible again does not mean the original consumer has stopped processing it.

Therefore, consumers should implement idempotent processing.

---

## 06. Understanding Delayed Messages

An SQS message can be delayed before becoming available for consumers.

### Queue-Level Delay

The queue attribute:

```text
DelaySeconds
```

configures the default delay for newly sent messages.

### Per-Message Delay

A producer can specify:

```bash
--delay-seconds 45
```

for an individual Standard queue message.

### Example

```text
Message Sent
     |
     v
DelaySeconds = 45
     |
     v
Message Delayed
     |
     v
Consumer Polls
     |
     v
No Message
     |
     v
45 Seconds Elapse
     |
     v
Message Visible
```

### Important Distinction

Delivery delay and visibility timeout are different.

| Feature | Delivery Delay | Visibility Timeout |
|---|---|---|
| When it applies | Before first delivery eligibility | After a receive |
| Purpose | Delay processing availability | Temporarily hide in-flight messages |
| Related API | SendMessage | ReceiveMessage / ChangeMessageVisibility |
| Typical investigation | Delayed message counts | In-flight message counts |

---

## 07. Understanding Competing Consumers

A competing-consumer architecture uses multiple workers polling the same SQS queue.

### Example

```text
             Amazon SQS
                  |
             +----+----+
             |         |
             v         v
         Consumer A  Consumer B
             |         |
             v         v
          Receives    Empty Poll
          Message
             |
             v
          Processes
```

If Consumer A receives an available message first, Consumer B normally cannot receive that same message while it remains invisible.

### Production Benefits

- Horizontal scaling.
- Improved throughput.
- Work distribution.
- Independent consumer workers.

### Production Risks

- Duplicate processing.
- Consumer crashes.
- Long visibility timeouts.
- Messages remaining in-flight.
- Unexpected message ownership assumptions.

### Key Lesson

One consumer receiving no messages does not necessarily indicate that the consumer is broken.

Another consumer may already hold the available messages.

---

## 08. Prerequisites and Safety

### Required Tools

- AWS CLI v2.
- WSL2 Ubuntu.
- Bash.
- jq.
- AWS account.
- Permissions to create and manage the dedicated SQS queue.

### Relevant IAM Actions

```text
sts:GetCallerIdentity

sqs:CreateQueue
sqs:GetQueueUrl
sqs:GetQueueAttributes
sqs:ListQueueTags
sqs:SendMessage
sqs:ReceiveMessage
sqs:ChangeMessageVisibility
sqs:DeleteMessage
sqs:DeleteQueue

cloudwatch:GetMetricStatistics
```

These are relevant IAM actions, not a complete deployable IAM policy.

### Safety Rules

- Use the dedicated Lab 03 queue.
- Do not modify production queues.
- Verify AWS account and Region.
- Use fabricated customer order data.
- Never release visibility on a message still legitimately processing.
- Use current receipt handles for message deletion.
- Keep polling loops bounded.
- Confirm the lab tag before deleting resources.
- Preserve local evidence without exposing sensitive data.

### Lab Resource Tag

```text
Project = SQS-Troubleshooting-Lab03
```

---

## 09. Prepare WSL2 Ubuntu

### Step 1 — Create Lab Directory

```bash
cd ~/aws-sqs-troubleshooting-labs

mkdir -p 03-messages-not-being-received

cd 03-messages-not-being-received
```

### Step 2 — Verify AWS CLI

```bash
aws --version
```

### Step 3 — Verify jq

```bash
jq --version
```

If missing:

```bash
sudo apt update
sudo apt install -y jq
```

### Step 4 — Verify Authentication

```bash
aws sts get-caller-identity
```

### Step 5 — Configure Environment Variables

```bash
export AWS_REGION="us-east-1"
export AWS_DEFAULT_REGION="$AWS_REGION"
export AWS_PAGER=""

export ACCOUNT_ID=$(aws sts get-caller-identity \
  --query Account \
  --output text)

export QUEUE_NAME="sqs-lab03-orders"

export PROJECT_TAG="SQS-Troubleshooting-Lab03"

export QUEUE_ARN="arn:aws:sqs:${AWS_REGION}:${ACCOUNT_ID}:${QUEUE_NAME}"
```

### Step 6 — Verify Configuration

```bash
echo "$ACCOUNT_ID"
echo "$AWS_REGION"
echo "$QUEUE_NAME"
echo "$QUEUE_ARN"
```

### Step 7 — Create Evidence Directory

```bash
mkdir -p evidence
```

### Step 8 — Create `.gitignore`

```bash
cat > .gitignore <<'EOF'
evidence/
lab03-resources.env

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

### Step 1 — Identify Caller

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

### Step 4 — Search Matching Queues

```bash
aws sqs list-queues \
  --queue-name-prefix "$QUEUE_NAME" \
  --region "$AWS_REGION"
```

If the queue already exists, confirm that it belongs to this disposable lab before continuing.

---

## 11. Create the SQS Standard Queue

### Step 1 — Create Queue

```bash
aws sqs create-queue \
  --queue-name "$QUEUE_NAME" \
  --attributes \
    VisibilityTimeout=30,ReceiveMessageWaitTimeSeconds=10,DelaySeconds=0 \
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
https://sqs.us-east-1.amazonaws.com/ACCOUNT_ID/sqs-lab03-orders
```

### Step 4 — Inspect Attributes

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names All \
  --region "$AWS_REGION"
```

### Step 5 — Verify Important Settings

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names \
    VisibilityTimeout \
    ReceiveMessageWaitTimeSeconds \
    DelaySeconds \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesNotVisible \
    ApproximateNumberOfMessagesDelayed \
  --region "$AWS_REGION"
```

Expected configuration:

```text
VisibilityTimeout = 30
ReceiveMessageWaitTimeSeconds = 10
DelaySeconds = 0
```

### Step 6 — Verify Resource Tag

```bash
aws sqs list-queue-tags \
  --queue-url "$QUEUE_URL" \
  --region "$AWS_REGION"
```

Expected:

```text
Project = SQS-Troubleshooting-Lab03
```

### Step 7 — Save Baseline Evidence

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names All \
  --region "$AWS_REGION" \
  > evidence/healthy-queue-attributes.json
```

---

## 12. Establish Healthy Messaging Baseline

### Step 1 — Send Order ORD-3001

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-3001","status":"PENDING"}' \
  --region "$AWS_REGION" \
  > evidence/baseline-send.json
```

### Step 2 — Inspect SendMessage Response

```bash
jq . evidence/baseline-send.json
```

Expected: a MessageId and MD5OfMessageBody.

### Step 3 — Receive Message

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 1 \
  --wait-time-seconds 10 \
  --message-system-attribute-names All \
  --region "$AWS_REGION" \
  > evidence/baseline-receive.json
```

### Step 4 — Verify the Order

```bash
jq -e '
  .Messages[0].Body
  | fromjson
  | .order_id == "ORD-3001"
' evidence/baseline-receive.json
```

Expected:

```text
true
```

### Step 5 — Extract Receipt Handle

```bash
export BASELINE_RECEIPT=$(jq -r \
  '.Messages[0].ReceiptHandle // empty' \
  evidence/baseline-receive.json)
```

### Step 6 — Delete Processed Message

```bash
aws sqs delete-message \
  --queue-url "$QUEUE_URL" \
  --receipt-handle "$BASELINE_RECEIPT" \
  --region "$AWS_REGION"
```

### Baseline Finding

| Operation | Expected |
|---|---|
| SendMessage | Successful |
| ReceiveMessage | Successful |
| Order ID | ORD-3001 |
| Receipt Handle | Available |
| DeleteMessage | Successful |

The healthy messaging lifecycle is established.

---

## 13. Fault Injection 01 — Message Hidden by Visibility Timeout

### Production Fault

Consumer A receives a message but crashes before deleting it.

The message remains temporarily invisible.

### Step 1 — Send ORD-3002

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-3002","status":"PROCESSING"}' \
  --region "$AWS_REGION" \
  > evidence/visibility-send.json
```

### Step 2 — Consumer A Receives Message

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 1 \
  --wait-time-seconds 10 \
  --visibility-timeout 120 \
  --message-system-attribute-names All \
  --region "$AWS_REGION" \
  > evidence/consumer-a-receive.json
```

### Step 3 — Verify ORD-3002

```bash
jq -e '
  .Messages[0].Body
  | fromjson
  | .order_id == "ORD-3002"
' evidence/consumer-a-receive.json
```

Expected:

```text
true
```

### Step 4 — Simulate Consumer Failure

Do not call DeleteMessage.

The message remains in-flight until its visibility timeout expires or is changed.

### Step 5 — Consumer B Attempts ReceiveMessage

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 1 \
  --wait-time-seconds 5 \
  --region "$AWS_REGION" \
  > evidence/consumer-b-empty.json
```

### Step 6 — Inspect Consumer B Response

```bash
jq . evidence/consumer-b-empty.json
```

Expected while ORD-3002 remains invisible: no returned Messages.

### Step 7 — Inspect Queue State

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesNotVisible \
    ApproximateNumberOfMessagesDelayed \
  --region "$AWS_REGION" \
  > evidence/visibility-fault-attributes.json
```

### Step 8 — Review Attributes

```bash
jq . evidence/visibility-fault-attributes.json
```

Conceptual expected values:

```text
Visible ≈ 0
NotVisible ≈ 1
Delayed ≈ 0
```

These values are approximate and may not update immediately.

### Fault Conclusion

Consumer B cannot normally receive ORD-3002 while the message remains invisible after Consumer A's receive operation.

---

## 14. Remediation 01 — Restore Message Visibility

### Remediation Objective

Make ORD-3002 eligible for another receive after verifying that the original consumer is no longer processing it.

### Step 1 — Retrieve Consumer A Receipt Handle

```bash
export RECEIPT_A=$(jq -r \
  '.Messages[0].ReceiptHandle // empty' \
  evidence/consumer-a-receive.json)

test -n "$RECEIPT_A" \
  && echo "Receipt handle found"
```

### Step 2 — Set Visibility Timeout to Zero

```bash
aws sqs change-message-visibility \
  --queue-url "$QUEUE_URL" \
  --receipt-handle "$RECEIPT_A" \
  --visibility-timeout 0 \
  --region "$AWS_REGION"
```

This makes the message available again if the receipt handle remains valid.

If the original 120-second visibility timeout has already expired, the old receipt handle may no longer be valid; receive the message again instead.

### Step 3 — Consumer B Receives Message

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 1 \
  --wait-time-seconds 10 \
  --message-system-attribute-names All \
  --region "$AWS_REGION" \
  > evidence/visibility-recovered.json
```

### Step 4 — Verify ORD-3002

```bash
jq -e '
  .Messages[0].Body
  | fromjson
  | .order_id == "ORD-3002"
' evidence/visibility-recovered.json
```

Expected:

```text
true
```

### Step 5 — Inspect Receive Count

```bash
jq -r \
  '.Messages[0].Attributes.ApproximateReceiveCount' \
  evidence/visibility-recovered.json
```

Expected in this isolated scenario: approximately 2.

### Step 6 — Extract Current Receipt Handle

```bash
export RECEIPT_B=$(jq -r \
  '.Messages[0].ReceiptHandle // empty' \
  evidence/visibility-recovered.json)
```

### Step 7 — Delete Message

```bash
aws sqs delete-message \
  --queue-url "$QUEUE_URL" \
  --receipt-handle "$RECEIPT_B" \
  --region "$AWS_REGION"
```

### Recovery Finding

The previously invisible message can be received again and deleted after successful simulated processing.

---

## 15. Fault Injection 02 — Message Delivery Delay

### Production Fault

A producer submits a message with a delivery delay.

The consumer polls before the message becomes eligible for delivery.

### Step 1 — Send Delayed Order

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-3003","status":"DELAYED"}' \
  --delay-seconds 45 \
  --region "$AWS_REGION" \
  > evidence/delayed-send.json
```

### Step 2 — Verify SendMessage Succeeded

```bash
jq -e '.MessageId != null' \
  evidence/delayed-send.json
```

Expected:

```text
true
```

### Step 3 — Immediately Attempt ReceiveMessage

Run this while the delivery delay remains active:

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 1 \
  --wait-time-seconds 5 \
  --region "$AWS_REGION" \
  > evidence/delayed-empty-receive.json
```

### Step 4 — Inspect Response

```bash
jq . evidence/delayed-empty-receive.json
```

Expected: ORD-3003 is not returned before its delay expires.

### Step 5 — Inspect Queue Attributes

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names \
    DelaySeconds \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesDelayed \
  --region "$AWS_REGION" \
  > evidence/delay-attributes.json
```

### Step 6 — Review Results

```bash
jq . evidence/delay-attributes.json
```

Expected conceptual state:

```text
Queue DelaySeconds = 0
Delayed Messages ≈ 1
Visible Messages ≈ 0
```

### Root Cause

The delay was specified on the individual message.

The queue's default DelaySeconds remains zero.

The message is stored but is not eligible for delivery until its 45-second delay has elapsed.

---

## 16. Remediation 02 — Receive the Message After Delay

### Remediation Objective

Wait for the existing delayed message to become available.

### Step 1 — Poll With Bounded Attempts

```bash
for attempt in {1..12}; do

  aws sqs receive-message \
    --queue-url "$QUEUE_URL" \
    --max-number-of-messages 1 \
    --wait-time-seconds 10 \
    --message-system-attribute-names All \
    --region "$AWS_REGION" \
    > evidence/delayed-recovery.json

  COUNT=$(jq -r \
    '(.Messages // [] | length)' \
    evidence/delayed-recovery.json)

  if [[ "$COUNT" -gt 0 ]]; then
    echo "Message received on attempt $attempt"
    break
  fi

  echo "No available message on attempt $attempt"

done
```

### Step 2 — Verify ORD-3003

```bash
jq -e '
  .Messages[0].Body
  | fromjson
  | .order_id == "ORD-3003"
' evidence/delayed-recovery.json
```

Expected:

```text
true
```

### Step 3 — Extract Receipt Handle

```bash
export DELAYED_RECEIPT=$(jq -r \
  '.Messages[0].ReceiptHandle // empty' \
  evidence/delayed-recovery.json)
```

### Step 4 — Delete Message

```bash
aws sqs delete-message \
  --queue-url "$QUEUE_URL" \
  --receipt-handle "$DELAYED_RECEIPT" \
  --region "$AWS_REGION"
```

### Recovery Finding

The delayed message becomes available after the configured delivery timer expires.

### Production Lesson

Do not assume that changing the queue's default delivery delay will immediately release an already-delayed message.

Investigate the original SendMessage configuration and the intended application behavior.

---

## 17. Fault Injection 03 — Competing Consumers

### Production Fault

Two consumers poll the same queue.

Consumer A receives the available message first.

Consumer B receives no message while it remains in-flight.

### Step 1 — Send ORD-3004

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-3004","status":"NEW"}' \
  --region "$AWS_REGION" \
  > evidence/competing-send.json
```

### Step 2 — Consumer A Receives It

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 1 \
  --wait-time-seconds 10 \
  --visibility-timeout 90 \
  --message-system-attribute-names All \
  --region "$AWS_REGION" \
  > evidence/competing-consumer-a.json
```

### Step 3 — Verify ORD-3004

```bash
jq -e '
  .Messages[0].Body
  | fromjson
  | .order_id == "ORD-3004"
' evidence/competing-consumer-a.json
```

Expected:

```text
true
```

### Step 4 — Consumer B Polls

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 1 \
  --wait-time-seconds 5 \
  --region "$AWS_REGION" \
  > evidence/competing-consumer-b.json
```

### Step 5 — Inspect Response

```bash
jq . evidence/competing-consumer-b.json
```

Expected: ORD-3004 is not returned while Consumer A holds it in-flight.

### Root Cause

Consumer A received the message first.

Consumer B does not have exclusive ownership of the queue and cannot assume that every sent message will be delivered to it.

---

## 18. Remediation 03 — Complete Consumer Processing

### Step 1 — Extract Consumer A Receipt Handle

```bash
export COMPETING_RECEIPT=$(jq -r \
  '.Messages[0].ReceiptHandle // empty' \
  evidence/competing-consumer-a.json)
```

### Step 2 — Delete ORD-3004

```bash
aws sqs delete-message \
  --queue-url "$QUEUE_URL" \
  --receipt-handle "$COMPETING_RECEIPT" \
  --region "$AWS_REGION"
```

Use the current receipt handle. If its visibility timeout has expired and the message was received again, obtain the latest handle before deleting.

### Step 3 — Send New Order ORD-3005

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-3005","status":"READY"}' \
  --region "$AWS_REGION"
```

### Step 4 — Consumer B Receives New Order

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 1 \
  --wait-time-seconds 10 \
  --region "$AWS_REGION" \
  > evidence/competing-consumer-recovered.json
```

### Step 5 — Verify ORD-3005

```bash
jq -e '
  .Messages[0].Body
  | fromjson
  | .order_id == "ORD-3005"
' evidence/competing-consumer-recovered.json
```

Expected:

```text
true
```

### Step 6 — Delete New Message

```bash
export RECOVERY_RECEIPT=$(jq -r \
  '.Messages[0].ReceiptHandle // empty' \
  evidence/competing-consumer-recovered.json)

aws sqs delete-message \
  --queue-url "$QUEUE_URL" \
  --receipt-handle "$RECOVERY_RECEIPT" \
  --region "$AWS_REGION"
```

### Recovery Finding

Consumer B successfully retrieves a newly available message.

Its earlier empty receive was normal competing-consumer behavior, not proof of a consumer failure.

---

## 19. Investigate Short Polling vs. Long Polling

Amazon SQS supports short polling and long polling.

### Short Polling

Short polling uses:

```text
WaitTimeSeconds = 0
```

It samples a subset of SQS servers and returns immediately.

### Long Polling

Long polling uses:

```text
WaitTimeSeconds = 1–20
```

It waits for messages to become available or until the configured wait time expires.

### Comparison

| Feature | Short Polling | Long Polling |
|---|---|---|
| Wait Time | 0 seconds | Up to 20 seconds |
| Returns Immediately | Yes | Not necessarily |
| False Empty Responses | More likely | Reduced |
| Empty Polling Cost | Can be higher | Often lower |
| Common Production Choice | Specialized workloads | General consumer workloads |

### Step 1 — Send ORD-3006

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-3006","status":"POLLING_TEST"}' \
  --region "$AWS_REGION"
```

### Step 2 — Perform Short Poll

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 1 \
  --wait-time-seconds 0 \
  --region "$AWS_REGION" \
  > evidence/short-poll.json
```

### Step 3 — Inspect Results

```bash
jq . evidence/short-poll.json
```

Short polling may return the message or an empty response.

### Step 4 — Delete If Received

```bash
SHORT_RECEIPT=$(jq -r \
  '.Messages[0].ReceiptHandle // empty' \
  evidence/short-poll.json)

if [[ -n "$SHORT_RECEIPT" ]]; then

  aws sqs delete-message \
    --queue-url "$QUEUE_URL" \
    --receipt-handle "$SHORT_RECEIPT" \
    --region "$AWS_REGION"

fi
```

### Step 5 — Send ORD-3007

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-3007","status":"LONG_POLL"}' \
  --region "$AWS_REGION"
```

### Step 6 — Perform Long Poll

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 10 \
  --wait-time-seconds 20 \
  --region "$AWS_REGION" \
  > evidence/long-poll.json
```

### Step 7 — Inspect Results

```bash
jq . evidence/long-poll.json
```

Depending on which messages were received earlier, the response may contain ORD-3006, ORD-3007, or both.

### Step 8 — Delete Received Messages

```bash
jq -r '.Messages[]?.ReceiptHandle' \
  evidence/long-poll.json |
while IFS= read -r receipt; do

  aws sqs delete-message \
    --queue-url "$QUEUE_URL" \
    --receipt-handle "$receipt" \
    --region "$AWS_REGION"

done
```

### Production Lesson

An empty ReceiveMessage response does not automatically prove the queue is empty.

Use long polling and investigate visibility, delays, and other consumers.

---

## 20. Investigate Queue Attributes

### Step 1 — Retrieve Operational Attributes

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names \
    QueueArn \
    VisibilityTimeout \
    DelaySeconds \
    ReceiveMessageWaitTimeSeconds \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesNotVisible \
    ApproximateNumberOfMessagesDelayed \
  --region "$AWS_REGION" \
  > evidence/final-queue-attributes.json
```

### Step 2 — Inspect

```bash
jq . evidence/final-queue-attributes.json
```

### Diagnostic Interpretation

| Observation | Possible Explanation |
|---|---|
| Visible messages present | Messages may be ready for delivery |
| NotVisible messages present | Messages are in-flight |
| Delayed messages present | Delivery timers are active |
| High in-flight count | Active or stalled consumers |
| Zero visible messages | No currently visible messages reported |
| Repeated empty receives | Queue state, polling mode, or consumer issue |

### Important Limitation

SQS queue counts are approximate.

Do not use a single GetQueueAttributes response as definitive evidence of the exact number of messages.

---

## 21. CloudWatch Investigation

Amazon SQS publishes operational metrics under the `AWS/SQS` namespace.

### Important Metrics

| Metric | Purpose |
|---|---|
| ApproximateNumberOfMessagesVisible | Available backlog |
| ApproximateNumberOfMessagesNotVisible | In-flight messages |
| ApproximateNumberOfMessagesDelayed | Delayed messages |
| NumberOfMessagesSent | Producer activity |
| NumberOfMessagesReceived | Consumer receive activity |
| NumberOfEmptyReceives | Empty receive operations |
| ApproximateAgeOfOldestMessage | Age of oldest eligible message under metric rules |

### Step 1 — Configure Monitoring Window

```bash
export START_TIME=$(date -u -d '30 minutes ago' \
  '+%Y-%m-%dT%H:%M:%SZ')

export END_TIME=$(date -u \
  '+%Y-%m-%dT%H:%M:%SZ')
```

### Step 2 — Check In-Flight Messages

```bash
aws cloudwatch get-metric-statistics \
  --namespace AWS/SQS \
  --metric-name ApproximateNumberOfMessagesNotVisible \
  --dimensions Name=QueueName,Value="$QUEUE_NAME" \
  --start-time "$START_TIME" \
  --end-time "$END_TIME" \
  --period 60 \
  --statistics Average Maximum \
  --region "$AWS_REGION"
```

### Step 3 — Check Delayed Messages

```bash
aws cloudwatch get-metric-statistics \
  --namespace AWS/SQS \
  --metric-name ApproximateNumberOfMessagesDelayed \
  --dimensions Name=QueueName,Value="$QUEUE_NAME" \
  --start-time "$START_TIME" \
  --end-time "$END_TIME" \
  --period 60 \
  --statistics Average Maximum \
  --region "$AWS_REGION"
```

### Step 4 — Check Empty Receives

```bash
aws cloudwatch get-metric-statistics \
  --namespace AWS/SQS \
  --metric-name NumberOfEmptyReceives \
  --dimensions Name=QueueName,Value="$QUEUE_NAME" \
  --start-time "$START_TIME" \
  --end-time "$END_TIME" \
  --period 60 \
  --statistics Sum \
  --region "$AWS_REGION"
```

### Step 5 — Save Evidence

```bash
aws cloudwatch get-metric-statistics \
  --namespace AWS/SQS \
  --metric-name NumberOfEmptyReceives \
  --dimensions Name=QueueName,Value="$QUEUE_NAME" \
  --start-time "$START_TIME" \
  --end-time "$END_TIME" \
  --period 60 \
  --statistics Sum \
  --region "$AWS_REGION" \
  > evidence/empty-receives-metric.json
```

### Monitoring Interpretation

CloudWatch datapoints may not be available immediately.

Successful API responses and saved CLI evidence provide direct information about the lab behavior.

### Production Insight

Monitoring all three message-count states together gives a more useful picture than tracking visible messages alone.

---

## 22. Root Cause Analysis

### Fault Comparison

| Scenario | Root Cause | Remediation |
|---|---|---|
| ORD-3002 invisible to Consumer B | Consumer A received the message and did not delete it | Release visibility when safe, retry, delete |
| ORD-3003 not immediately received | Per-message 45-second delivery delay | Wait for eligibility, receive, delete |
| ORD-3004 unavailable to Consumer B | Competing Consumer A received it first | Allow correct processing, verify B with new message |
| Short polling returns empty | Polling a subset of SQS servers | Prefer long polling |

### Five Whys — Visibility Scenario

**Why 1 — Why did Consumer B receive no messages?**

The message was temporarily invisible.

**Why 2 — Why was it invisible?**

Consumer A had already received it.

**Why 3 — Why had the message not been deleted?**

Consumer A simulated a crash before successful processing and deletion.

**Why 4 — Why did the message remain unavailable?**

Its visibility timeout was still active.

**Why 5 — How can this be prevented?**

Use appropriate visibility timeouts, reliable consumer logic, correct deletion behavior, idempotency, and operational monitoring.

### Root Cause Diagram

```text
Producer Sends Message
         |
         v
     Amazon SQS
         |
         v
Consumer A Receives
         |
         v
Message Becomes In-Flight
         |
         v
Consumer A Fails
         |
         v
Message Not Deleted
         |
         v
Visibility Timeout Active
         |
         v
Consumer B Polls
         |
         v
No Messages Returned
```

### Root Cause Conclusion

The simulated incidents resulted from normal SQS message-state behavior and consumer interaction, not a confirmed SQS service outage.

---

## 23. Production Troubleshooting Decision Tree

```text
Messages Not Being Received
            |
            v
Verify AWS Account and Region
            |
            v
Verify Queue URL and Permissions
            |
            v
Verify SendMessage Succeeded
            |
            v
Inspect Queue Attributes
            |
      +-----+-----+
      |           |
      v           v
Delayed > 0   NotVisible > 0
      |           |
      v           v
Inspect        Inspect Active
Delivery       Consumers and
Timers         Visibility
      |           |
      v           v
Allow Delay    Determine Whether
to Expire      Processing Continues
      |           |
      +-----+-----+
            |
            v
Try Long Polling
            |
            v
Receive Test Message
            |
            v
Process and Delete
            |
            v
Verify Recovery
```

### Additional Investigations

If the message states do not explain the issue:

- Check producer and consumer queue URLs.
- Verify AWS Region and account.
- Check IAM permissions.
- Review consumer application logs.
- Check queue resource policies.
- Investigate KMS permissions for encrypted queues.
- Review delivery delays.
- Investigate consumer crashes and retries.

---

## 24. Cloud Security Engineering Considerations

### Least-Privilege IAM

Consumers should have only the permissions needed for message processing.

Relevant actions may include:

```text
sqs:ReceiveMessage
sqs:DeleteMessage
sqs:ChangeMessageVisibility
sqs:GetQueueAttributes
```

### Unauthorized or Unexpected Consumers

A consumer with queue access may receive messages intended for the processing workload.

Unexpected receive behavior should prompt an investigation of active consumers and access permissions.

### Message Data Protection

Avoid exposing sensitive message bodies in logs or public GitHub evidence.

### Secure Consumer Logic

Consumers must not assume that receiving a message means it will never be delivered again.

### Idempotency

Standard queues provide at-least-once delivery.

Applications should safely handle repeated message processing.

### Visibility Controls

Setting visibility to zero can make a message immediately eligible for another consumer.

Only do this when it is safe to retry processing.

### Monitoring

Unexpected increases in empty receives, in-flight messages, or delayed messages may indicate configuration issues, consumer failures, or unusual application activity.

### Security Principle

**Reliable cloud messaging requires correct message visibility, controlled consumer access, idempotent processing, and appropriate operational monitoring.**

---

## 25. Prevention and Operational Best Practices

### Visibility Timeout

Configure visibility timeouts based on normal and worst-case processing requirements.

For variable processing durations, use ChangeMessageVisibility when appropriate.

### Long Polling

Prefer long polling for typical consumer applications.

### Message Deletion

Delete messages only after successful processing.

### Consumer Idempotency

Ensure duplicate message deliveries do not result in duplicate business operations.

### Message Delays

Document intentional delivery delays and avoid unnecessary delay configuration.

### Monitoring

Monitor visible, in-flight, delayed, and old messages.

### Dead-Letter Queues

Use dead-letter queues to isolate messages that repeatedly fail processing.

### Application Configuration

Ensure producers and consumers use the intended queue URL and AWS Region.

### Production Principle

Do not treat every empty ReceiveMessage result as a service outage.

Investigate message eligibility and consumer behavior first.

---

## 26. Cost Management

### Potential Charges

| Component | Cost Consideration |
|---|---|
| SendMessage | SQS request usage |
| ReceiveMessage | SQS request usage |
| DeleteMessage | SQS request usage |
| ChangeMessageVisibility | SQS request usage |
| CloudWatch | Applicable monitoring charges |
| AWS CLI | No separate CLI fee |

### Lab Cost Controls

- Create one temporary queue.
- Use a small number of fabricated messages.
- Keep polling loops bounded.
- Avoid repeatedly sending unnecessary messages.
- Use long polling where appropriate.
- Do not create additional infrastructure.
- Delete the queue after completing the lab.

### Production Cost Lesson

Excessive empty polling can increase request volume.

Long polling can reduce empty responses and unnecessary polling costs.

---

## 27. Save Environment and Cleanup

### Step 1 — Save Environment Variables

```bash
cat > lab03-resources.env <<EOF
export AWS_REGION="$AWS_REGION"
export AWS_DEFAULT_REGION="$AWS_REGION"
export ACCOUNT_ID="$ACCOUNT_ID"
export QUEUE_NAME="$QUEUE_NAME"
export QUEUE_URL="$QUEUE_URL"
export QUEUE_ARN="$QUEUE_ARN"
export PROJECT_TAG="$PROJECT_TAG"
EOF

chmod 600 lab03-resources.env
```

### Step 2 — Restore Variables

```bash
source lab03-resources.env
```

### Step 3 — Verify Queue ARN

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names QueueArn \
  --region "$AWS_REGION"
```

### Step 4 — Verify Ownership Tag

```bash
aws sqs list-queue-tags \
  --queue-url "$QUEUE_URL" \
  --region "$AWS_REGION"
```

Expected:

```text
Project = SQS-Troubleshooting-Lab03
```

### Step 5 — Delete Dedicated Lab Queue

After verifying ownership:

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

SQS deletion may take up to 60 seconds to complete.

### Cleanup Summary

| Resource | Expected State |
|---|---|
| SQS Standard Queue | Deleted |
| Remaining Test Messages | Deleted with queue |
| IAM Identity Policies | Unchanged |
| IAM Roles Created | None |
| Lambda Functions | None |
| EC2 Instances | None |
| CloudWatch Alarms | None |
| Local Evidence | Retained |

---

## 28. Incident Report and Interview Preparation

### Incident Report

| Field | Value |
|---|---|
| Incident ID | INC-SQS-003 |
| Service | Amazon SQS |
| Region | us-east-1 |
| Queue | sqs-lab03-orders |
| Severity | Simulated message-processing delay |
| Primary Symptom | ReceiveMessage returns no messages |
| Fault 01 | Visibility timeout |
| Fault 02 | Delivery delay |
| Fault 03 | Competing consumers |
| Additional Topic | Polling behavior |
| Remediation | Restore correct message eligibility and processing |
| Verification | ReceiveMessage and DeleteMessage |
| Status | Resolved upon successful verification |

### Simulated Incident Timeline

| Stage | Action |
|---|---|
| Baseline | Queue created and verified |
| Healthy Test | ORD-3001 sent, received, deleted |
| Fault 01 | ORD-3002 remains in-flight |
| Remediation 01 | Visibility restored and message processed |
| Fault 02 | ORD-3003 delayed |
| Remediation 02 | Message processed after delay |
| Fault 03 | Consumer A receives ORD-3004 first |
| Remediation 03 | Consumer B verified with ORD-3005 |
| Polling Investigation | Short and long polling compared |
| Monitoring | CloudWatch metrics reviewed |
| Closure | Temporary queue deleted |

This is a scenario sequence rather than a record of actual wall-clock incident times.

### Interview Questions and Answers

**Q1. Why might SendMessage succeed while ReceiveMessage returns nothing?**

The message may be delayed, in-flight, held by another consumer, or not returned by the polling request.

**Q2. What is visibility timeout?**

The period when a received message is temporarily hidden from other consumers.

**Q3. What happens when a consumer receives but does not delete a message?**

The message can become visible again after its visibility timeout expires.

**Q4. What does ChangeMessageVisibility do?**

It changes the visibility timeout of an in-flight message.

**Q5. Why would you set visibility timeout to zero?**

To make an in-flight message eligible for another receive when it is safe to retry.

**Q6. What is a delayed message?**

A message stored in SQS but not yet eligible for delivery.

**Q7. What is the difference between delivery delay and visibility timeout?**

Delivery delay applies before a message becomes eligible for receiving. Visibility timeout applies after a consumer receives it.

**Q8. What are competing consumers?**

Multiple workers receiving from the same queue.

**Q9. Why might Consumer B receive nothing while Consumer A receives messages?**

Consumer A may have received the available messages first.

**Q10. What is short polling?**

A ReceiveMessage request with WaitTimeSeconds set to zero.

**Q11. What is long polling?**

A ReceiveMessage request that waits for messages to become available, up to 20 seconds.

**Q12. Why is long polling often preferred?**

It reduces empty responses and can improve request efficiency.

**Q13. What is ApproximateReceiveCount?**

A message system attribute indicating approximately how many times the message has been received.

**Q14. Are SQS queue counters exact?**

No. The message-count attributes are approximate.

**Q15. Does ReceiveMessage automatically delete a message?**

No.

**Q16. What is a receipt handle?**

A token returned by ReceiveMessage that is used for operations such as DeleteMessage.

**Q17. Why should SQS consumers be idempotent?**

Because duplicate delivery or reprocessing can occur, particularly with Standard queues.

**Q18. Which CloudWatch metrics help diagnose missing messages?**

ApproximateNumberOfMessagesVisible, ApproximateNumberOfMessagesNotVisible, ApproximateNumberOfMessagesDelayed, and NumberOfEmptyReceives.

**Q19. Can an empty ReceiveMessage response prove that a queue is empty?**

No. Investigate polling behavior and message state.

**Q20. How would you explain this lab in an interview?**

I created an Amazon SQS Standard queue and established a healthy messaging baseline using AWS CLI.

I then simulated three situations where a producer successfully sent messages but a consumer could not immediately receive them.

First, I simulated a crashed consumer that left a message invisible during its visibility timeout.

I investigated the in-flight state, used ChangeMessageVisibility to safely release the message, and verified that another consumer could receive and delete it.

Second, I sent an order with a delivery delay and confirmed that it was not available until the configured delay expired.

Third, I demonstrated competing-consumer behavior, where one consumer received a message and another consumer temporarily received no messages.

I also compared short polling and long polling, investigated queue attributes and CloudWatch metrics, and cleaned up the AWS resources.

This lab demonstrated SQS message lifecycle troubleshooting, consumer reliability, visibility timeout investigation, and production-style incident response.

---

## 29. Repository Structure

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
│   ├── README.md
│   ├── .gitignore
│   ├── lab03-resources.env
│   │
│   └── evidence/
│       ├── healthy-queue-attributes.json
│       ├── baseline-send.json
│       ├── baseline-receive.json
│       ├── visibility-send.json
│       ├── consumer-a-receive.json
│       ├── consumer-b-empty.json
│       ├── visibility-fault-attributes.json
│       ├── visibility-recovered.json
│       ├── delayed-send.json
│       ├── delayed-empty-receive.json
│       ├── delay-attributes.json
│       ├── delayed-recovery.json
│       ├── competing-send.json
│       ├── competing-consumer-a.json
│       ├── competing-consumer-b.json
│       ├── competing-consumer-recovered.json
│       ├── short-poll.json
│       ├── long-poll.json
│       ├── final-queue-attributes.json
│       └── empty-receives-metric.json
│
├── 04-visibility-timeout-misconfiguration/
├── 05-messages-processed-multiple-times/
├── 06-dlq-not-receiving-messages/
├── 07-fifo-message-deduplication/
├── 08-lambda-sqs-event-source-failure/
├── 09-poison-message-investigation/
└── 10-queue-backlog-processing-delay/
```

### Recommended Public GitHub Structure

```text
03-messages-not-being-received/
├── README.md
└── .gitignore
```

### File Descriptions

| File | Purpose |
|---|---|
| README.md | Complete troubleshooting documentation |
| .gitignore | Excludes evidence and local variables |
| lab03-resources.env | AWS resource configuration |
| healthy-queue-attributes.json | Queue baseline |
| baseline-send.json | Healthy producer evidence |
| baseline-receive.json | Healthy consumer evidence |
| consumer-a-receive.json | Visibility fault evidence |
| consumer-b-empty.json | Empty receive evidence |
| visibility-recovered.json | Successful visibility remediation |
| delayed-send.json | Delayed message evidence |
| delayed-recovery.json | Delivery delay recovery |
| competing-consumer-a.json | First consumer evidence |
| competing-consumer-b.json | Second consumer's empty receive |
| competing-consumer-recovered.json | Second consumer recovery |
| short-poll.json | Short polling evidence |
| long-poll.json | Long polling evidence |
| final-queue-attributes.json | Final queue configuration |
| empty-receives-metric.json | CloudWatch empty receive metrics |

### Recommended Root `.gitignore`

```gitignore
# SQS Lab 03
03-messages-not-being-received/evidence/
03-messages-not-being-received/lab03-resources.env

# Environment
.env
.env.*
*-resources.env

# Logs
*.log

# Credentials
*.pem
*.key

# Python
__pycache__/
*.pyc
.venv/
```

Keep generated logs and evidence files out of the public repository until they have been reviewed for sensitive information.

---

## 30. Lessons Learned and Final Outcome

### Lessons Learned

This lab demonstrates how Amazon SQS message reception depends on message state, delivery timers, visibility timeouts, and consumer behavior.

We created an SQS Standard queue and verified that messages could be sent, received, and deleted successfully.

Next, we reproduced a visibility timeout scenario where Consumer A received a message but did not delete it.

Consumer B could not normally receive the message while it remained in-flight.

We safely restored the message's visibility and verified successful reprocessing.

We then investigated delayed message delivery by sending an order with a 45-second delay.

The message was accepted by SQS but did not become available until its timer expired.

Next, we simulated competing consumers and observed how Consumer A could receive a message while Consumer B temporarily received no messages.

We verified Consumer B by sending a new message and successfully processing it.

Finally, we compared short and long polling, inspected queue attributes, reviewed CloudWatch metrics, and deleted the temporary SQS queue.

### Key Lessons

- Successful SendMessage does not guarantee immediate availability.
- In-flight messages remain temporarily invisible.
- Delayed messages cannot be received until their delay expires.
- Competing consumers may receive different messages.
- Short polling can return empty responses.
- Long polling reduces unnecessary empty receives.
- Receipt handles are required to delete received messages.
- Consumers should be idempotent.
- Queue attributes and CloudWatch metrics help explain message states.
- Safe recovery depends on understanding whether another consumer is still processing.

### Skills Demonstrated

- Amazon SQS.
- Standard queues.
- AWS CLI v2.
- Linux Bash.
- AWS STS.
- IAM least privilege.
- SendMessage.
- ReceiveMessage.
- DeleteMessage.
- ChangeMessageVisibility.
- Visibility timeout troubleshooting.
- Delayed messages.
- Competing consumers.
- Short polling.
- Long polling.
- Receipt handles.
- ApproximateReceiveCount.
- SQS queue attributes.
- CloudWatch monitoring.
- JSON validation with jq.
- Root cause analysis.
- Production incident remediation.
- AWS cost management.
- Resource cleanup.

### Final Outcome

| Item | Expected Result |
|---|---|
| Incident ID | INC-SQS-003 |
| Scenario | Messages Not Being Received |
| AWS Region | us-east-1 |
| Queue | sqs-lab03-orders |
| Queue Type | Standard |
| Baseline Message | ORD-3001 |
| Fault 01 Message | ORD-3002 |
| Fault 01 Cause | Visibility timeout |
| Fault 01 Remediation | ChangeMessageVisibility |
| Fault 02 Message | ORD-3003 |
| Fault 02 Cause | Delivery delay |
| Fault 02 Remediation | Receive after delay |
| Fault 03 Message | ORD-3004 |
| Fault 03 Cause | Competing consumer |
| Fault 03 Verification | ORD-3005 |
| Polling Test Messages | ORD-3006, ORD-3007 |
| Short Polling | Investigated |
| Long Polling | Investigated |
| CloudWatch | Reviewed |
| Cleanup | Queue deleted |
| Incident Status | Resolved upon successful verification |

**Key Takeaway:** When SQS messages are not being received, investigate visibility timeout, delivery delay, competing consumers, polling configuration, and message-state metrics before assuming that messages are missing or the SQS service has failed.

---

## Official AWS Documentation

- [Amazon SQS Developer Guide](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/welcome.html)
- [Troubleshoot Messages Not Returned by ReceiveMessage](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/troubleshooting-messages-not-returned-ReceiveMessage.html)
- [Amazon SQS Visibility Timeout](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html)
- [Short and Long Polling](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-short-and-long-polling.html)
- [SQS Message Timers](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-message-timers.html)
- [AWS CLI — SendMessage](https://docs.aws.amazon.com/cli/latest/reference/sqs/send-message.html)
- [AWS CLI — ReceiveMessage](https://docs.aws.amazon.com/cli/latest/reference/sqs/receive-message.html)
- [AWS CLI — ChangeMessageVisibility](https://docs.aws.amazon.com/cli/latest/reference/sqs/change-message-visibility.html)
- [AWS CLI — DeleteMessage](https://docs.aws.amazon.com/cli/latest/reference/sqs/delete-message.html)
- [AWS CLI — GetQueueAttributes](https://docs.aws.amazon.com/cli/latest/reference/sqs/get-queue-attributes.html)
- [SQS CloudWatch Metrics](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-available-cloudwatch-metrics.html)
- [Amazon SQS Pricing](https://aws.amazon.com/sqs/pricing/)