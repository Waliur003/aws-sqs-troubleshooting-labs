# Lab 06 — Amazon SQS Dead-Letter Queue Not Receiving Messages

**Production-Style AWS Cloud Engineering & Cloud Security Engineering Troubleshooting**

## Overview

This lab demonstrates how to troubleshoot an Amazon SQS dead-letter queue (DLQ) that does not receive messages after repeated consumer processing failures.

Amazon Simple Queue Service (SQS) is a fully managed messaging service commonly used for asynchronous communication, microservices integration, background processing, and event-driven architectures.

In production systems, some messages cannot be processed successfully because of invalid payloads, application bugs, unsupported data formats, or downstream failures.

These messages are sometimes called **poison messages**.

Without proper failure handling, poison messages can repeatedly return to the source queue and consume application processing resources.

Amazon SQS supports dead-letter queues, which isolate messages that have exceeded a configured receive threshold.

However, creating a DLQ alone does not activate automatic message redrive.

The source queue must contain a valid `RedrivePolicy` specifying:

- `deadLetterTargetArn` — the destination DLQ ARN.
- `maxReceiveCount` — the receive threshold used for redrive.

The DLQ can also use a `RedriveAllowPolicy` to restrict which source queues are permitted to designate it as their dead-letter destination.

In this lab, we create two SQS Standard queues:

- Source queue: `sqs-lab06-orders`
- Dead-letter queue: `sqs-lab06-orders-dlq`

We intentionally leave the source queue without a RedrivePolicy.

Next, we send a poison message named `ORD-6001` and simulate repeated consumer failures by receiving it without deleting it.

We confirm that the message remains associated with the source queue while the DLQ receives nothing.

After identifying the root cause, we configure a restrictive DLQ RedriveAllowPolicy and a source queue RedrivePolicy with `maxReceiveCount=3`.

We then send a new poison message named `ORD-6002`, simulate repeated processing failures, and verify that SQS automatically moves the message to the DLQ.

Finally, we inspect queue metrics, analyze security and operational risks, document the incident, and safely delete the temporary AWS resources.

### Key Learning Outcome

**A dead-letter queue does not automatically receive failed messages merely because it exists. The source queue must have a valid redrive policy, and the message must satisfy the configured receive-count conditions.**

---

## 01. Incident Metadata

| Item | Configuration |
|---|---|
| Incident ID | INC-SQS-006 |
| Lab Name | Dead-Letter Queue Not Receiving Messages |
| Difficulty | Intermediate |
| Primary AWS Service | Amazon SQS |
| Supporting Services | AWS IAM, STS, CloudWatch |
| AWS Region | `us-east-1` |
| Operating System | WSL2 Ubuntu |
| Tools | AWS CLI v2, Bash, jq |
| Source Queue | `sqs-lab06-orders` |
| Dead-Letter Queue | `sqs-lab06-orders-dlq` |
| Queue Type | Standard |
| Source Visibility Timeout | 10 seconds |
| Per-Receive Visibility Timeout | 2 seconds |
| Source Receive Wait Time | 5 seconds |
| DLQ Message Retention | 14 days |
| Fault Injection | Missing RedrivePolicy |
| Fault Message | `ORD-6001` |
| Recovery Message | `ORD-6002` |
| Recovery maxReceiveCount | 3 |
| Remediation | Configure RedrivePolicy |
| Security Control | Restrictive RedriveAllowPolicy |
| Verification | Receive failed message from DLQ |
| Project Tag | SQS-Troubleshooting-Lab06 |
| Cleanup | Delete both SQS queues |

---

## 02. Production Incident Scenario

### Business Context

An e-commerce company uses Amazon SQS to process customer orders asynchronously.

The order-processing architecture consists of:

1. An application producing order messages.
2. An SQS source queue storing messages.
3. Background consumers processing orders.
4. A dead-letter queue intended to isolate repeatedly failing messages.

The application team expects messages that repeatedly fail processing to eventually move to the DLQ.

### Expected Architecture

```text
                 Order Application
                         |
                         v
                    SendMessage
                         |
                         v
                   Source Queue
                         |
                         v
                   Order Consumer
                         |
                +--------+--------+
                |                 |
                v                 v
             Success            Failure
                |                 |
                v                 v
           DeleteMessage      Retry Message
                                  |
                                  v
                         Receive Threshold
                              Exceeded
                                  |
                                  v
                           Dead-Letter Queue
                                  |
                                  v
                         Engineering Review
```

### Production Failure

A security and reliability team creates a DLQ to capture invalid orders.

However, the source queue's RedrivePolicy is accidentally omitted during deployment.

As a result:

- The source queue receives messages successfully.
- Consumers repeatedly attempt processing.
- Invalid messages continue failing.
- Visibility timeouts expire.
- Messages become available again.
- The DLQ remains empty.

The team initially suspects that Amazon SQS dead-letter processing is malfunctioning.

The Cloud Engineer investigates and discovers that the DLQ exists, but the source queue has no configuration linking it to the DLQ.

### Production Symptoms

- SendMessage succeeds.
- Consumer processing repeatedly fails.
- ApproximateReceiveCount increases.
- Messages remain available for additional source-queue receives.
- The DLQ reports no visible messages.
- No RedrivePolicy exists on the source queue.
- Failed messages are not automatically isolated.

### Potential Business Impact

- Repeated processing failures.
- Increased queue request volume.
- Consumer resource exhaustion.
- Delayed processing of valid orders.
- Higher operational costs.
- Increased troubleshooting effort.
- Uncontrolled message retries.
- Failure to isolate poison messages.

### Incident Objective

Identify why failed messages are not reaching the DLQ and restore automatic redrive while maintaining appropriate queue security.

---

## 03. AWS Architecture

### Broken Architecture

```text
                 Order Producer
                       |
                       v
                  SendMessage
                       |
                       v
                 Source Queue
                       |
                       v
                  Poison Message
                       |
                       v
                  Consumer Fails
                       |
                       v
                Message Not Deleted
                       |
                       v
                Visibility Expires
                       |
                       v
                 Message Retried
                       |
                       v
                  Consumer Fails
                       |
                       v
              RedrivePolicy Missing
                       |
                       X
                Dead-Letter Queue
                   Remains Empty
```

### Recovered Architecture

```text
                  Order Producer
                        |
                        v
                   Source Queue
                        |
                        v
                    ORD-6002
                        |
                        v
                  Consumer Receives
                        |
                        v
                 Processing Failure
                        |
                        v
                   Message Retried
                        |
                        v
                  Receive Threshold
                      Exceeded
                        |
                        v
                  RedrivePolicy
                        |
                        v
                  Dead-Letter Queue
                        |
                        v
                 Poison Message
                    Isolated
                        |
                        v
                Engineer Investigates
```

### AWS Components

