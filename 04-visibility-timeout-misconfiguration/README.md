# Lab 04 — Amazon SQS Visibility Timeout Misconfiguration

**Production-Style AWS Cloud Engineering & Cloud Security Engineering Troubleshooting**

## Overview

This lab demonstrates how an incorrectly configured Amazon SQS visibility timeout can cause the same message to be received by multiple consumers before the original processing operation finishes.

Amazon Simple Queue Service (SQS) is a fully managed messaging service used to decouple applications and support asynchronous communication.

In production applications, consumers receive messages from SQS, perform business operations, and delete messages after successful processing.

When a message is received, SQS temporarily hides it from other consumers for a configured period called the **visibility timeout**.

If the visibility timeout is shorter than the processing duration, the message can become visible again while the first consumer is still working.

Another consumer may then receive the same message.

This creates a risk of duplicate business operations, including:

- Duplicate customer charges.
- Repeated inventory updates.
- Duplicate order fulfillment.
- Repeated notifications.
- Duplicate database writes.
- Unnecessary application retries.

In this lab, we create an SQS Standard queue named `sqs-lab04-orders` in the `us-east-1` AWS Region.

We first establish a healthy message-processing baseline with a 60-second visibility timeout.

Next, we deliberately change the visibility timeout to five seconds while simulating a task that requires ten seconds to complete.

We reproduce the issue by receiving the same SQS message from two simulated workers.

We investigate the MessageId, receipt handles, ApproximateReceiveCount, queue attributes, and CloudWatch metrics.

After identifying the root cause, we restore the queue's visibility timeout to 60 seconds and verify that the message remains invisible during the simulated processing window.

Finally, we demonstrate an advanced remediation using ChangeMessageVisibility to extend visibility for a long-running task.

The lab concludes with security analysis, cost considerations, root cause documentation, verification, and AWS resource cleanup.

### Troubleshooting Workflow

```text
Prepare WSL2 Ubuntu
         |
         v
Verify AWS Credentials
         |
         v
Configure Environment Variables
         |
         v
Create SQS Standard Queue
         |
         v
Configure VisibilityTimeout = 60
         |
         v
Establish Healthy Baseline
         |
         v
Send → Receive → Delete
         |
         v
Fault Injection
         |
         v
Set VisibilityTimeout = 5
         |
         v
Send ORD-4001
         |
         v
Worker A Receives Message
         |
         v
Simulate 10-Second Processing
         |
         v
Visibility Timeout Expires
         |
         v
Worker B Receives Same Message
         |
         v
Compare MessageId and Receipt Handles
         |
         v
Inspect ApproximateReceiveCount
         |
         v
Identify Root Cause
         |
         v
Restore VisibilityTimeout = 60
         |
         v
Send ORD-4002
         |
         v
Verify No Premature Redelivery
         |
         v
Delete Processed Message
         |
         v
Advanced Test: ORD-4003
         |
         v
Extend Visibility Using AWS CLI
         |
         v
Verify Extended Processing Window
         |
         v
CloudWatch Investigation
         |
         v
Security and Cost Review
         |
         v
Clean Up AWS Resources
```

---

## 01. Incident Metadata

| Item | Configuration |
|---|---|
| Incident ID | INC-SQS-004 |
| Lab Name | Visibility Timeout Misconfiguration |
| Difficulty | Intermediate |
| Primary Service | Amazon SQS |
| Supporting Services | AWS IAM, STS, CloudWatch |
| AWS Region | `us-east-1` |
| Operating System | WSL2 Ubuntu |
| Tools | AWS CLI v2, Bash, jq |
| Queue Name | `sqs-lab04-orders` |
| Queue Type | Standard |
| Healthy Visibility Timeout | 60 seconds |
| Faulty Visibility Timeout | 5 seconds |
| Simulated Processing Duration | 10 seconds |
| Advanced Visibility Extension | 40 seconds |
| Main Symptom | Same message received twice |
| Fault Type | Queue configuration |
| Primary Error | Premature message redelivery |
| Root Cause | Visibility timeout shorter than processing duration |
| Remediation | Correct visibility timeout |
| Advanced Remediation | ChangeMessageVisibility |
| Verification | MessageId, receipt handle, receive count |
| Project Tag | SQS-Troubleshooting-Lab04 |
| Cleanup | Delete temporary queue |

### Learning Objectives

- Understand the SQS message lifecycle.
- Understand the visibility timeout.
- Understand the difference between queue-level and per-message visibility settings.
- Reproduce premature message redelivery.
- Investigate duplicate message receipts.
- Understand SQS at-least-once delivery.
- Inspect MessageId and receipt handles.
- Understand ApproximateReceiveCount.
- Use SetQueueAttributes.
- Use ChangeMessageVisibility.
- Implement visibility extensions.
- Understand visibility heartbeats.
- Investigate CloudWatch queue metrics.
- Understand consumer idempotency.
- Identify duplicate-processing risks.
- Perform root cause analysis.
- Apply least-privilege IAM principles.
- Clean up AWS resources safely.

---

## 02. Production Incident Scenario

### Incident Description

An e-commerce company uses Amazon SQS to process customer orders asynchronously.

When a customer submits an order, the application sends a message to an SQS Standard queue.

Multiple background workers consume messages from the queue.

Each worker performs several operations:

1. Receives an order message.
2. Validates order information.
3. Updates the inventory database.
4. Processes the order.
5. Deletes the SQS message.

The normal processing time is approximately ten seconds.

However, during a deployment, the SQS visibility timeout is accidentally changed to five seconds.

After deployment, the company observes that some orders appear to be processed more than once.

The engineering team discovers that two workers received the same SQS MessageId.

### Production Symptoms

- SendMessage succeeds.
- Worker A receives the message.
- Worker A is still processing.
- Visibility timeout expires.
- Worker B receives the same message.
- ApproximateReceiveCount increases.
- Duplicate business processing becomes possible.
- Application logs may show repeated order IDs.

### Business Impact

An incorrect visibility timeout can cause:

- Duplicate order processing.
- Repeated downstream API calls.
- Duplicate inventory updates.
- Increased database writes.
- Higher processing costs.
- Operational confusion.
- Increased retry activity.
- Potential data integrity problems.

### Incident Objective