| Component | Purpose |
|---|---|
| SQS Source Queue | Receives application messages |
| SQS Dead-Letter Queue | Stores messages that exceed the source queue's retry threshold |
| RedrivePolicy | Configures destination DLQ and receive threshold |
| RedriveAllowPolicy | Restricts which source queues can use a DLQ |
| SendMessage | Publishes messages |
| ReceiveMessage | Retrieves messages |
| GetQueueAttributes | Inspects queue configuration |
| SetQueueAttributes | Configures redrive policies |
| DeleteMessage | Deletes successfully processed messages |
| AWS STS | Verifies AWS identity |
| IAM | Controls queue access |
| CloudWatch | Monitors message activity |
| AWS CLI | Investigates and remediates the incident |
| Bash | Automates processing-failure simulations |
| jq | Generates and validates JSON |

---

## 04. Understanding Dead-Letter Queues

A dead-letter queue stores messages that could not be processed successfully after repeated receives.

### Example

```text
            Application
                |
                v
            Source Queue
                |
                v
            Consumer
                |
                v
         Processing Fails
                |
                v
          Message Retried
                |
                v
       Receive Count Exceeded
                |
                v
          Dead-Letter Queue
```

### Benefits

- Isolates problematic messages.
- Reduces repeated processing of poison messages.
- Supports debugging and incident investigation.
- Protects normal application processing.
- Enables controlled message recovery.
- Improves operational visibility.

### Important Limitation

A DLQ does not automatically fix:

- Invalid message payloads.
- Application bugs.
- Missing permissions.
- Database failures.
- External service outages.
- Non-idempotent processing.

The underlying cause must still be investigated.

---

## 05. Understanding RedrivePolicy

The RedrivePolicy is configured on the source queue.

It defines when and where SQS should move repeatedly received messages.

### Example

```json
{
  "deadLetterTargetArn": "arn:aws:sqs:us-east-1:123456789012:sqs-lab06-orders-dlq",
  "maxReceiveCount": 3
}
```

The account number is illustrative.

### Policy Fields

| Field | Description |
|---|---|
| deadLetterTargetArn | Destination DLQ ARN |
| maxReceiveCount | Receive threshold for automatic redrive |

### Message Retry Workflow

```text
Source Queue
     |
     v
Receive Attempt 1
     |
     v
Processing Failure
     |
     v
Receive Attempt 2
     |
     v
Processing Failure
     |
     v
Receive Attempt 3
     |
     v
Processing Failure
     |
     v
Threshold Exceeded
     |
     v
Message Eligible for DLQ Transfer
```

### Important Detail

SQS redrive is not necessarily immediate when the configured receive threshold is reached.

The message must exceed the applicable threshold, and the movement can be asynchronous.

A troubleshooting test should verify the actual DLQ message instead of assuming redrive occurred after a particular command.

---

## 06. Understanding RedriveAllowPolicy

The RedriveAllowPolicy is configured on the DLQ.

It controls which source queues are allowed to designate that queue as their dead-letter destination.

### Supported Permissions

| Value | Meaning |
|---|---|
| allowAll | Allow eligible source queues |
| denyAll | Do not allow source queues to designate this DLQ |
| byQueue | Allow explicitly listed source queue ARNs |

### Lab Configuration

We use:

```json
{
  "redrivePermission": "byQueue",
  "sourceQueueArns": [
    "arn:aws:sqs:us-east-1:123456789012:sqs-lab06-orders"
  ]
}
```

### Security Benefit

The policy restricts DLQ designation to the intended source queue.

This reduces the risk of other queues unexpectedly using the DLQ as a destination.

### RedrivePolicy vs. RedriveAllowPolicy

| Feature | RedrivePolicy | RedriveAllowPolicy |
|---|---|---|
| Configured On | Source queue | DLQ |
| Main Purpose | Defines destination and threshold | Controls permitted source queues |
| Contains DLQ ARN | Yes | No |
| Contains Source ARN | No | Yes for byQueue |
| Contains maxReceiveCount | Yes | No |

### Key Lesson

These policies serve different purposes and are not interchangeable.

---

## 07. Understanding Poison Messages

A poison message is a message that repeatedly prevents successful processing.

### Example

```json
{
  "order_id": "ORD-6001",
  "status": "INVALID",
  "reason": "MISSING_PAYMENT_TOKEN"
}
```

The payload in this lab is fabricated.

### Common Causes

- Missing required fields.
- Invalid JSON structure.
- Unsupported message version.
- Incorrect data types.
- Business validation failures.
- Consumer application bugs.
- Downstream processing errors.

### Poison Message Lifecycle

```text
Poison Message
      |
      v
Consumer Receives
      |
      v
Processing Fails
      |
      v
Message Not Deleted
      |
      v
Visibility Expires
      |
      v
Message Retried
      |
      v
Receive Threshold Exceeded
      |
      v
Dead-Letter Queue
```

### Important Principle

A consumer application error does not directly trigger SQS redrive.

The message must remain unacknowledged and satisfy the source queue's configured redrive conditions.

---

## 08. Understanding Receive Counts and Visibility

When a consumer receives a message, SQS makes it temporarily invisible.

If the consumer does not delete it, the message can become available again after visibility timeout expiration.

### Lab Example

```text
VisibilityTimeout = 2 seconds
```

The failure simulation repeatedly calls ReceiveMessage without deleting the returned message.

### ApproximateReceiveCount

This message system attribute provides information about how many times the message has been received.

Example:

```text
Receive 1 → ApproximateReceiveCount = 1

Receive 2 → ApproximateReceiveCount = 2

Receive 3 → ApproximateReceiveCount = 3
```

The receive count is used in determining DLQ eligibility.

### Important Distinction

Visibility timeout controls when a message becomes available again.

maxReceiveCount controls when repeated receives make the message eligible for DLQ movement.

These are separate configurations.

---

## 09. Prerequisites and Safety

### Required Tools

- AWS CLI v2.
- WSL2 Ubuntu.
- Bash.
- jq.
- AWS credentials.
- Permission to create and manage dedicated SQS queues.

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

These are relevant actions, not a complete IAM policy.

### Safety Rules

- Use only dedicated Lab 06 queues.
- Avoid modifying production queues.
- Verify account and Region.
- Use fabricated message bodies.
- Do not include customer credentials.
- Keep receive loops bounded.
- Do not manually delete poison messages before capturing the fault evidence.
- Verify both queue tags before cleanup.
- Keep raw evidence private unless reviewed.

### Project Tag

```text
Project = SQS-Troubleshooting-Lab06
```

---

## 10. Prepare WSL2 Ubuntu

### Step 1 — Create Lab Directory

```bash
cd ~/aws-sqs-troubleshooting-labs

mkdir -p 06-dlq-not-receiving-messages

cd 06-dlq-not-receiving-messages

mkdir -p evidence
```

### Step 2 — Verify Tools

```bash
aws --version
jq --version
```

### Step 3 — Install jq if Necessary

```bash
sudo apt update
sudo apt install -y jq
```

### Step 4 — Verify AWS Authentication

```bash
aws sts get-caller-identity
```

### Step 5 — Configure Variables

```bash
export AWS_REGION="us-east-1"
export AWS_DEFAULT_REGION="$AWS_REGION"
export AWS_PAGER=""

export ACCOUNT_ID=$(aws sts get-caller-identity \
  --query Account \
  --output text)

export SOURCE_QUEUE_NAME="sqs-lab06-orders"

export DLQ_NAME="sqs-lab06-orders-dlq"

export PROJECT_TAG="SQS-Troubleshooting-Lab06"

export SOURCE_QUEUE_ARN="arn:aws:sqs:${AWS_REGION}:${ACCOUNT_ID}:${SOURCE_QUEUE_NAME}"

export DLQ_ARN="arn:aws:sqs:${AWS_REGION}:${ACCOUNT_ID}:${DLQ_NAME}"
```

### Step 6 — Verify Configuration

```bash
echo "$AWS_REGION"
echo "$ACCOUNT_ID"
echo "$SOURCE_QUEUE_ARN"
echo "$DLQ_ARN"
```

### Step 7 — Create `.gitignore`

```bash
cat > .gitignore <<'EOF'
evidence/
lab06-resources.env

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

## 11. Verify AWS Account and Existing Resources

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

### Step 3 — Check Source Queue

```bash
aws sqs get-queue-url \
  --queue-name "$SOURCE_QUEUE_NAME" \
  --region "$AWS_REGION"
```

Expected for a new lab:

```text
QueueDoesNotExist
```

### Step 4 — Check DLQ

```bash
aws sqs get-queue-url \
  --queue-name "$DLQ_NAME" \
  --region "$AWS_REGION"
```

Expected:

```text
QueueDoesNotExist
```

If either queue already exists, verify that it belongs to this disposable lab before modifying it.

---

## 12. Create the Source Queue

### Step 1 — Create Queue

```bash
aws sqs create-queue \
  --queue-name "$SOURCE_QUEUE_NAME" \
  --attributes \
    VisibilityTimeout=10,ReceiveMessageWaitTimeSeconds=5 \
  --tags "Project=$PROJECT_TAG" \
  --region "$AWS_REGION"
```

### Step 2 — Retrieve Queue URL

```bash
export SOURCE_QUEUE_URL=$(aws sqs get-queue-url \
  --queue-name "$SOURCE_QUEUE_NAME" \
  --query QueueUrl \
  --output text \
  --region "$AWS_REGION")
```

### Step 3 — Verify URL

```bash
echo "$SOURCE_QUEUE_URL"
```

Expected structure:

```text
https://sqs.us-east-1.amazonaws.com/ACCOUNT_ID/sqs-lab06-orders
```

### Step 4 — Inspect Queue

```bash
aws sqs get-queue-attributes \
  --queue-url "$SOURCE_QUEUE_URL" \
  --attribute-names All \
  --region "$AWS_REGION"
```

### Step 5 — Save Baseline

```bash
aws sqs get-queue-attributes \
  --queue-url "$SOURCE_QUEUE_URL" \
  --attribute-names All \
  --region "$AWS_REGION" \
  > evidence/source-queue-baseline.json
```

---

## 13. Create the Dead-Letter Queue

### Step 1 — Create DLQ

```bash
aws sqs create-queue \
  --queue-name "$DLQ_NAME" \
  --attributes \
    MessageRetentionPeriod=1209600,VisibilityTimeout=30 \
  --tags "Project=$PROJECT_TAG" \
  --region "$AWS_REGION"
```

The configured retention period is 14 days.

### Step 2 — Retrieve DLQ URL

```bash
export DLQ_URL=$(aws sqs get-queue-url \
  --queue-name "$DLQ_NAME" \
  --query QueueUrl \
  --output text \
  --region "$AWS_REGION")
```

### Step 3 — Verify DLQ

```bash
aws sqs get-queue-attributes \
  --queue-url "$DLQ_URL" \
  --attribute-names QueueArn MessageRetentionPeriod \
  --region "$AWS_REGION"
```

### Step 4 — Verify Both URLs

```bash
echo "Source queue: $SOURCE_QUEUE_URL"

echo "Dead-letter queue: $DLQ_URL"
```

### Step 5 — Save DLQ Evidence

```bash
aws sqs get-queue-attributes \
  --queue-url "$DLQ_URL" \
  --attribute-names All \
  --region "$AWS_REGION" \
  > evidence/dlq-baseline.json
```

### Initial Architecture

```text
Source Queue                 Dead-Letter Queue
     |                               |
     |                               |
     +------ No RedrivePolicy -------X
```

The queues exist but are not yet connected.

---

## 14. Fault Injection — Missing RedrivePolicy

### Fault Description

The source queue does not have a RedrivePolicy.

A DLQ exists, but SQS has not been configured to transfer failed source messages into it.

### Step 1 — Inspect RedrivePolicy

```bash
aws sqs get-queue-attributes \
  --queue-url "$SOURCE_QUEUE_URL" \
  --attribute-names RedrivePolicy \
  --region "$AWS_REGION"
```

Expected: no RedrivePolicy attribute.

### Step 2 — Save Evidence

```bash
aws sqs get-queue-attributes \
  --queue-url "$SOURCE_QUEUE_URL" \
  --attribute-names RedrivePolicy \
  --region "$AWS_REGION" \
  > evidence/missing-redrive-policy.json