Identify why a message becomes visible before processing finishes and implement a safe configuration that reduces premature redelivery.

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
                    Worker A
                        |
                        v
                  ReceiveMessage
                        |
                        v
               VisibilityTimeout
                    60 Seconds
                        |
                        v
               Process Order — 10s
                        |
                        v
                   DeleteMessage
                        |
                        v
                  Message Removed
```

### Broken Architecture

```text
                 Amazon SQS
                     |
                     v
                Order ORD-4001
                     |
                     v
                  Worker A
                     |
                     v
                ReceiveMessage
                     |
                     v
           VisibilityTimeout = 5s
                     |
                     v
              Processing = 10s
                     |
                     v
            Timeout Expires Early
                     |
                     v
              Message Visible
                     |
                     v
                  Worker B
                     |
                     v
             Same Message Received
                     |
                     v
          Duplicate Processing Risk
```

### Recovered Architecture

```text
                 Amazon SQS
                     |
                     v
                Order ORD-4002
                     |
                     v
                  Worker A
                     |
                     v
           VisibilityTimeout = 60s
                     |
                     v
             Processing = 10s
                     |
                     v
                DeleteMessage
                     |
                     v
              Message Removed
```

### AWS Components

| Component | Purpose |
|---|---|
| SQS Standard Queue | Stores order messages |
| SendMessage | Publishes new messages |
| ReceiveMessage | Retrieves messages |
| DeleteMessage | Deletes processed messages |
| SetQueueAttributes | Changes queue default visibility timeout |
| ChangeMessageVisibility | Changes visibility for an in-flight message |
| GetQueueAttributes | Inspects configuration and counts |
| AWS STS | Verifies AWS identity |
| IAM | Controls queue access |
| CloudWatch | Provides monitoring metrics |
| AWS CLI | Troubleshooting and remediation |
| Bash | Simulates processing and manages commands |
| jq | JSON parsing and validation |

---

## 04. Understanding the SQS Message Lifecycle

A message moves through several states during processing.

```text
Producer
   |
   v
SendMessage
   |
   v
Message Visible
   |
   v
ReceiveMessage
   |
   v
Message In-Flight
   |
   +----------------------+
   |                      |
   v                      v
Processing Completes   Processing Not Complete
   |                      |
   v                      v
DeleteMessage        Visibility Expires
   |                      |
   v                      v
Message Removed      Visible Again
                          |
                          v
                     Another Receive
```

### Important Message States

| State | Meaning |
|---|---|
| Visible | Available for delivery |
| In-flight | Received but not deleted |
| Delayed | Not yet eligible for initial delivery |
| Deleted | Removed after processing |

### Key Lesson

ReceiveMessage does not automatically delete an SQS message.

The consumer is responsible for deleting it after successful processing.

If the visibility timeout expires before deletion, the message may become available again.

---

## 05. Understanding Visibility Timeout

Visibility timeout is the period during which a received SQS message is temporarily hidden from other consumers.

### Default Configuration

The default SQS visibility timeout is 30 seconds.

The supported range is:

```text
Minimum: 0 seconds

Maximum: 43,200 seconds (12 hours)
```

### Example

```text
Time 00s → Worker A receives message
Time 05s → Visibility timeout expires
Time 06s → Worker B may receive message
Time 10s → Worker A finishes processing
```

Worker A is still processing when Worker B becomes eligible to receive the message.

### Why Visibility Timeout Exists

It helps prevent multiple consumers from normally receiving the same message simultaneously.

### Visibility Timeout Limitations

SQS Standard queues provide at-least-once delivery.

Even with a suitable visibility timeout, AWS does not guarantee that duplicates will never occur.

Consumers should implement idempotent processing.

---

## 06. Queue-Level vs. Message-Level Visibility

Amazon SQS supports different ways to control message visibility.

### Queue-Level Visibility Timeout

Configured using:

```bash
aws sqs set-queue-attributes
```

Example:

```bash
aws sqs set-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attributes VisibilityTimeout=60 \
  --region "$AWS_REGION"
```

This changes the queue's default visibility timeout for subsequent receives.

### Per-Receive Visibility Timeout

A consumer can specify a timeout when receiving a message:

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --visibility-timeout 5 \
  --region "$AWS_REGION"
```

This overrides the queue default for the messages returned by that receive.

### ChangeMessageVisibility

An application can change visibility for a message that is already in-flight.

```bash
aws sqs change-message-visibility \
  --queue-url "$QUEUE_URL" \
  --receipt-handle "$RECEIPT_HANDLE" \
  --visibility-timeout 40 \
  --region "$AWS_REGION"
```

### Comparison

| Method | Scope | Purpose |
|---|---|---|
| SetQueueAttributes | Queue default | Configure normal processing |
| ReceiveMessage visibility option | Returned messages | Override timeout during receive |
| ChangeMessageVisibility | Specific in-flight message | Extend or shorten current visibility |

### Important Detail

ChangeMessageVisibility starts the new interval from the time the change request is processed.

It does not permanently change the queue's default visibility timeout.

---

## 07. Understanding Duplicate Delivery

Amazon SQS Standard queues provide at-least-once message delivery.

This means an application should be prepared to receive the same message more than once.

### Example

```text
Order ORD-4001
      |
      v
MessageId = ABC123
      |
      v
Worker A Receives
      |
      v
Visibility Expires
      |
      v
Worker B Receives
      |
      v
MessageId = ABC123
```

The MessageId remains the same.

However, the receipt handle changes with each receive.

### Important Distinction

Receiving the same message twice is called duplicate delivery.

Duplicate delivery becomes duplicate processing when the application performs the same business operation more than once.

This lab demonstrates duplicate receipt, not an actual duplicate financial or inventory transaction.

---

## 08. Prerequisites and Safety

### Required Tools

- AWS CLI v2.
- WSL2 Ubuntu.
- Bash.
- jq.
- AWS credentials.
- Permissions to manage a dedicated SQS queue.

### Relevant IAM Permissions

```text
sts:GetCallerIdentity

sqs:CreateQueue
sqs:GetQueueUrl
sqs:GetQueueAttributes
sqs:SetQueueAttributes
sqs:SendMessage
sqs:ReceiveMessage
sqs:ChangeMessageVisibility
sqs:DeleteMessage
sqs:ListQueueTags
sqs:DeleteQueue

cloudwatch:GetMetricStatistics
```