```

### Step 3 — Validate Absence

```bash
jq -e '
  (.Attributes.RedrivePolicy // null) == null
' evidence/missing-redrive-policy.json
```

Expected:

```text
true
```

### Initial Fault Finding

| Component | State |
|---|---|
| Source queue | Exists |
| DLQ | Exists |
| RedrivePolicy | Missing |
| DLQ destination configured | No |
| Automatic source-to-DLQ transfer | Not configured |

---

## 15. Send Poison Message ORD-6001

### Step 1 — Send Message

```bash
aws sqs send-message \
  --queue-url "$SOURCE_QUEUE_URL" \
  --message-body '{"order_id":"ORD-6001","status":"INVALID","reason":"MISSING_PAYMENT_TOKEN"}' \
  --region "$AWS_REGION" \
  > evidence/poison-message-send.json
```

### Step 2 — Verify MessageId

```bash
jq -e '.MessageId != null' \
  evidence/poison-message-send.json
```

Expected:

```text
true
```

### Step 3 — Save MessageId

```bash
export POISON_MESSAGE_ID=$(jq -r \
  '.MessageId' \
  evidence/poison-message-send.json)

echo "$POISON_MESSAGE_ID"
```

### Step 4 — Inspect Source Queue

```bash
aws sqs get-queue-attributes \
  --queue-url "$SOURCE_QUEUE_URL" \
  --attribute-names \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesNotVisible \
  --region "$AWS_REGION"
```

Expected: the message is available or otherwise accounted for by the approximate queue state.

---

## 16. Simulate Repeated Consumer Failures

### Fault Workflow

```text
ORD-6001
    |
    v
Receive Attempt 1
    |
    v
Processing Failure
    |
    v
Do Not Delete
    |
    v
Visibility Expires
    |
    v
Receive Attempt 2
    |
    v
Processing Failure
    |
    v
Do Not Delete
    |
    v
Visibility Expires
    |
    v
Receive Attempt 3
    |
    v
Processing Failure
```

### Step 1 — Create `simulate-failures.sh`

```bash
cat > simulate-failures.sh <<'EOF'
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
EOF

chmod +x simulate-failures.sh
```

### Step 2 — Execute Script

```bash
./simulate-failures.sh
```

### Expected Output

```text
Failed processing attempt 1
ReceiveCount: 1

Failed processing attempt 2
ReceiveCount: 2

Failed processing attempt 3
ReceiveCount: 3
```

The exact output includes MessageIds and the message body.

### Step 3 — Verify Same MessageId

```bash
jq -r '.Messages[0].MessageId' \
  evidence/fault-receive-*.json
```

Expected: the same MessageId on all three receives.

### Step 4 — Verify Receive Counts

```bash
jq -r \
  '.Messages[0].Attributes.ApproximateReceiveCount' \
  evidence/fault-receive-*.json
```

Expected in the isolated test:

```text
1
2
3
```

### Fault Result

The message has repeatedly failed processing but has not moved automatically to the DLQ because the source queue lacks a RedrivePolicy.

---

## 17. Investigate Source Queue and DLQ

### Step 1 — Inspect Source Queue

```bash
aws sqs get-queue-attributes \
  --queue-url "$SOURCE_QUEUE_URL" \
  --attribute-names \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesNotVisible \
    RedrivePolicy \
  --region "$AWS_REGION" \
  > evidence/source-after-failures.json
```

### Step 2 — Inspect DLQ

```bash
aws sqs get-queue-attributes \
  --queue-url "$DLQ_URL" \
  --attribute-names \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesNotVisible \
  --region "$AWS_REGION" \
  > evidence/dlq-after-failures.json
```

### Step 3 — Review Evidence

```bash
jq . evidence/source-after-failures.json

jq . evidence/dlq-after-failures.json
```

### Step 4 — Poll DLQ

```bash
aws sqs receive-message \
  --queue-url "$DLQ_URL" \
  --max-number-of-messages 1 \
  --wait-time-seconds 5 \
  --region "$AWS_REGION" \
  > evidence/dlq-empty-receive.json
```

### Step 5 — Verify DLQ Empty

```bash
jq -e '
  (.Messages // [] | length) == 0
' evidence/dlq-empty-receive.json
```

Expected:

```text
true
```

### Step 6 — Confirm Poison Message Remains in Source

```bash
aws sqs receive-message \
  --queue-url "$SOURCE_QUEUE_URL" \
  --max-number-of-messages 1 \
  --wait-time-seconds 10 \
  --visibility-timeout 2 \
  --message-system-attribute-names All \
  --region "$AWS_REGION" \
  > evidence/source-still-has-poison.json
```

### Step 7 — Verify MessageId

```bash
jq -e \
  --arg id "$POISON_MESSAGE_ID" \
  '.Messages[0].MessageId == $id' \
  evidence/source-still-has-poison.json
```

Expected:

```text
true
```

### Investigation Findings

| Check | Finding |
|---|---|
| Source queue | Healthy |
| DLQ | Exists |
| SendMessage | Successful |
| Poison message receives | Repeated |
| Message deletion | Intentionally omitted |
| RedrivePolicy | Missing |
| DLQ ReceiveMessage | Empty |
| Root cause | Missing source-to-DLQ configuration |

---

## 18. Root Cause Analysis

### Primary Root Cause

The source queue had no RedrivePolicy.

The existence of a separate DLQ did not activate automatic movement of failed messages.

### Five Whys

**Why 1 — Why did the DLQ remain empty?**

SQS did not transfer the poison message.

**Why 2 — Why did SQS not transfer the message?**

The source queue had no RedrivePolicy.

**Why 3 — Why did repeated receives not trigger automatic redrive?**

The source queue had no configured dead-letter destination or receive threshold.

**Why 4 — Why was the missing configuration not detected?**

The simulated deployment checked queue existence but did not validate the message-failure workflow.

**Why 5 — How can the problem be prevented?**

Use infrastructure as code, validate queue redrive configuration, and test that a deliberately failing message reaches the DLQ.

### Root Cause Diagram

```text
Source Queue Created
         |
         v
DLQ Created
         |
         v
RedrivePolicy Not Configured
         |
         v
Poison Message Sent
         |
         v
Repeated Processing Failures
         |
         v
Receive Count Increases
         |
         v
No Redrive Destination
         |
         v
DLQ Remains Empty
```

### Root Cause Summary

| Field | Finding |
|---|---|
| AWS Service | Amazon SQS |
| Faulty Resource | Source queue |
| Missing Attribute | RedrivePolicy |
| Failed Behavior | Automatic DLQ transfer |
| Application Processing | Repeated failures |
| Root Cause | Missing redrive configuration |
| Remediation | Configure compatible source and DLQ policies |

---

## 19. Remediation — Configure RedriveAllowPolicy

### Remediation Objective

Restrict the DLQ to accept designation from the intended Lab 06 source queue.

### Step 1 — Generate Allow Policy

```bash
jq -n \
  --arg arn "$SOURCE_QUEUE_ARN" \
  '{
    redrivePermission: "byQueue",
    sourceQueueArns: [$arn]
  }' > dlq-redrive-allow-policy.json
```

### Step 2 — Inspect Policy

```bash
jq . dlq-redrive-allow-policy.json
```

### Step 3 — Generate Attribute Document

```bash
jq -n \
  --arg policy "$(jq -c . dlq-redrive-allow-policy.json)" \
  '{RedriveAllowPolicy: $policy}' \
  > dlq-allow-attributes.json
```

### Step 4 — Apply Policy

```bash
aws sqs set-queue-attributes \
  --queue-url "$DLQ_URL" \
  --attributes file://dlq-allow-attributes.json \
  --region "$AWS_REGION"
```

### Step 5 — Verify

```bash
aws sqs get-queue-attributes \
  --queue-url "$DLQ_URL" \
  --attribute-names RedriveAllowPolicy \
  --query Attributes.RedriveAllowPolicy \
  --output text \
  --region "$AWS_REGION" \
  | jq .
```

### Expected Configuration

```text
redrivePermission = byQueue

sourceQueueArns = Lab 06 source queue ARN
```

### Security Finding

The DLQ is configured to permit the intended source queue to designate it as a dead-letter destination.

---

## 20. Remediation — Configure Source RedrivePolicy

### Step 1 — Create Source Redrive Policy

```bash
jq -n \
  --arg arn "$DLQ_ARN" \
  '{
    deadLetterTargetArn: $arn,
    maxReceiveCount: 3
  }' > source-redrive-policy.json
```

### Step 2 — Inspect

```bash
jq . source-redrive-policy.json
```

### Expected Structure

```json
{
  "deadLetterTargetArn": "arn:aws:sqs:us-east-1:123456789012:sqs-lab06-orders-dlq",
  "maxReceiveCount": 3
}
```

The account number is illustrative.

### Step 3 — Generate Attributes Document

```bash
jq -n \
  --arg policy "$(jq -c . source-redrive-policy.json)" \
  '{RedrivePolicy: $policy}' \
  > source-redrive-attributes.json
```

### Step 4 — Apply RedrivePolicy

```bash
aws sqs set-queue-attributes \
  --queue-url "$SOURCE_QUEUE_URL" \
  --attributes file://source-redrive-attributes.json \
  --region "$AWS_REGION"
```

### Step 5 — Verify Applied Policy

```bash
aws sqs get-queue-attributes \
  --queue-url "$SOURCE_QUEUE_URL" \
  --attribute-names RedrivePolicy \
  --query Attributes.RedrivePolicy \
  --output text \
  --region "$AWS_REGION" \
  | jq .
```

### Step 6 — Save Evidence

```bash
aws sqs get-queue-attributes \
  --queue-url "$SOURCE_QUEUE_URL" \
  --attribute-names RedrivePolicy \
  --region "$AWS_REGION" \
  > evidence/remediated-redrive-policy.json
```

### Important Detail

Queue attribute updates may take up to approximately 60 seconds to propagate.

For this lab, `maxReceiveCount=3` allows the failure scenario to be reproduced quickly.

In production, choose the threshold according to workload requirements and retry behavior.

---

## 21. Prepare a Clean Recovery Test

The original poison message already has multiple receives.

After enabling redrive, it might become eligible for movement to the DLQ.

To reduce confusion, we use a new test message for recovery verification.

### Step 1 — Attempt to Receive Original Message

```bash
aws sqs receive-message \
  --queue-url "$SOURCE_QUEUE_URL" \
  --max-number-of-messages 1 \
  --wait-time-seconds 10 \
  --visibility-timeout 30 \
  --region "$AWS_REGION" \
  > evidence/original-poison-cleanup.json
```

### Step 2 — Check Original Order ID

```bash
jq '
  .Messages[]?
  | {
      MessageId,
      Body
    }