These are relevant actions, not a complete IAM policy.

### Safety Requirements

- Use a dedicated temporary queue.
- Do not modify production queues.
- Verify AWS account and Region.
- Use fabricated order messages.
- Do not perform real payments or inventory updates.
- Keep workloads small.
- Use current receipt handles.
- Verify queue ownership before deletion.
- Preserve local troubleshooting evidence.
- Keep resource identifiers and evidence out of public GitHub commits when appropriate.

### Lab Resource Tag

```text
Project = SQS-Troubleshooting-Lab04
```

---

## 09. Prepare WSL2 Ubuntu

### Step 1 — Create Lab Directory

```bash
cd ~/aws-sqs-troubleshooting-labs

mkdir -p 04-visibility-timeout-misconfiguration

cd 04-visibility-timeout-misconfiguration
```

### Step 2 — Verify AWS CLI

```bash
aws --version
```

### Step 3 — Verify jq

```bash
jq --version
```

Install if missing:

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

export QUEUE_NAME="sqs-lab04-orders"

export PROJECT_TAG="SQS-Troubleshooting-Lab04"

export QUEUE_ARN="arn:aws:sqs:${AWS_REGION}:${ACCOUNT_ID}:${QUEUE_NAME}"
```

### Step 6 — Verify Variables

```bash
echo "$ACCOUNT_ID"
echo "$AWS_REGION"
echo "$QUEUE_NAME"
echo "$QUEUE_ARN"
```

### Step 7 — Prepare Evidence Folder

```bash
mkdir -p evidence
```

### Step 8 — Create `.gitignore`

```bash
cat > .gitignore <<'EOF'
evidence/
lab04-resources.env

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

### Step 4 — Search Matching Queues

```bash
aws sqs list-queues \
  --queue-name-prefix "$QUEUE_NAME" \
  --region "$AWS_REGION"
```

If the queue exists, confirm ownership before making changes.

---

## 11. Create SQS Standard Queue

### Step 1 — Create Queue With Healthy Timeout

```bash
aws sqs create-queue \
  --queue-name "$QUEUE_NAME" \
  --attributes \
    VisibilityTimeout=60,ReceiveMessageWaitTimeSeconds=10 \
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
https://sqs.us-east-1.amazonaws.com/ACCOUNT_ID/sqs-lab04-orders
```

### Step 4 — Inspect Queue Attributes

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names \
    QueueArn \
    VisibilityTimeout \
    ReceiveMessageWaitTimeSeconds \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesNotVisible \
  --region "$AWS_REGION"
```

Expected:

```text
VisibilityTimeout = 60

ReceiveMessageWaitTimeSeconds = 10
```

### Step 5 — Verify Project Tag

```bash
aws sqs list-queue-tags \
  --queue-url "$QUEUE_URL" \
  --region "$AWS_REGION"
```

Expected:

```text
Project = SQS-Troubleshooting-Lab04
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

### Step 1 — Send ORD-4000

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-4000","status":"PENDING"}' \
  --region "$AWS_REGION" \
  > evidence/baseline-send.json
```

### Step 2 — Inspect SendMessage Response

```bash
jq . evidence/baseline-send.json
```

Expected: MessageId and MD5OfMessageBody.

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

### Step 4 — Verify Order ID

```bash
jq -e '
  .Messages[0].Body
  | fromjson
  | .order_id == "ORD-4000"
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

### Step 6 — Delete Message

```bash
aws sqs delete-message \
  --queue-url "$QUEUE_URL" \
  --receipt-handle "$BASELINE_RECEIPT" \
  --region "$AWS_REGION"
```

### Baseline Findings

| Operation | Expected |
|---|---|
| SendMessage | Successful |
| ReceiveMessage | Successful |
| Order ID | ORD-4000 |
| Visibility Timeout | 60 seconds |
| DeleteMessage | Successful |

---

## 13. Fault Injection — Short Visibility Timeout

### Production Fault

The queue visibility timeout is accidentally changed to five seconds.

However, the application requires approximately ten seconds to process an order.

### Step 1 — Set Faulty Timeout

```bash
aws sqs set-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attributes VisibilityTimeout=5 \
  --region "$AWS_REGION"
```

### Step 2 — Verify Setting

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names VisibilityTimeout \
  --region "$AWS_REGION"
```

Expected after propagation:

```text
VisibilityTimeout = 5
```

SQS queue attribute changes may take up to approximately 60 seconds to propagate.

### Step 3 — Save Fault Evidence

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names All \
  --region "$AWS_REGION" \
  > evidence/faulty-queue-attributes.json
```

### Fault Parameters

| Parameter | Value |
|---|---|
| Queue Visibility Timeout | 5 seconds |
| Processing Duration | 10 seconds |
| Timeout Difference | Processing exceeds visibility by 5 seconds |
| Expected Risk | Premature redelivery |

---

## 14. Reproduce the Duplicate-Delivery Incident

### Step 1 — Send ORD-4001

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-4001","status":"PROCESSING","amount":150}' \
  --region "$AWS_REGION" \
  > evidence/fault-send.json
```

### Step 2 — Worker A Receives Message

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 1 \
  --wait-time-seconds 10 \
  --visibility-timeout 5 \
  --message-system-attribute-names All \
  --region "$AWS_REGION" \
  > evidence/worker-a-receive.json
```

The explicit five-second receive timeout keeps the fault reproducible even if the queue-level change is still propagating.

### Step 3 — Verify Worker A's Order

```bash
jq -e '
  .Messages[0].Body
  | fromjson
  | .order_id == "ORD-4001"
' evidence/worker-a-receive.json
```

Expected:

```text
true
```

### Step 4 — Save MessageId

```bash
export ORIGINAL_MESSAGE_ID=$(jq -r \
  '.Messages[0].MessageId' \
  evidence/worker-a-receive.json)

echo "$ORIGINAL_MESSAGE_ID"
```

### Step 5 — Simulate Long Processing

```bash
echo "Worker A processing ORD-4001..."

sleep 10

echo "Worker A has not deleted the message."
```

During the ten-second simulated processing interval, the five-second visibility timeout expires.

### Step 6 — Worker B Attempts ReceiveMessage

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 1 \
  --wait-time-seconds 10 \
  --visibility-timeout 30 \
  --message-system-attribute-names All \
  --region "$AWS_REGION" \
  > evidence/worker-b-receive.json
```

### Step 7 — Verify the Same MessageId

```bash
jq -e \
  --arg id "$ORIGINAL_MESSAGE_ID" \
  '.Messages[0].MessageId == $id' \
  evidence/worker-b-receive.json
```

Expected:

```text
true
```

A single receive may occasionally return no message. In that case, perform another bounded long-poll request rather than assuming the message is lost.

### Step 8 — Inspect Worker B's Receipt

```bash
jq '{
  MessageId: .Messages[0].MessageId,
  Body: .Messages[0].Body,
  ReceiveCount: .Messages[0].Attributes.ApproximateReceiveCount
}' evidence/worker-b-receive.json
```

Expected receive count in this controlled scenario:

```text
2
```

### Fault Conclusion

Worker B receives the same MessageId because the message became eligible for redelivery before Worker A completed processing.

---

## 15. Investigate MessageId and Receipt Handles

### Step 1 — Compare Message IDs

```bash
jq -r '.Messages[0].MessageId' \
  evidence/worker-a-receive.json

jq -r '.Messages[0].MessageId' \
  evidence/worker-b-receive.json
```

Expected: identical MessageIds.

### Step 2 — Compare Receipt Handles

For privacy-safe comparison, hash the handles instead of displaying them.

```bash
jq -r '.Messages[0].ReceiptHandle' \
  evidence/worker-a-receive.json \
  | sha256sum

jq -r '.Messages[0].ReceiptHandle' \
  evidence/worker-b-receive.json \
  | sha256sum
```

Expected: different hashes, representing different receipt handles.

### Step 3 — Inspect ApproximateReceiveCount

```bash
jq -r \
  '.Messages[0].Attributes.ApproximateReceiveCount' \
  evidence/worker-a-receive.json

jq -r \
  '.Messages[0].Attributes.ApproximateReceiveCount' \
  evidence/worker-b-receive.json
```

Expected in the isolated test:

```text
1
2
```

### Step 4 — Inspect Queue Configuration

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names \
    VisibilityTimeout \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesNotVisible \
  --region "$AWS_REGION" \
  > evidence/fault-investigation.json
```

### Step 5 — View Evidence

```bash
jq . evidence/fault-investigation.json
```

### Investigation Findings

| Evidence | Finding |
|---|---|
| Queue exists | Yes |
| SendMessage | Successful |
| Worker A receives ORD-4001 | Yes |
| Visibility Timeout | 5 seconds |
| Processing Duration | 10 seconds |
| Worker B receives same MessageId | Reproduced |
| ApproximateReceiveCount | Increased |
| Receipt Handles | Different |
| Root Cause | Short visibility timeout |

---

## 16. Complete Fault Scenario Processing

### Step 1 — Extract Worker B Receipt Handle

```bash
export RECEIPT_B=$(jq -r \
  '.Messages[0].ReceiptHandle // empty' \
  evidence/worker-b-receive.json)
```

### Step 2 — Delete the Message

```bash
aws sqs delete-message \
  --queue-url "$QUEUE_URL" \
  --receipt-handle "$RECEIPT_B" \
  --region "$AWS_REGION"
```

Use the receipt handle from the latest receive.

If the handle has expired, receive the message again and use the current handle.

### Important Lesson

A receipt handle is not the same as MessageId.

SQS returns a new receipt handle each time a message is received.

Applications should use the most recently received handle when deleting messages.

---

## 17. Root Cause Analysis

### Primary Root Cause

The SQS visibility timeout was shorter than the simulated processing duration.

The message became visible again before the original consumer completed its work.

### Five Whys

**Why 1 — Why did Worker B receive the same message?**

The message became visible again.

**Why 2 — Why did it become visible?**

Its five-second visibility timeout expired.

**Why 3 — Why wasn't Worker A finished?**

The simulated task required ten seconds.

**Why 4 — Why was the visibility timeout insufficient?**

The queue configuration did not match the application's processing duration.

**Why 5 — How can the issue be prevented?**

Configure a suitable visibility timeout, extend it when necessary, monitor consumers, and implement idempotent processing.

### Root Cause Diagram

```text
Order Message Received
          |
          v
Worker A Starts Processing
          |
          v
Visibility Timeout = 5s
          |
          v
Processing Requires 10s
          |
          v
Timeout Expires Early
          |
          v
Message Visible Again
          |
          v
Worker B Receives Message
          |
          v
Duplicate Delivery
```

### Root Cause Summary

| Field | Finding |
|---|---|
| AWS Service | Amazon SQS |
| Failed Configuration | VisibilityTimeout |
| Faulty Value | 5 seconds |
| Processing Duration | 10 seconds |
| Symptom | Duplicate receipt |
| Root Cause | Timeout shorter than processing |
| Remediation | Increase or extend visibility |
| Additional Protection | Idempotent consumer |

---

## 18. Remediation — Increase Visibility Timeout

### Remediation Objective

Configure a visibility timeout that provides sufficient time for the normal processing operation.

### Step 1 — Set Timeout to 60 Seconds

```bash
aws sqs set-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attributes VisibilityTimeout=60 \
  --region "$AWS_REGION"
```

### Step 2 — Verify New Setting

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names VisibilityTimeout \
  --region "$AWS_REGION"
```

Expected after propagation:

```text
VisibilityTimeout = 60
```

### Step 3 — Save Remediation Evidence

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names All \
  --region "$AWS_REGION" \
  > evidence/remediated-queue-attributes.json
```

### Remediation Comparison

| Setting | Before | After |
|---|---:|---:|
| Visibility Timeout | 5 seconds | 60 seconds |
| Processing Duration | 10 seconds | 10 seconds |
| Timeout Longer Than Processing | No | Yes |
| Premature Redelivery Risk | Elevated | Reduced |

### Important Limitation

Increasing visibility timeout reduces the specific premature-expiration problem.

It does not guarantee exactly-once delivery.

---

## 19. Verify Recovery With ORD-4002

### Step 1 — Send Recovery Message

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-4002","status":"PROCESSING"}' \
  --region "$AWS_REGION" \
  > evidence/recovery-send.json
```

### Step 2 — Worker A Receives Message

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 1 \
  --wait-time-seconds 10 \
  --visibility-timeout 60 \
  --message-system-attribute-names All \
  --region "$AWS_REGION" \
  > evidence/recovery-worker-a.json
```