' evidence/original-poison-cleanup.json
```

### Step 3 — Delete Only the Original Test Message

```bash
ORIGINAL_RECEIPT=$(jq -r \
  '.Messages[]?
   | select((.Body | fromjson | .order_id) == "ORD-6001")
   | .ReceiptHandle' \
  evidence/original-poison-cleanup.json)

if [[ -n "$ORIGINAL_RECEIPT" ]]; then

  aws sqs delete-message \
    --queue-url "$SOURCE_QUEUE_URL" \
    --receipt-handle "$ORIGINAL_RECEIPT" \
    --region "$AWS_REGION"

  echo "Original test message deleted."

else
  echo "Original message not returned from source."
fi
```

If the original message has already reached the DLQ, leave it there until the recovery test is complete.

### Step 4 — Send New Poison Message ORD-6002

```bash
aws sqs send-message \
  --queue-url "$SOURCE_QUEUE_URL" \
  --message-body '{"order_id":"ORD-6002","status":"INVALID","reason":"INVALID_ORDER_SCHEMA"}' \
  --region "$AWS_REGION" \
  > evidence/recovery-poison-send.json
```

### Step 5 — Capture MessageId

```bash
export RECOVERY_MESSAGE_ID=$(jq -r \
  '.MessageId' \
  evidence/recovery-poison-send.json)

echo "$RECOVERY_MESSAGE_ID"
```

### Step 6 — Confirm Redrive Configuration

```bash
aws sqs get-queue-attributes \
  --queue-url "$SOURCE_QUEUE_URL" \
  --attribute-names RedrivePolicy \
  --query Attributes.RedrivePolicy \
  --output text \
  --region "$AWS_REGION" \
  | jq .
```

Expected:

```text
maxReceiveCount = 3

deadLetterTargetArn = Lab 06 DLQ ARN
```

---

## 22. Verify Automatic DLQ Redrive

### Objective

Repeatedly receive ORD-6002 without deleting it until SQS moves it to the DLQ.

### Step 1 — Create `verify-redrive.sh`

```bash
cat > verify-redrive.sh <<'EOF'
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
    [.Messages[]?
     | .Body
     | fromjson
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
  echo "Inspect queue policies and receive counts."
  exit 1
fi
EOF

chmod +x verify-redrive.sh
```

### Step 2 — Execute Recovery Script

```bash
./verify-redrive.sh
```

### Expected Behavior

The script repeatedly receives ORD-6002 from the source queue.

The message is not deleted.

After its receive count exceeds the configured threshold and SQS performs redrive, the script observes ORD-6002 in the DLQ.

The exact loop iteration is not guaranteed.

### Step 3 — Verify DLQ Success Evidence

```bash
jq -e '
  [.Messages[]?
   | .Body
   | fromjson
   | select(.order_id == "ORD-6002")]
  | length > 0
' evidence/dlq-success.json
```

Expected:

```text
true
```

### Step 4 — Inspect the Message

```bash
jq '
  .Messages[]?
  | select((.Body | fromjson | .order_id) == "ORD-6002")
  | {
      MessageId,
      Body,
      Attributes
    }
' evidence/dlq-success.json
```

### Recovery Finding

ORD-6002 has reached the dead-letter queue.

The system can now isolate messages that repeatedly fail processing.

---

## 23. Verify Source and DLQ States

### Step 1 — Inspect Source Queue

```bash
aws sqs get-queue-attributes \
  --queue-url "$SOURCE_QUEUE_URL" \
  --attribute-names \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesNotVisible \
  --region "$AWS_REGION" \
  > evidence/source-after-remediation.json
```

### Step 2 — Inspect DLQ

```bash
aws sqs get-queue-attributes \
  --queue-url "$DLQ_URL" \
  --attribute-names \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesNotVisible \
  --region "$AWS_REGION" \
  > evidence/dlq-after-remediation.json
```

### Step 3 — Review Results

```bash
jq . evidence/source-after-remediation.json

jq . evidence/dlq-after-remediation.json
```

### Important Observation

The DLQ verification script itself receives the recovered message.

Therefore, ORD-6002 may be temporarily in-flight in the DLQ.

The visible-message count may be zero while the not-visible count is positive.

Do not interpret a visible count of zero as proof that redrive failed.

### Strongest Evidence

```text
evidence/dlq-success.json
```

This file contains the actual ReceiveMessage result for the failed order in the DLQ.

---

## 24. Compare Fault and Recovery Results

| Check | Before Remediation | After Remediation |
|---|---|---|
| Source Queue | Exists | Exists |
| DLQ | Exists | Exists |
| Source RedrivePolicy | Missing | Configured |
| DLQ RedriveAllowPolicy | Default | Restricted |
| maxReceiveCount | Not configured | 3 |
| Poison Message | Repeatedly received | Repeatedly received |
| Automatic DLQ Transfer | Not configured | Verified |
| Failed Message Isolation | No | Yes |
| Operational Recovery | Not achieved | Achieved |

### Remediation Summary

The missing source queue RedrivePolicy was identified and corrected.

The DLQ was configured to allow the intended source queue.

A new poison message was repeatedly received without deletion.

SQS automatically moved the message to the DLQ after it satisfied the configured redrive conditions.

### Production Lesson

Do not validate a DLQ only by checking that the queue exists.

Verify the source policy, target ARN, allowed source configuration, receive count, and actual message movement.

---

## 25. CloudWatch Investigation

Amazon SQS publishes operational metrics under the `AWS/SQS` namespace.

### Important Metrics

| Metric | Purpose |
|---|---|
| ApproximateNumberOfMessagesVisible | Available messages |
| ApproximateNumberOfMessagesNotVisible | In-flight messages |
| NumberOfMessagesReceived | Receive activity |
| ApproximateAgeOfOldestMessage | Aging messages |
| NumberOfMessagesSent | Successful SendMessage operations |

### Step 1 — Configure Time Window

```bash
export START_TIME=$(date -u -d '30 minutes ago' \
  '+%Y-%m-%dT%H:%M:%SZ')

export END_TIME=$(date -u \
  '+%Y-%m-%dT%H:%M:%SZ')
```

### Step 2 — Query DLQ Visible Messages

```bash
aws cloudwatch get-metric-statistics \
  --namespace AWS/SQS \
  --metric-name ApproximateNumberOfMessagesVisible \
  --dimensions Name=QueueName,Value="$DLQ_NAME" \
  --start-time "$START_TIME" \
  --end-time "$END_TIME" \
  --period 60 \
  --statistics Average Maximum \
  --region "$AWS_REGION" \
  > evidence/dlq-cloudwatch.json
```

### Step 3 — Query Source Queue Receives

```bash
aws cloudwatch get-metric-statistics \
  --namespace AWS/SQS \
  --metric-name NumberOfMessagesReceived \
  --dimensions Name=QueueName,Value="$SOURCE_QUEUE_NAME" \
  --start-time "$START_TIME" \
  --end-time "$END_TIME" \
  --period 60 \
  --statistics Sum \
  --region "$AWS_REGION" \
  > evidence/source-receives-cloudwatch.json
```

### Step 4 — Review Evidence

```bash
jq . evidence/dlq-cloudwatch.json

jq . evidence/source-receives-cloudwatch.json
```

### CloudWatch Interpretation

CloudWatch metrics may take time to appear.

A short experiment may not produce immediately visible datapoints.

Automatic redrive does not necessarily increment NumberOfMessagesSent in the same way as an explicit application SendMessage call.

For this lab, successful DLQ ReceiveMessage evidence is more useful than inferring redrive from an aggregate metric alone.

### Recommended Production Monitoring

Create an alarm for the DLQ's ApproximateNumberOfMessagesVisible metric so operators can investigate failed messages.

Also monitor source queue message age and repeated consumer failures.

---

## 26. Production Troubleshooting Decision Tree

```text
              DLQ Remains Empty
                      |
                      v
              Verify Source Queue
                      |
                      v
                 Verify DLQ
                      |
                      v
            Check Queue Type/Region
                      |
                      v
           Inspect Source RedrivePolicy
                      |
               +------+------+
               |             |
             Missing       Present
               |             |
               v             v
          Configure       Verify Target ARN
          RedrivePolicy         |
               |               v
               |         Verify maxReceiveCount
               |               |
               |               v
               |         Inspect Receive Counts
               |               |
               |               v
               |         Inspect RedriveAllowPolicy
               |               |
               +-------+-------+
                       |
                       v
               Send Test Poison Message
                       |
                       v
              Simulate Processing Failures
                       |
                       v
                Verify Message in DLQ
                       |
                       v
                   Resolved
```

### Additional Production Checks

If RedrivePolicy exists but the DLQ remains empty, investigate:

- Incorrect deadLetterTargetArn.
- maxReceiveCount not yet exceeded.
- Consumer deleting failed messages.
- Incorrect source queue.
- Message not yet eligible for receiving.
- Incompatible Standard and FIFO queue types.
- DLQ RedriveAllowPolicy restrictions.
- Resource-based queue policies.
- KMS encryption permissions.
- DLQ messages currently in-flight.
- Delays in approximate monitoring data.

### Important Principle

A DLQ can remain empty for several different reasons.

The absence of messages is a symptom, not a complete root cause.

---

## 27. Cloud Security Engineering Considerations

### IAM Least Privilege

Applications should receive only the queue permissions necessary for their role.

Queue configuration changes should be restricted to authorized administrators or deployment roles.

### RedriveAllowPolicy

Use appropriate RedriveAllowPolicy settings to restrict eligible source queues.

### Data Protection

Failed messages may contain sensitive business information.

Protect DLQs using IAM, encryption, and appropriate access controls.

### KMS Encryption

For customer-managed KMS encryption, review all relevant permissions and key policies.

### Incident Investigation

Preserve safe, sanitized failure evidence.

Avoid publishing secrets or customer data in troubleshooting repositories.

### Replay Safety

Redriving messages into processing queues can repeat business operations.

Consumers should be idempotent.

### Monitoring

Investigate unexpected DLQ activity and changes to queue redrive configuration.

### Security Principle

**Dead-letter queues improve failure isolation, but secure message handling still requires least-privilege access, data protection, controlled retries, and idempotent consumers.**

---

## 28. Production Best Practices and Cost Management

### Redrive Configuration

Manage source queues and DLQs together using infrastructure as code.

### Receive Threshold

Choose maxReceiveCount based on the application's normal retry behavior.

Too few retries may isolate recoverable messages prematurely.

Too many retries may waste resources on permanently invalid messages.

### DLQ Retention

Keep failed messages long enough for investigation while respecting applicable retention and data-handling requirements.

### Monitoring

Use CloudWatch alarms to identify accumulating failed messages.

### Replay Procedure

Investigate and fix the processing problem before replaying DLQ messages.

### Consumer Idempotency

Ensure reprocessing cannot cause harmful repeated business effects.

### Potential AWS Charges

| Component | Cost Consideration |
|---|---|
| SQS Source Queue | Request usage |
| SQS Dead-Letter Queue | Request usage |
| SendMessage | API requests |
| ReceiveMessage | API requests |
| DeleteMessage | API requests |
| CloudWatch | Applicable monitoring charges |
| AWS CLI | No separate CLI charge |

### Lab Cost Controls

- Use two dedicated queues.
- Use fabricated messages.
- Keep polling loops bounded.
- Avoid uncontrolled retries.
- Do not create unnecessary EC2 or Lambda resources.
- Delete both queues after completion.

---

## 29. Save Environment and Cleanup

### Step 1 — Save Variables

```bash
cat > lab06-resources.env <<EOF
export AWS_REGION="$AWS_REGION"
export AWS_DEFAULT_REGION="$AWS_REGION"
export ACCOUNT_ID="$ACCOUNT_ID"
export SOURCE_QUEUE_NAME="$SOURCE_QUEUE_NAME"
export SOURCE_QUEUE_URL="$SOURCE_QUEUE_URL"
export SOURCE_QUEUE_ARN="$SOURCE_QUEUE_ARN"
export DLQ_NAME="$DLQ_NAME"
export DLQ_URL="$DLQ_URL"
export DLQ_ARN="$DLQ_ARN"
export PROJECT_TAG="$PROJECT_TAG"
EOF

chmod 600 lab06-resources.env
```

### Step 2 — Restore Environment Later

```bash
source lab06-resources.env
```

### Step 3 — Verify Source Queue ARN

```bash
aws sqs get-queue-attributes \
  --queue-url "$SOURCE_QUEUE_URL" \
  --attribute-names QueueArn \
  --region "$AWS_REGION"
```

### Step 4 — Verify DLQ ARN

```bash
aws sqs get-queue-attributes \
  --queue-url "$DLQ_URL" \
  --attribute-names QueueArn \
  --region "$AWS_REGION"
```

### Step 5 — Verify Source Queue Tag

```bash
aws sqs list-queue-tags \
  --queue-url "$SOURCE_QUEUE_URL" \
  --region "$AWS_REGION"
```

### Step 6 — Verify DLQ Tag

```bash
aws sqs list-queue-tags \
  --queue-url "$DLQ_URL" \
  --region "$AWS_REGION"
```

Both must match:

```text
Project = SQS-Troubleshooting-Lab06
```

### Step 7 — Delete Source Queue

Only after verifying ownership:

```bash
aws sqs delete-queue \
  --queue-url "$SOURCE_QUEUE_URL" \
  --region "$AWS_REGION"
```

### Step 8 — Delete DLQ

```bash
aws sqs delete-queue \
  --queue-url "$DLQ_URL" \
  --region "$AWS_REGION"
```

### Step 9 — Verify Deletion

```bash
aws sqs get-queue-url \
  --queue-name "$SOURCE_QUEUE_NAME" \
  --region "$AWS_REGION"

aws sqs get-queue-url \
  --queue-name "$DLQ_NAME" \
  --region "$AWS_REGION"
```

Expected after deletion propagates:

```text
QueueDoesNotExist
```

SQS deletion can take up to approximately 60 seconds.

### Cleanup Summary

| Resource | Expected Final State |
|---|---|
| Source Queue | Deleted |
| Dead-Letter Queue | Deleted |
| Poison Messages | Deleted with queues |
| RedrivePolicy | Deleted with source |
| RedriveAllowPolicy | Deleted with DLQ |
| IAM Policies | Unchanged |
| Lambda Functions | None created |
| EC2 Instances | None created |
| Local Scripts | Retained |
| Evidence | Retained locally |

---

## 30. Incident Report, Interview Preparation, and Lessons Learned

### Incident Report

| Field | Value |
|---|---|
| Incident ID | INC-SQS-006 |
| AWS Service | Amazon SQS |
| AWS Region | us-east-1 |
| Source Queue | sqs-lab06-orders |
| DLQ | sqs-lab06-orders-dlq |
| Severity | Simulated failure-isolation incident |
| Main Symptom | DLQ remains empty |
| Fault | Missing source RedrivePolicy |
| Fault Message | ORD-6001 |
| Recovery Message | ORD-6002 |
| maxReceiveCount | 3 |
| Remediation | Configure source and DLQ policies |
| Verification | ORD-6002 received from DLQ |
| Cleanup | Both queues deleted |
| Incident Status | Resolved upon successful verification |

### Simulated Incident Timeline

| Stage | Activity |
|---|---|
| Preparation | Created source queue and DLQ |
| Fault Injection | Left RedrivePolicy missing |
| Detection | DLQ remained empty |
| Investigation | Verified receive counts and missing policy |
| Root Cause | Source queue not linked to DLQ |
| Security Configuration | Applied RedriveAllowPolicy |
| Remediation | Added RedrivePolicy |
| Recovery Test | Sent ORD-6002 |
| Retry Simulation | Repeated receives without deletion |
| Verification | ORD-6002 reached DLQ |
| Monitoring | Reviewed CloudWatch |
| Closure | Deleted both temporary queues |

The timeline describes the simulated workflow, not actual incident timestamps.

### Interview Questions and Answers

**Q1. What is an SQS dead-letter queue?**

A queue used to isolate messages that cannot be processed successfully after repeated receives.

**Q2. Does creating a DLQ automatically enable redrive?**

No. The source queue must have a RedrivePolicy.

**Q3. What does deadLetterTargetArn specify?**

The ARN of the destination dead-letter queue.

**Q4. What is maxReceiveCount?**

The receive threshold used to determine when a message becomes eligible for DLQ movement.

**Q5. Where is RedrivePolicy configured?**

On the source queue.

**Q6. Where is RedriveAllowPolicy configured?**

On the dead-letter queue.

**Q7. What is the difference between RedrivePolicy and RedriveAllowPolicy?**

RedrivePolicy defines the destination and receive threshold. RedriveAllowPolicy restricts which source queues can designate the DLQ.

**Q8. What is a poison message?**

A message that repeatedly causes consumer processing failures.

**Q9. Does a consumer exception automatically move a message to the DLQ?**

No. The message must satisfy the configured redrive conditions.

**Q10. Why should consumers avoid deleting failed messages?**

Deleting a message can prevent SQS from retrying it or moving it to a DLQ through the configured receive-count process.

**Q11. What is ApproximateReceiveCount?**

A message attribute indicating approximately how many times the message has been received.

**Q12. What role does visibility timeout play?**

It controls when an unacknowledged message becomes available for another receive.

**Q13. Can a Standard source queue use a FIFO DLQ?**

No. Source and DLQ queue types must be compatible.

**Q14. Why might the DLQ's visible-message count be zero after a transfer?**

A consumer may have already received the message from the DLQ, making it temporarily in-flight.

**Q15. Why is DLQ retention important?**

It provides time for investigation before failed messages expire.

**Q16. How do you inspect RedrivePolicy with AWS CLI?**

Use GetQueueAttributes with `RedrivePolicy`.

**Q17. How do you apply RedrivePolicy?**

Use SetQueueAttributes on the source queue.

**Q18. Can KMS permissions affect SQS processing?**

Yes. Encryption configuration and KMS authorization can affect relevant queue operations.

**Q19. Why should consumers be idempotent during DLQ replay?**

Replayed messages may cause repeated business effects if the application lacks idempotency.

**Q20. How would you explain this lab in an interview?**

I created an Amazon SQS source queue and a dedicated dead-letter queue using AWS CLI.

I intentionally left the source queue without a RedrivePolicy.

I then sent a poison message and simulated repeated consumer failures by receiving the message without deleting it.

The message continued being received from the source queue while the DLQ remained empty.

I investigated the queue attributes and confirmed that the source queue had no RedrivePolicy.

I configured a restrictive RedriveAllowPolicy on the DLQ and added a RedrivePolicy on the source queue with maxReceiveCount set to three.

Next, I sent a new poison message and repeatedly simulated processing failures.

I verified that SQS automatically transferred the failed message to the DLQ.

Finally, I reviewed CloudWatch metrics, IAM and security considerations, and deleted both temporary queues.

This lab demonstrated SQS redrive troubleshooting, poison-message isolation, AWS CLI operations, and production incident remediation.

### Lessons Learned

This lab demonstrates that a dead-letter queue must be correctly linked to its source queue.

We created two SQS Standard queues and intentionally omitted the source queue's redrive configuration.

We sent a poison message and simulated repeated processing failures.

The source queue continued returning the message, but the DLQ remained empty.

The investigation identified the missing RedrivePolicy as the root cause.

We then configured the DLQ's RedriveAllowPolicy and source queue's RedrivePolicy.

After sending a new poison message, we verified that repeated failed receives caused the message to move to the DLQ.

Finally, we reviewed monitoring, security, costs, and cleanup.

### Skills Demonstrated

- Amazon SQS.
- Dead-letter queues.
- Poison-message troubleshooting.
- RedrivePolicy.
- RedriveAllowPolicy.
- maxReceiveCount.
- deadLetterTargetArn.
- AWS CLI v2.
- WSL2 Ubuntu.
- Linux Bash.
- jq.
- SendMessage.
- ReceiveMessage.
- GetQueueAttributes.
- SetQueueAttributes.
- ApproximateReceiveCount.
- Visibility timeout.
- CloudWatch monitoring.
- IAM least privilege.
- Root cause analysis.
- Failure isolation.
- Production incident remediation.
- AWS resource cleanup.

### Final Outcome

| Item | Expected Result |
|---|---|
| Incident ID | INC-SQS-006 |
| Scenario | DLQ Not Receiving Messages |
| AWS Region | us-east-1 |
| Source Queue | sqs-lab06-orders |
| DLQ | sqs-lab06-orders-dlq |
| Queue Type | Standard |
| Initial RedrivePolicy | Missing |
| Fault Message | ORD-6001 |
| DLQ Initially Empty | Yes |
| Root Cause | Missing source RedrivePolicy |
| DLQ Allow Policy | byQueue |
| Remediated RedrivePolicy | Configured |
| maxReceiveCount | 3 |
| Recovery Message | ORD-6002 |
| Recovery Verification | Message received from DLQ |
| CloudWatch | Investigated |
| Cleanup | Both queues deleted |
| Incident Status | Resolved upon successful verification |

**Key Takeaway:** A DLQ is not effective merely because it exists. Reliable failure isolation requires a correctly configured source RedrivePolicy, compatible queues, appropriate receive-count thresholds, and verification that failed messages actually reach the destination.

---

## Repository Structure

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
│   ├── .gitignore
│   ├── simulate-failures.sh
│   ├── verify-redrive.sh
│   ├── dlq-redrive-allow-policy.json
│   ├── dlq-allow-attributes.json
│   ├── source-redrive-policy.json
│   ├── source-redrive-attributes.json
│   ├── lab06-resources.env
│   │
│   └── evidence/
│       ├── source-queue-baseline.json
│       ├── dlq-baseline.json
│       ├── missing-redrive-policy.json
│       ├── poison-message-send.json
│       ├── fault-receive-1.json
│       ├── fault-receive-2.json
│       ├── fault-receive-3.json
│       ├── source-after-failures.json
│       ├── dlq-after-failures.json
│       ├── dlq-empty-receive.json
│       ├── source-still-has-poison.json
│       ├── original-poison-cleanup.json
│       ├── remediated-redrive-policy.json
│       ├── recovery-poison-send.json
│       ├── recovery-source-*.json
│       ├── recovery-dlq-*.json
│       ├── dlq-success.json
│       ├── source-after-remediation.json
│       ├── dlq-after-remediation.json
│       ├── dlq-cloudwatch.json
│       └── source-receives-cloudwatch.json
│
├── 07-fifo-message-deduplication/
├── 08-lambda-sqs-event-source-failure/
├── 09-poison-message-investigation/
└── 10-queue-backlog-processing-delay/
```

### Recommended Public GitHub Structure

```text
06-dlq-not-receiving-messages/
├── README.md
├── .gitignore
├── simulate-failures.sh
├── verify-redrive.sh
├── dlq-redrive-allow-policy.json
├── dlq-allow-attributes.json
├── source-redrive-policy.json
└── source-redrive-attributes.json
```

The environment file and evidence directory should remain excluded from Git.

### Recommended Root `.gitignore`

```gitignore
# SQS Lab 06
06-dlq-not-receiving-messages/evidence/
06-dlq-not-receiving-messages/lab06-resources.env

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

Review generated JSON policy files before publication because they may contain account-specific resource ARNs.

---

## Official AWS Documentation

- [Amazon SQS Developer Guide](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/welcome.html)
- [Using Amazon SQS Dead-Letter Queues](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-dead-letter-queues.html)
- [Capturing Problematic Messages](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/capturing-problematic-messages.html)
- [AWS CLI — CreateQueue](https://docs.aws.amazon.com/cli/latest/reference/sqs/create-queue.html)
- [AWS CLI — GetQueueAttributes](https://docs.aws.amazon.com/cli/latest/reference/sqs/get-queue-attributes.html)
- [AWS CLI — SetQueueAttributes](https://docs.aws.amazon.com/cli/latest/reference/sqs/set-queue-attributes.html)
- [AWS CLI — SendMessage](https://docs.aws.amazon.com/cli/latest/reference/sqs/send-message.html)
- [AWS CLI — ReceiveMessage](https://docs.aws.amazon.com/cli/latest/reference/sqs/receive-message.html)
- [AWS CLI — DeleteQueue](https://docs.aws.amazon.com/cli/latest/reference/sqs/delete-queue.html)
- [Amazon SQS CloudWatch Metrics](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-available-cloudwatch-metrics.html)
- [Amazon SQS Pricing](https://aws.amazon.com/sqs/pricing/)