### Step 3 — Verify ORD-4002

```bash
jq -e '
  .Messages[0].Body
  | fromjson
  | .order_id == "ORD-4002"
' evidence/recovery-worker-a.json
```

Expected:

```text
true
```

### Step 4 — Simulate Processing

```bash
echo "Worker A processing ORD-4002..."

sleep 10

echo "Processing complete."
```

### Step 5 — Worker B Attempts ReceiveMessage

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 1 \
  --wait-time-seconds 5 \
  --region "$AWS_REGION" \
  > evidence/recovery-worker-b.json
```

### Step 6 — Verify Empty Response

```bash
jq -e '
  (.Messages // [] | length) == 0
' evidence/recovery-worker-b.json
```

Expected in this controlled test:

```text
true
```

SQS Standard queue delivery semantics do not guarantee the complete absence of duplicate deliveries, but an in-flight message should normally remain hidden during the configured visibility window.

### Step 7 — Delete Successfully Processed Message

```bash
export RECOVERY_RECEIPT=$(jq -r \
  '.Messages[0].ReceiptHandle // empty' \
  evidence/recovery-worker-a.json)

aws sqs delete-message \
  --queue-url "$QUEUE_URL" \
  --receipt-handle "$RECOVERY_RECEIPT" \
  --region "$AWS_REGION"
```

### Verification Finding

The message remained unavailable to Worker B during the simulated processing window and was deleted after successful processing.

---

## 20. Advanced Remediation — Extend Visibility

### Production Scenario

Some tasks take longer than expected.

For example:

- A payment API takes longer to respond.
- A downstream database becomes slow.
- A third-party application experiences latency.
- A background task processes a larger-than-normal payload.

A consumer can extend the visibility timeout while continuing to process its message.

### Step 1 — Send ORD-4003

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-4003","status":"LONG_RUNNING"}' \
  --region "$AWS_REGION" \
  > evidence/extension-send.json
```

### Step 2 — Receive With Eight-Second Timeout

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 1 \
  --wait-time-seconds 10 \
  --visibility-timeout 8 \
  --message-system-attribute-names All \
  --region "$AWS_REGION" \
  > evidence/extension-receive.json
```

### Step 3 — Verify ORD-4003

```bash
jq -e '
  .Messages[0].Body
  | fromjson
  | .order_id == "ORD-4003"
' evidence/extension-receive.json
```

Expected:

```text
true
```

### Step 4 — Extract Receipt Handle

```bash
export EXTENSION_RECEIPT=$(jq -r \
  '.Messages[0].ReceiptHandle // empty' \
  evidence/extension-receive.json)
```

### Step 5 — Extend Visibility

Execute promptly before the initial eight-second timeout expires:

```bash
aws sqs change-message-visibility \
  --queue-url "$QUEUE_URL" \
  --receipt-handle "$EXTENSION_RECEIPT" \
  --visibility-timeout 40 \
  --region "$AWS_REGION"
```

The new 40-second visibility interval starts when SQS processes the ChangeMessageVisibility request.

If the eight-second timeout has already expired, receive the message again and use its current receipt handle before attempting the extension.

### Step 6 — Simulate Processing

```bash
echo "Processing long-running task..."

sleep 10

echo "Processing complete."
```

### Step 7 — Worker B Attempts ReceiveMessage

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 1 \
  --wait-time-seconds 5 \
  --region "$AWS_REGION" \
  > evidence/extension-worker-b.json
```

### Step 8 — Verify Visibility

```bash
jq -e '
  (.Messages // [] | length) == 0
' evidence/extension-worker-b.json
```

Expected during the extended visibility interval:

```text
true
```

### Step 9 — Delete Message

```bash
aws sqs delete-message \
  --queue-url "$QUEUE_URL" \
  --receipt-handle "$EXTENSION_RECEIPT" \
  --region "$AWS_REGION"
```

### Advanced Remediation Result

The visibility extension provides additional time for processing without permanently changing the queue's default visibility timeout.

---

## 21. Production Visibility Heartbeat

A visibility heartbeat is a mechanism that periodically extends an in-flight message's visibility while its consumer continues processing.

### Heartbeat Architecture

```text
Consumer Receives Message
          |
          v
Start Processing
          |
          v
Processing Still Running?
      /         \
     Yes         No
      |           |
      v           v
Extend          Processing
Visibility      Successful?
      |         /        \
      |       Yes         No
      |        |           |
      |        v           v
      |   DeleteMessage   Retry / DLQ
      |
      +------> Check Again
```

### Example CLI Operation

```bash
aws sqs change-message-visibility \
  --queue-url "$QUEUE_URL" \
  --receipt-handle "$EXTENSION_RECEIPT" \
  --visibility-timeout 60 \
  --region "$AWS_REGION"
```

This is an example of the individual operation, not a complete heartbeat implementation.

### Heartbeat Best Practices

- Extend visibility only while processing is active.
- Stop extending after success or failure.
- Keep a safety margin before the timeout expires.
- Handle extension API failures.
- Avoid indefinite processing.
- Use durable idempotency controls.
- Monitor unusually long processing tasks.

### Maximum Visibility Period

The total visibility period cannot be extended indefinitely.

SQS has an overall limit of approximately 12 hours measured from the initial receive request.

For tasks requiring longer processing, consider redesigning the workflow or using an orchestration service such as AWS Step Functions.

---

## 22. CloudWatch Investigation

Amazon SQS publishes operational metrics to Amazon CloudWatch.

### Important Metrics

| Metric | Purpose |
|---|---|
| ApproximateNumberOfMessagesVisible | Messages currently available |
| ApproximateNumberOfMessagesNotVisible | In-flight messages |
| NumberOfMessagesReceived | Messages returned by receives |
| NumberOfMessagesDeleted | Delete operations |
| ApproximateAgeOfOldestMessage | Aging messages |
| NumberOfEmptyReceives | Receive requests returning no messages |

### Step 1 — Configure Monitoring Window

```bash
export START_TIME=$(date -u -d '30 minutes ago' \
  '+%Y-%m-%dT%H:%M:%SZ')

export END_TIME=$(date -u \
  '+%Y-%m-%dT%H:%M:%SZ')
```

### Step 2 — Investigate In-Flight Messages

```bash
aws cloudwatch get-metric-statistics \
  --namespace AWS/SQS \
  --metric-name ApproximateNumberOfMessagesNotVisible \
  --dimensions Name=QueueName,Value="$QUEUE_NAME" \
  --start-time "$START_TIME" \
  --end-time "$END_TIME" \
  --period 60 \
  --statistics Average Maximum \
  --region "$AWS_REGION" \
  > evidence/inflight-cloudwatch.json
```

### Step 3 — Investigate Receive Activity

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
  > evidence/received-cloudwatch.json
```

### Step 4 — Inspect Metrics

```bash
jq . evidence/inflight-cloudwatch.json

jq . evidence/received-cloudwatch.json
```

### Metric Interpretation

A repeated receive can contribute to NumberOfMessagesReceived more than once.

However, NumberOfMessagesReceived is not a direct count of unique business orders or confirmed duplicate business transactions.

CloudWatch metrics are approximate and may appear with a delay.

For this short lab, saved ReceiveMessage responses and MessageId comparisons provide the strongest evidence.

---

## 23. Production Troubleshooting Decision Tree

```text
Duplicate SQS Processing Reported
                 |
                 v
Verify Queue URL and Region
                 |
                 v
Inspect MessageId
                 |
                 v
Inspect ApproximateReceiveCount
                 |
                 v
Compare Receipt Handles
                 |
                 v
Check Visibility Timeout
                 |
                 v
Measure Processing Duration
                 |
          +------+------+
          |             |
          v             v
Timeout Too Short    Timeout Adequate
          |             |
          v             v
Increase Timeout    Investigate Other
or Extend Visibility Duplicate Causes
          |             |
          +------+------+
                 |
                 v
Verify Idempotency
                 |
                 v
Retest Message Lifecycle
                 |
                 v
Monitor and Document
```

### Additional Production Investigations

If the visibility timeout appears adequate, investigate:

- Multiple independently sent messages with the same business order ID.
- Producer retries.
- Consumer retries.
- Application crashes after processing but before deletion.
- Standard queue at-least-once delivery.
- Duplicate database operations.
- Non-idempotent consumers.
- Incorrect receipt-handle usage.

### Important Distinction

Not every duplicate processing incident is caused by the visibility timeout.

Engineers should investigate both message delivery and application business logic.

---

## 24. Cloud Security Engineering Considerations

### Availability Risk

Incorrect visibility timeouts can increase repeated processing and consume unnecessary infrastructure capacity.

### Data Integrity Risk

A duplicate message may trigger repeated database updates or external transactions.

### IAM Least Privilege

Consumers should have only the permissions they need.

Relevant permissions may include:

```text
sqs:ReceiveMessage
sqs:DeleteMessage
sqs:ChangeMessageVisibility
sqs:GetQueueAttributes
```

### Idempotency

Applications should prevent repeated message deliveries from producing repeated business effects.

For example, a consumer can use a database operation with a conditional uniqueness check on the business transaction identifier.

### Logging

Record appropriate message identifiers, processing outcomes, and receive counts.

Avoid exposing sensitive message payloads or receipt handles in public logs.

### Dead-Letter Queues

Repeatedly failing messages should eventually be isolated using an appropriately configured DLQ.

### Monitoring

Investigate unexpected increases in message receive attempts, in-flight counts, retry activity, and processing delays.

### Security Principle

**Visibility timeout improves message-processing coordination but does not guarantee exactly-once business processing.**

---

## 25. Prevention and Operational Best Practices

### Correct Timeout Selection

Choose visibility timeouts based on actual processing duration, including reasonable operational overhead.

### Dynamic Extensions

Use ChangeMessageVisibility when processing duration varies.

### Idempotent Consumers

Ensure repeated message deliveries do not cause repeated business effects.

### Successful Deletion

Delete messages only after processing has completed successfully.

### Receipt-Handle Management

Use the latest valid receipt handle for DeleteMessage.

### Dead-Letter Queues

Configure retry limits and dead-letter queues for repeatedly failing messages.

### Monitoring

Monitor message age, in-flight messages, repeated receive activity, and consumer health.

### Change Management

Review queue configuration changes before applying them to production.

### Infrastructure as Code

Use Terraform or CloudFormation to manage queue configuration consistently.

### Automated Testing

After deployment, verify the messaging workflow using controlled test messages.

---

## 26. Cost Management

### Potential Charges

| Component | Cost Consideration |
|---|---|
| SQS Standard Queue | Request usage |
| SendMessage | Request usage |
| ReceiveMessage | Request usage |
| DeleteMessage | Request usage |
| ChangeMessageVisibility | Request usage |
| CloudWatch | Applicable monitoring charges |
| AWS CLI | No separate CLI fee |

### Cost Risks in Production

An excessively short visibility timeout may cause repeated receives and application processing.

This can increase:

- SQS request usage.
- Consumer compute usage.
- Database requests.
- External API calls.
- Application retry costs.

### Lab Cost Controls

- Use one temporary queue.
- Send only a few test messages.
- Use bounded processing simulations.
- Avoid uncontrolled polling loops.
- Do not provision additional compute resources.
- Delete the queue after completion.

---

## 27. Save Environment and Cleanup

### Step 1 — Save Resource Variables

```bash
cat > lab04-resources.env <<EOF
export AWS_REGION="$AWS_REGION"
export AWS_DEFAULT_REGION="$AWS_REGION"
export ACCOUNT_ID="$ACCOUNT_ID"
export QUEUE_NAME="$QUEUE_NAME"
export QUEUE_ARN="$QUEUE_ARN"
export QUEUE_URL="$QUEUE_URL"
export PROJECT_TAG="$PROJECT_TAG"
EOF

chmod 600 lab04-resources.env
```

### Step 2 — Restore Variables Later

```bash
source lab04-resources.env
```

### Step 3 — Verify Queue Identity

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
Project = SQS-Troubleshooting-Lab04
```

### Step 5 — Verify Final Visibility Timeout

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names VisibilityTimeout \
  --region "$AWS_REGION"
```

Expected:

```text
VisibilityTimeout = 60
```

### Step 6 — Delete the Temporary Queue

Only after verifying ownership:

```bash
aws sqs delete-queue \
  --queue-url "$QUEUE_URL" \
  --region "$AWS_REGION"
```

### Step 7 — Verify Deletion

```bash
aws sqs get-queue-url \
  --queue-name "$QUEUE_NAME" \
  --region "$AWS_REGION"
```

Expected after deletion propagates:

```text
QueueDoesNotExist
```

SQS queue deletion can take up to 60 seconds to complete.

Any remaining test messages are deleted with the queue.

### Cleanup Summary

| Resource | Expected Final State |
|---|---|
| SQS Standard Queue | Deleted |
| Test Messages | Deleted with queue |
| Existing IAM Policies | Unchanged |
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
| Incident ID | INC-SQS-004 |
| AWS Service | Amazon SQS |
| Region | us-east-1 |
| Queue | sqs-lab04-orders |
| Severity | Simulated duplicate-processing risk |
| Initial Healthy Timeout | 60 seconds |
| Faulty Timeout | 5 seconds |
| Processing Duration | 10 seconds |
| Primary Symptom | Same MessageId received twice |
| Root Cause | Premature visibility expiration |
| Remediation | Restore 60-second timeout |
| Advanced Remediation | ChangeMessageVisibility |
| Verification | MessageId and receive count |
| Status | Resolved upon successful verification |

### Simulated Incident Timeline

| Stage | Activity |
|---|---|
| Baseline | Queue created with 60-second timeout |
| Healthy Test | ORD-4000 processed successfully |
| Fault Injection | Visibility timeout changed to 5 seconds |
| Detection | ORD-4001 received twice |
| Investigation | Message IDs and receipt handles compared |
| Root Cause | Timeout shorter than processing duration |
| Remediation | Visibility restored to 60 seconds |
| Recovery | ORD-4002 processed within timeout |
| Advanced Test | ORD-4003 visibility extended |
| Monitoring | CloudWatch metrics investigated |
| Closure | Temporary queue deleted |

The timeline represents the simulated investigation sequence, not measured incident timestamps.

### Interview Questions and Answers

**Q1. What is SQS visibility timeout?**

The period when a received message is temporarily hidden from other consumers.

**Q2. What is the default visibility timeout?**

30 seconds.

**Q3. What is the maximum visibility timeout?**

43,200 seconds, or 12 hours, subject to the overall visibility-period limit.

**Q4. What happens if processing takes longer than visibility timeout?**

The message may become available for another receive before processing finishes.

**Q5. Can two workers receive the same SQS message?**

Yes. A message can be redelivered, including after visibility timeout expiration.

**Q6. What is ApproximateReceiveCount?**

A message system attribute indicating approximately how many times the message has been received.

**Q7. Does a MessageId change after another receive?**

No. The same message retains its MessageId.

**Q8. Does the receipt handle change?**

Yes. Each receive produces a new receipt handle.

**Q9. What does SetQueueAttributes do?**

It changes queue-level settings, including the default visibility timeout.

**Q10. What does ChangeMessageVisibility do?**

It changes the current visibility timeout of a specific in-flight message.

**Q11. Does ChangeMessageVisibility permanently change the queue default?**

No.

**Q12. What is a visibility heartbeat?**

A mechanism that extends message visibility while processing remains active.

**Q13. Does a longer visibility timeout guarantee exactly-once processing?**

No. SQS Standard queues provide at-least-once delivery.

**Q14. Why can a very long visibility timeout also be harmful?**

A failed consumer may leave its message unavailable for an unnecessarily long period, delaying retries.

**Q15. How would you implement idempotency?**

Use a stable business-operation identifier and durable conditional processing so the same operation cannot produce duplicate business effects.

**Q16. Which metrics are useful during this incident?**

NumberOfMessagesReceived, ApproximateNumberOfMessagesNotVisible, NumberOfMessagesDeleted, and ApproximateAgeOfOldestMessage.

**Q17. Why is DeleteMessage important?**

It removes successfully processed messages so they do not remain available for retries.

**Q18. Why should consumers use the latest receipt handle?**

A message may receive a new handle on each delivery, and older handles may no longer be valid for deletion.

**Q19. What is the difference between duplicate delivery and duplicate processing?**

Duplicate delivery means the same message is received more than once. Duplicate processing occurs when the application executes the business operation more than once.

**Q20. How would you explain this lab in an interview?**

I created an Amazon SQS Standard queue and established a healthy messaging baseline.

I then intentionally changed the visibility timeout from 60 seconds to five seconds while simulating an order-processing task that required ten seconds.

After Worker A received the message, I allowed the visibility timeout to expire and reproduced another receive of the same MessageId through Worker B.

I investigated the queue configuration, receipt handles, and ApproximateReceiveCount to identify the root cause.

Next, I restored the visibility timeout to 60 seconds and verified that a second consumer did not normally receive the same message during the processing window.

I also used ChangeMessageVisibility to extend an in-flight message's visibility for a longer-running task.

Finally, I reviewed CloudWatch monitoring, IAM security, idempotency considerations, and resource cleanup.

This lab demonstrated practical SQS visibility timeout troubleshooting, duplicate-delivery investigation, and production-style remediation.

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
│   └── README.md
│
├── 04-visibility-timeout-misconfiguration/
│   ├── README.md
│   ├── .gitignore
│   ├── lab04-resources.env
│   │
│   └── evidence/
│       ├── healthy-queue-attributes.json
│       ├── baseline-send.json
│       ├── baseline-receive.json
│       ├── faulty-queue-attributes.json
│       ├── fault-send.json
│       ├── worker-a-receive.json
│       ├── worker-b-receive.json
│       ├── fault-investigation.json
│       ├── remediated-queue-attributes.json
│       ├── recovery-send.json
│       ├── recovery-worker-a.json
│       ├── recovery-worker-b.json
│       ├── extension-send.json
│       ├── extension-receive.json
│       ├── extension-worker-b.json
│       ├── inflight-cloudwatch.json
│       └── received-cloudwatch.json
│
├── 05-messages-processed-multiple-times/
├── 06-dlq-not-receiving-messages/
├── 07-fifo-message-deduplication/
├── 08-lambda-sqs-event-source-failure/
├── 09-poison-message-investigation/
└── 10-queue-backlog-processing-delay/
```

This represents the planned local structure after performing the lab.

### Recommended Public GitHub Structure

```text
04-visibility-timeout-misconfiguration/
├── README.md
└── .gitignore
```

### File Descriptions

| File | Purpose |
|---|---|
| README.md | Production troubleshooting documentation |
| .gitignore | Excludes local evidence and variables |
| lab04-resources.env | AWS resource variables |
| healthy-queue-attributes.json | Initial healthy settings |
| baseline-send.json | Healthy producer verification |
| baseline-receive.json | Healthy consumer verification |
| faulty-queue-attributes.json | Five-second fault configuration |
| fault-send.json | ORD-4001 send evidence |
| worker-a-receive.json | First receive |
| worker-b-receive.json | Second receive |
| fault-investigation.json | Queue attributes during incident |
| remediated-queue-attributes.json | Corrected configuration |
| recovery-send.json | ORD-4002 send evidence |
| recovery-worker-a.json | Healthy first receive |
| recovery-worker-b.json | Verification of no premature redelivery |
| extension-send.json | ORD-4003 send evidence |
| extension-receive.json | Initial short-timeout receive |
| extension-worker-b.json | Visibility extension verification |
| inflight-cloudwatch.json | In-flight message monitoring |
| received-cloudwatch.json | Receive activity monitoring |

### Recommended Root `.gitignore`

```gitignore
# SQS Lab 04
04-visibility-timeout-misconfiguration/evidence/
04-visibility-timeout-misconfiguration/lab04-resources.env

# Local environment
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

Do not commit unreviewed logs, receipt handles, AWS credentials, or sensitive application data.

---

## 30. Lessons Learned and Final Outcome

### Lessons Learned

This lab demonstrates how an improperly configured Amazon SQS visibility timeout can create duplicate message delivery.

We created an SQS Standard queue with a 60-second visibility timeout and verified successful baseline message processing.

Next, we intentionally changed the timeout to five seconds.

We then sent ORD-4001 and simulated a task requiring ten seconds to process.

Because the visibility timeout expired before processing finished, the message became available again.

Worker B received the same MessageId.

We investigated the MessageId, receipt handles, ApproximateReceiveCount, and queue configuration to identify the root cause.

We corrected the visibility timeout to 60 seconds and verified the new behavior using ORD-4002.

Next, we simulated a long-running task with ORD-4003 and used ChangeMessageVisibility to extend its visibility timeout.

Finally, we reviewed production heartbeat patterns, idempotency, IAM security, CloudWatch monitoring, cost considerations, and resource cleanup.

### Key Lessons

- Visibility timeout must account for processing duration.
- A timeout that is too short can cause premature message redelivery.
- SQS Standard queues support at-least-once delivery.
- The same MessageId can be received multiple times.
- Receipt handles can differ between receives.
- ApproximateReceiveCount helps investigate redelivery.
- SetQueueAttributes changes the queue default.
- ChangeMessageVisibility modifies an in-flight message's visibility.
- Idempotency remains essential.
- Visibility timeout should not be treated as a distributed lock.
- CloudWatch can help identify operational symptoms.
- Reliable consumers must handle processing failures safely.

### Skills Demonstrated

- Amazon SQS.
- Standard queue operations.
- Visibility timeout troubleshooting.
- AWS CLI v2.
- WSL2 Ubuntu.
- Linux Bash.
- AWS STS.
- IAM permissions.
- SendMessage.
- ReceiveMessage.
- DeleteMessage.
- SetQueueAttributes.
- ChangeMessageVisibility.
- GetQueueAttributes.
- MessageId investigation.
- Receipt-handle analysis.
- ApproximateReceiveCount.
- Duplicate-delivery investigation.
- Long-running message processing.
- Visibility heartbeats.
- Consumer idempotency.
- CloudWatch metrics.
- Root cause analysis.
- Production remediation.
- AWS cost management.
- Resource cleanup.

### Final Outcome

| Item | Expected Result |
|---|---|
| Incident ID | INC-SQS-004 |
| Scenario | Visibility Timeout Misconfiguration |
| Region | us-east-1 |
| Queue | sqs-lab04-orders |
| Queue Type | Standard |
| Healthy Baseline Timeout | 60 seconds |
| Faulty Timeout | 5 seconds |
| Processing Duration | 10 seconds |
| Fault Message | ORD-4001 |
| Fault Symptom | Duplicate receipt |
| Root Cause | Premature visibility expiration |
| Corrected Timeout | 60 seconds |
| Recovery Message | ORD-4002 |
| Advanced Test Message | ORD-4003 |
| Visibility Extension | 40 seconds |
| Receive Count | Investigated |
| Receipt Handles | Compared |
| CloudWatch | Reviewed |
| IAM Security | Reviewed |
| Idempotency | Recommended |
| Cleanup | Queue deleted |
| Incident Status | Resolved upon successful verification |

**Key Takeaway:** A properly configured visibility timeout reduces premature SQS redelivery, but production applications must still implement idempotent processing, safe message deletion, retry handling, and appropriate monitoring.

---

## Official AWS Documentation

- [Amazon SQS Developer Guide](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/welcome.html)
- [Amazon SQS Visibility Timeout](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html)
- [Processing Messages in a Timely Manner](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/best-practices-processing-messages-timely-manner.html)
- [AWS CLI — CreateQueue](https://docs.aws.amazon.com/cli/latest/reference/sqs/create-queue.html)
- [AWS CLI — SetQueueAttributes](https://docs.aws.amazon.com/cli/latest/reference/sqs/set-queue-attributes.html)
- [AWS CLI — GetQueueAttributes](https://docs.aws.amazon.com/cli/latest/reference/sqs/get-queue-attributes.html)
- [AWS CLI — SendMessage](https://docs.aws.amazon.com/cli/latest/reference/sqs/send-message.html)
- [AWS CLI — ReceiveMessage](https://docs.aws.amazon.com/cli/latest/reference/sqs/receive-message.html)
- [AWS CLI — ChangeMessageVisibility](https://docs.aws.amazon.com/cli/latest/reference/sqs/change-message-visibility.html)
- [AWS CLI — DeleteMessage](https://docs.aws.amazon.com/cli/latest/reference/sqs/delete-message.html)
- [Amazon SQS CloudWatch Metrics](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-available-cloudwatch-metrics.html)
- [Amazon SQS Pricing](https://aws.amazon.com/sqs/pricing/)