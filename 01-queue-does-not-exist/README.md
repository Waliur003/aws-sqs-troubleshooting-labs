# Lab 01 — Amazon SQS Queue Does Not Exist

**Amazon SQS Troubleshooting Labs | Cloud Engineering & Cloud Security Engineering**

## Overview

This lab demonstrates how to investigate and resolve the Amazon SQS `QueueDoesNotExist` error using AWS CLI and WSL2 Ubuntu.

Amazon Simple Queue Service (SQS) is a fully managed messaging service used to decouple applications and support asynchronous communication between distributed systems.

Applications commonly use SQS for:

- Background job processing.
- Microservices communication.
- Order processing.
- Event-driven architectures.
- Serverless applications.
- Workload buffering.
- Distributed systems.
- Fault-tolerant message delivery.

However, applications cannot send or receive messages when they reference an incorrect or nonexistent SQS queue.

A typical production error is:

```text
QueueDoesNotExist
```

Depending on the API response and SDK, the error may also appear as:

```text
AWS.SimpleQueueService.NonExistentQueue
```

These errors can occur because of an incorrect queue name, an invalid queue URL, an incorrect AWS Region, a wrong AWS account, a deleted queue, or an access configuration issue.

In this lab, we simulate these problems in a controlled environment.

We first attempt to retrieve a queue that does not exist.

Next, we attempt to send messages using an incorrect queue URL.

We also investigate how an incorrect AWS Region affects queue discovery.

After identifying the underlying problems, we create a valid SQS Standard queue named `sqs-lab01-orders` in the `us-east-1` Region.

We verify the queue configuration, send test messages, receive messages using long polling, and delete a processed message.

Finally, we review CloudWatch monitoring, perform root cause analysis, discuss cloud security considerations, and delete the temporary queue.

### Troubleshooting Workflow

```text
Prepare WSL2 Ubuntu
          |
          v
Verify AWS CLI
          |
          v
Verify AWS Identity
          |
          v
Configure Environment Variables
          |
          v
List Existing SQS Queues
          |
          v
Attempt GetQueueUrl
          |
          v
QueueDoesNotExist
          |
          v
Fault 01 — Missing Queue
          |
          v
Fault 02 — Incorrect Queue URL
          |
          v
Fault 03 — Incorrect AWS Region
          |
          v
Investigate Account and Region
          |
          v
Verify Queue Name and URL
          |
          v
Identify Root Cause
          |
          v
Create Correct SQS Queue
          |
          v
Verify Queue URL and ARN
          |
          v
SendMessage
          |
          v
ReceiveMessage
          |
          v
DeleteMessage
          |
          v
Verify Message Delivery
          |
          v
Review CloudWatch Metrics
          |
          v
Security and Cost Review
          |
          v
Delete Temporary Queue
```

---

## 1. Lab Information

| Item | Configuration |
|---|---|
| Incident ID | INC-SQS-001 |
| Lab Name | Queue Does Not Exist |
| Difficulty | Beginner |
| Primary AWS Service | Amazon SQS |
| Supporting Services | IAM, STS, CloudWatch |
| AWS Region | `us-east-1` |
| Operating System | WSL2 Ubuntu |
| Tools | AWS CLI v2, Bash, jq |
| Queue Name | `sqs-lab01-orders` |
| Queue Type | Standard |
| Missing Queue | `sqs-lab01-missing-queue` |
| Visibility Timeout | 30 seconds |
| Receive Message Wait Time | 10 seconds |
| Fault 01 | Queue Does Not Exist |
| Fault 02 | Incorrect Queue URL |
| Fault 03 | Incorrect AWS Region |
| Error | QueueDoesNotExist |
| Remediation | Create and verify correct queue |
| Verification | SendMessage, ReceiveMessage, DeleteMessage |
| Project Tag | SQS-Troubleshooting-Lab01 |
| Cleanup | Delete temporary SQS queue |

### Learning Objectives

- Understand SQS queue identification.
- Understand queue names, URLs, and ARNs.
- Investigate QueueDoesNotExist errors.
- Verify AWS account and Region.
- Use GetQueueUrl.
- Use ListQueues.
- Create an SQS Standard queue.
- Understand queue attributes.
- Send test messages.
- Receive messages using long polling.
- Understand visibility timeout.
- Understand receipt handles.
- Delete processed messages.
- Inspect CloudWatch metrics.
- Understand IAM queue permissions.
- Perform root cause analysis.
- Clean up AWS resources safely.

---

## 2. Production Incident Scenario

### Incident Description

An e-commerce company uses Amazon SQS to process customer orders asynchronously.

When a customer submits an order, the application sends a message to an SQS queue.

A separate consumer receives the message and processes the order.

The expected workflow is:

```text
Order Application
        |
        v
    SendMessage
        |
        v
   Amazon SQS Queue
        |
        v
   Order Consumer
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

During a deployment, the application begins reporting errors when sending order messages.

The application is configured to use:

```text
sqs-lab01-missing-queue
```

However, that queue does not exist in the intended AWS account and Region.

The application attempts to send messages and receives:

```text
QueueDoesNotExist
```

The development team suspects that SQS is unavailable.

The Cloud Engineer investigates and discovers that the problem is not an AWS service outage.

Instead, the application references a queue that does not exist.

Further investigation identifies additional configuration issues that can produce similar symptoms, including incorrect queue URLs and AWS Region mismatches.

The engineer creates the correct queue, verifies the queue URL and ARN, and tests the complete message lifecycle.

### Incident Symptoms

- GetQueueUrl fails.
- SendMessage fails.
- QueueDoesNotExist appears.
- The expected queue is absent from discovery results.
- Messages cannot reach the intended destination.
- Application background processing cannot begin.

### Business Impact

SQS configuration failures can cause:

- Failed order submissions.
- Delayed background processing.
- Interrupted application workflows.
- Missing notifications.
- Reduced application availability.
- Processing delays.
- Increased operational incidents.

### Incident Objective

Identify why the application cannot locate its SQS queue and restore successful message delivery.

---

## 3. AWS Architecture

### Healthy Architecture

```text
                Order Application
                        |
                        v
                   SendMessage
                        |
                        v
                Amazon SQS Standard
                       Queue
                        |
                        v
                  Available Message
                        |
                        v
                  Order Consumer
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

### Broken Architecture

```text
                Order Application
                        |
                        v
                  SendMessage
                        |
                        v
                Incorrect Queue URL
                        |
                        v
                Queue Does Not Exist
                        |
                        X
                        |
                  Message Delivery
                      Failed
```

### Recovered Architecture

```text
                  AWS Account
                      |
                      v
                 us-east-1
                      |
                      v
              sqs-lab01-orders
                      |
                      v
                Valid Queue URL
                      |
                      v
                  SendMessage
                      |
                      v
                 SQS Message
                      |
                      v
                 ReceiveMessage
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
| Amazon SQS | Stores messages for asynchronous processing |
| Standard Queue | Provides scalable message delivery |
| GetQueueUrl | Finds a queue URL by name |
| ListQueues | Discovers queues |
| CreateQueue | Creates an SQS queue |
| GetQueueAttributes | Inspects queue configuration |
| SendMessage | Publishes messages |
| ReceiveMessage | Retrieves messages |
| DeleteMessage | Deletes processed messages |
| AWS STS | Verifies AWS caller identity |
| IAM | Controls queue access |
| CloudWatch | Provides queue monitoring metrics |
| AWS CLI | Executes troubleshooting commands |
| Bash | Manages environment and workflow |
| jq | Processes JSON responses |

---

## 4. Understanding Amazon SQS

Amazon SQS is a fully managed message queuing service.

It allows applications to exchange messages without requiring direct synchronous communication.

### Example

```text
Producer
    |
    v
Amazon SQS
    |
    v
Consumer
```

The producer sends messages.

SQS stores the messages.

Consumers retrieve and process them.

### Benefits

- Application decoupling.
- Improved fault tolerance.
- Asynchronous communication.
- Workload buffering.
- Independent consumer scaling.
- Reliable message processing.

### Standard vs. FIFO

| Feature | Standard Queue | FIFO Queue |
|---|---|---|
| Message Delivery | At least once | Deduplicated sends within supported interval |
| Message Ordering | Best effort | Ordered within message groups |
| Duplicate Delivery | Possible | Deduplication protections |
| Throughput | High scalability | Depends on FIFO configuration |
| Queue Name | Any valid name | Must end with `.fifo` |

### Lab Choice

This lab uses a Standard queue.

```text
sqs-lab01-orders
```

---

## 5. Understanding Queue Name, URL, and ARN

Amazon SQS queues have three important identifiers.

### Queue Name

A human-readable identifier.

Example:

```text
sqs-lab01-orders
```

Used by:

```bash
aws sqs get-queue-url
```

### Queue URL

The endpoint identifier used for queue API operations.

Example:

```text
https://sqs.us-east-1.amazonaws.com/123456789012/sqs-lab01-orders
```

Used by:

```bash
aws sqs send-message
aws sqs receive-message
aws sqs delete-message
```

### Queue ARN

The AWS resource identifier.

Example:

```text
arn:aws:sqs:us-east-1:123456789012:sqs-lab01-orders
```

Used in IAM policies and AWS integrations.

### Comparison

| Identifier | Common Use |
|---|---|
| Queue Name | Queue discovery and creation |
| Queue URL | Messaging API operations |
| Queue ARN | Resource permissions and integrations |

### Important Lesson

A queue name, queue URL, and queue ARN are not interchangeable.

---

## 6. Common Causes of QueueDoesNotExist

| Cause | Description | Investigation |
|---|---|---|
| Incorrect Queue Name | Application references wrong name | GetQueueUrl |
| Missing Queue | Queue was never created | ListQueues |
| Incorrect Region | Client uses wrong Region | Region verification |
| Wrong AWS Account | Queue exists in another account | STS identity |
| Incorrect Queue URL | Invalid or outdated reference | Compare URL |
| Deleted Queue | Queue was removed | Queue discovery |
| Cross-Account Configuration | Queue ownership or access mismatch | IAM and owner account |
| Permission Issue | Caller cannot access required queue operations | IAM review |

### Production Lesson

QueueDoesNotExist does not always mean that AWS SQS is unavailable.

Frequently, the cause is incorrect application configuration.

---

## 7. Prerequisites and Safety

### Required Tools

- AWS CLI v2.
- WSL2 Ubuntu.
- Bash.
- jq.
- AWS account.
- SQS permissions.

### Relevant IAM Actions

```text
sts:GetCallerIdentity

sqs:ListQueues
sqs:GetQueueUrl
sqs:CreateQueue
sqs:GetQueueAttributes
sqs:SendMessage
sqs:ReceiveMessage
sqs:DeleteMessage
sqs:ListQueueTags
sqs:DeleteQueue

cloudwatch:GetMetricStatistics
```

These are the permissions relevant to the lab, not a complete IAM policy.

### Safety Requirements

- Use dedicated temporary queue names.
- Verify account and Region.
- Avoid modifying production queues.
- Use fabricated order messages.
- Avoid sensitive customer data.
- Verify tags before deletion.
- Preserve useful troubleshooting evidence.
- Delete temporary AWS resources when finished.

### Resource Tag

```text
Project = SQS-Troubleshooting-Lab01
```

---

## 8. Prepare WSL2 Ubuntu

### Step 1 — Create Lab Directory

```bash
cd ~/aws-sqs-troubleshooting-labs

mkdir -p 01-queue-does-not-exist

cd 01-queue-does-not-exist
```

### Step 2 — Verify AWS CLI

```bash
aws --version
```

Expected: AWS CLI v2.

### Step 3 — Verify jq

```bash
jq --version
```

If missing:

```bash
sudo apt update
sudo apt install -y jq
```

### Step 4 — Verify AWS Identity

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

export QUEUE_NAME="sqs-lab01-orders"

export PROJECT_TAG="SQS-Troubleshooting-Lab01"

export QUEUE_ARN="arn:aws:sqs:${AWS_REGION}:${ACCOUNT_ID}:${QUEUE_NAME}"
```

### Step 6 — Verify Variables

```bash
echo "$AWS_REGION"

echo "$ACCOUNT_ID"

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
lab01-resources.env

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

## 9. Verify AWS Account and Existing Queues

### Step 1 — Verify AWS Identity

```bash
aws sts get-caller-identity
```

### Step 2 — Verify Region

```bash
echo "$AWS_REGION"
```

Expected:

```text
us-east-1
```

### Step 3 — List Queues

```bash
aws sqs list-queues \
  --region "$AWS_REGION"
```

### Step 4 — Search for Lab Queue

```bash
aws sqs list-queues \
  --queue-name-prefix "$QUEUE_NAME" \
  --region "$AWS_REGION"
```

### Step 5 — Attempt GetQueueUrl

```bash
aws sqs get-queue-url \
  --queue-name "$QUEUE_NAME" \
  --region "$AWS_REGION"
```

Expected if the queue does not exist:

```text
QueueDoesNotExist
```

If the queue already exists, verify ownership before proceeding.

---

## 10. Fault Injection 01 — Missing Queue

### Production Fault

An application references a queue that does not exist.

### Step 1 — Configure Missing Queue Name

```bash
export MISSING_QUEUE_NAME="sqs-lab01-missing-queue"
```

### Step 2 — Attempt GetQueueUrl

```bash
aws sqs get-queue-url \
  --queue-name "$MISSING_QUEUE_NAME" \
  --region "$AWS_REGION"
```

Expected:

```text
QueueDoesNotExist
```

### Step 3 — Save Failure Evidence

```bash
aws sqs get-queue-url \
  --queue-name "$MISSING_QUEUE_NAME" \
  --region "$AWS_REGION" \
  > evidence/missing-queue-output.json \
  2> evidence/missing-queue-error.log

echo "Exit code: $?"
```

Expected: nonzero exit code.

### Step 4 — Inspect Error

```bash
cat evidence/missing-queue-error.log
```

### Step 5 — Verify Queue Is Missing

```bash
aws sqs list-queues \
  --queue-name-prefix "$MISSING_QUEUE_NAME" \
  --region "$AWS_REGION"
```

### Fault Findings

| Component | Finding |
|---|---|
| AWS CLI | Working |
| AWS Authentication | Working |
| Queue Name | References nonexistent queue |
| GetQueueUrl | Fails |
| Error | QueueDoesNotExist |
| Root Cause | Missing queue |

### Root Cause

The requested queue does not exist in the selected AWS account and Region, assuming queue discovery permissions are sufficient.

---

## 11. Fault Injection 02 — Incorrect Queue URL

### Production Fault

An application uses a queue URL referencing a nonexistent resource.

### Step 1 — Construct Incorrect URL

```bash
export WRONG_QUEUE_URL="https://sqs.${AWS_REGION}.amazonaws.com/${ACCOUNT_ID}/${MISSING_QUEUE_NAME}"
```

### Step 2 — Verify URL

```bash
echo "$WRONG_QUEUE_URL"
```

### Step 3 — Attempt SendMessage

```bash
aws sqs send-message \
  --queue-url "$WRONG_QUEUE_URL" \
  --message-body "Order ORD-1001 created" \
  --region "$AWS_REGION"
```

Expected: QueueDoesNotExist or equivalent queue-not-found error.

### Step 4 — Save Evidence

```bash
aws sqs send-message \
  --queue-url "$WRONG_QUEUE_URL" \
  --message-body "Order ORD-1001 created" \
  --region "$AWS_REGION" \
  > evidence/incorrect-url-output.json \
  2> evidence/incorrect-url-error.log

echo "Exit code: $?"
```

### Step 5 — Inspect Error

```bash
cat evidence/incorrect-url-error.log
```

### Fault Findings

| Component | Finding |
|---|---|
| AWS Region | Correct |
| Queue URL | References missing queue |
| SendMessage | Fails |
| Message Delivery | Failed |
| Root Cause | Incorrect queue reference |

### Production Lesson

A queue URL may appear structurally correct while pointing to a resource that does not exist.

Always retrieve and verify the actual queue URL.

---

## 12. Fault Injection 03 — Incorrect AWS Region

### Production Fault

The application searches for a queue in the wrong AWS Region.

### Step 1 — Verify Intended Region

```bash
echo "$AWS_REGION"
```

Expected:

```text
us-east-1
```

### Step 2 — Search in Wrong Region

```bash
aws sqs get-queue-url \
  --queue-name "$QUEUE_NAME" \
  --region us-west-2
```

Expected if the queue is absent from us-west-2:

```text
QueueDoesNotExist
```

### Step 3 — Save Evidence

```bash
aws sqs get-queue-url \
  --queue-name "$QUEUE_NAME" \
  --region us-west-2 \
  > evidence/wrong-region-output.json \
  2> evidence/wrong-region-error.log

echo "Exit code: $?"
```

### Step 4 — Inspect Error

```bash
cat evidence/wrong-region-error.log
```

### Investigation Finding

The application is searching in a Region where the expected queue has not been created.

A queue existing in one AWS Region does not make it available through another Region's queue discovery endpoint.

---

## 13. Production Investigation Workflow

### Step 1 — Verify AWS Account

```bash
aws sts get-caller-identity \
  --query '{
    Account:Account,
    Arn:Arn
  }' \
  --output json
```

### Step 2 — Verify Configured Region

```bash
aws configure get region
```

### Step 3 — Verify Environment Region

```bash
echo "$AWS_REGION"
echo "$AWS_DEFAULT_REGION"
```

### Step 4 — List Available Queues

```bash
aws sqs list-queues \
  --region "$AWS_REGION"
```

### Step 5 — Search by Queue Name

```bash
aws sqs get-queue-url \
  --queue-name "$QUEUE_NAME" \
  --region "$AWS_REGION"
```

### Step 6 — Review Evidence

```bash
cat evidence/missing-queue-error.log

cat evidence/incorrect-url-error.log

cat evidence/wrong-region-error.log
```

### Investigation Checklist

| Check | Expected |
|---|---|
| AWS Credentials | Valid |
| AWS Account | Intended account |
| AWS Region | us-east-1 |
| Queue Name | Correct |
| Queue URL | Correct |
| Queue Exists | Yes after remediation |
| IAM Permissions | Sufficient |
| SendMessage | Successful after remediation |

---

## 14. Root Cause Analysis

### Incident Summary

The application cannot access its SQS queue because it references an unavailable resource.

### Fault Comparison

| Fault | Symptom | Root Cause | Remediation |
|---|---|---|---|
| Missing queue | QueueDoesNotExist | Queue not created | Create queue |
| Incorrect URL | SendMessage fails | Invalid destination | Correct queue URL |
| Wrong Region | Queue lookup fails | Region mismatch | Use correct Region |

### Five Whys

**Why 1 — Why did SendMessage fail?**

The requested queue was unavailable.

**Why 2 — Why was the queue unavailable?**

The application referenced a missing or incorrect queue resource.

**Why 3 — Why did the application use the wrong resource?**

The simulated configuration contained an invalid queue name or URL.

**Why 4 — Why was the mistake not identified earlier?**

The simulated deployment process lacked queue-existence verification.

**Why 5 — How can this be prevented?**

Use infrastructure as code, validated configuration values, resource discovery, and deployment checks.

### Root Cause Diagram

```text
Application Deployment
          |
          v
Incorrect Queue Configuration
          |
          v
Invalid Queue Name or URL
          |
          v
SQS Queue Lookup
          |
          v
QueueDoesNotExist
          |
          v
Message Delivery Failure
```

### Root Cause Conclusion

The incident results from incorrect application infrastructure configuration rather than a confirmed Amazon SQS service outage.

---

## 15. Remediation — Create the Correct SQS Queue

### Step 1 — Create Queue

```bash
aws sqs create-queue \
  --queue-name "$QUEUE_NAME" \
  --attributes \
    VisibilityTimeout=30,ReceiveMessageWaitTimeSeconds=10 \
  --tags "Project=$PROJECT_TAG" \
  --region "$AWS_REGION"
```

### Configuration

| Attribute | Value |
|---|---|
| Queue Name | sqs-lab01-orders |
| Queue Type | Standard |
| Visibility Timeout | 30 seconds |
| ReceiveMessageWaitTimeSeconds | 10 seconds |
| AWS Region | us-east-1 |

### Step 2 — Retrieve Queue URL

```bash
export QUEUE_URL=$(aws sqs get-queue-url \
  --queue-name "$QUEUE_NAME" \
  --query QueueUrl \
  --output text \
  --region "$AWS_REGION")
```

### Step 3 — Verify Queue URL

```bash
echo "$QUEUE_URL"
```

Expected URL format:

```text
https://sqs.us-east-1.amazonaws.com/ACCOUNT_ID/sqs-lab01-orders
```

### Step 4 — Inspect Queue Attributes

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names All \
  --region "$AWS_REGION"
```

### Step 5 — Save Evidence

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names All \
  --region "$AWS_REGION" \
  > evidence/queue-attributes.json
```

### Step 6 — Verify Queue ARN

```bash
jq -r '.Attributes.QueueArn' \
  evidence/queue-attributes.json
```

Expected: the queue ARN matching the intended account and Region.

### Step 7 — Verify Project Tag

```bash
aws sqs list-queue-tags \
  --queue-url "$QUEUE_URL" \
  --region "$AWS_REGION"
```

Expected:

```text
Project = SQS-Troubleshooting-Lab01
```

### Remediation Result

The SQS queue now exists with a valid URL and ARN.

---

## 16. Verify SendMessage

### Step 1 — Send First Message

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-1001","status":"PENDING","amount":150}' \
  --region "$AWS_REGION"
```

Expected:

```text
MessageId
MD5OfMessageBody
```

### Step 2 — Send Second Message

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-1002","status":"PENDING","amount":200}' \
  --region "$AWS_REGION" \
  > evidence/send-message.json
```

### Step 3 — Inspect Message ID

```bash
jq -r '.MessageId' \
  evidence/send-message.json
```

### Verification Finding

The producer can successfully send messages to the correct SQS queue.

---

## 17. Verify ReceiveMessage

### Step 1 — Receive Messages

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 10 \
  --wait-time-seconds 10 \
  --message-system-attribute-names All \
  --region "$AWS_REGION"
```

A single receive may return fewer messages than requested.

### Step 2 — Send Another Test Message

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-1003","status":"READY_FOR_TEST"}' \
  --region "$AWS_REGION"
```

### Step 3 — Receive and Save Evidence

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 10 \
  --wait-time-seconds 10 \
  --visibility-timeout 30 \
  --region "$AWS_REGION" \
  > evidence/received-messages.json
```

### Step 4 — Inspect Messages

```bash
jq . evidence/received-messages.json
```

Look for:

```text
MessageId
ReceiptHandle
Body
```

### Step 5 — Validate

```bash
jq -e '
  (.Messages // [] | length) > 0
' evidence/received-messages.json
```

Expected:

```text
true
```

### Important Lesson

ReceiveMessage retrieves messages but does not automatically delete them.

A received message normally becomes temporarily invisible until deleted or until its visibility timeout expires.

---

## 18. Verify DeleteMessage

### Step 1 — Extract Receipt Handle

```bash
export RECEIPT_HANDLE=$(jq -r \
  '.Messages[0].ReceiptHandle // empty' \
  evidence/received-messages.json)
```

### Step 2 — Verify Handle Exists

```bash
test -n "$RECEIPT_HANDLE" \
  && echo "Receipt handle found"
```

### Step 3 — Delete Message

```bash
aws sqs delete-message \
  --queue-url "$QUEUE_URL" \
  --receipt-handle "$RECEIPT_HANDLE" \
  --region "$AWS_REGION"
```

Expected: successful command.

### Step 4 — Inspect Queue Attributes

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesNotVisible \
  --region "$AWS_REGION"
```

### Important Lesson

DeleteMessage requires the receipt handle returned by a receive operation.

The message ID and receipt handle serve different purposes.

---

## 19. Understanding Visibility Timeout

When a consumer receives a message, SQS temporarily hides it from other consumers.

This period is called the visibility timeout.

### Lab Configuration

```text
VisibilityTimeout = 30 seconds
```

### Message Lifecycle

```text
SendMessage
      |
      v
Message Available
      |
      v
ReceiveMessage
      |
      v
Message In-Flight
      |
      v
Visibility Timeout Begins
      |
  +---+---+
  |       |
  v       v
Delete   No Delete
  |       |
  v       v
Removed  Timeout Expires
              |
              v
       Message Visible Again
```

### Production Importance

If processing takes longer than the visibility timeout, another consumer may receive the message.

This can cause duplicate processing.

Visibility timeout troubleshooting is covered in more detail in Lab 04.

---

## 20. CloudWatch Investigation

Amazon SQS publishes operational metrics to Amazon CloudWatch.

### Relevant Metrics

| Metric | Purpose |
|---|---|
| NumberOfMessagesSent | Messages sent |
| NumberOfMessagesReceived | Message receive operations returning messages |
| NumberOfMessagesDeleted | Message deletion operations |
| ApproximateNumberOfMessagesVisible | Available messages |
| ApproximateNumberOfMessagesNotVisible | In-flight messages |
| NumberOfEmptyReceives | Receive requests returning no messages |

### Step 1 — Configure Time Range

```bash
export START_TIME=$(date -u -d '30 minutes ago' \
  '+%Y-%m-%dT%H:%M:%SZ')

export END_TIME=$(date -u \
  '+%Y-%m-%dT%H:%M:%SZ')
```

### Step 2 — Inspect NumberOfMessagesSent

```bash
aws cloudwatch get-metric-statistics \
  --namespace AWS/SQS \
  --metric-name NumberOfMessagesSent \
  --dimensions Name=QueueName,Value="$QUEUE_NAME" \
  --start-time "$START_TIME" \
  --end-time "$END_TIME" \
  --period 60 \
  --statistics Sum \
  --region "$AWS_REGION"
```

### Step 3 — Save Monitoring Evidence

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
  > evidence/messages-sent-metrics.json
```

### Monitoring Interpretation

CloudWatch metrics may appear with a delay.

A newly created queue may not immediately show datapoints.

Application-level message IDs and successful SendMessage responses provide additional verification.

---

## 21. Production Troubleshooting Decision Tree

```text
QueueDoesNotExist
        |
        v
Verify AWS Credentials
        |
        v
Verify AWS Account
        |
        v
Verify AWS Region
        |
        v
Check Queue Name
        |
        v
GetQueueUrl
        |
    +---+---+
    |       |
   Fail   Success
    |       |
    v       v
Check Queue  Verify Queue URL
Existence           |
    |               v
    v          Test SendMessage
Create Queue        |
If Appropriate      v
    |          Test ReceiveMessage
    |               |
    +-------+-------+
            |
            v
       Verify Delivery
            |
            v
       Incident Resolved
```

### Production Checklist

| Check | Expected |
|---|---|
| AWS Account | Correct |
| AWS Region | us-east-1 |
| Queue Name | sqs-lab01-orders |
| Queue Type | Standard |
| Queue URL | Valid |
| Queue ARN | Matches account and Region |
| IAM Permissions | Sufficient |
| SendMessage | Successful |
| ReceiveMessage | Successful |
| DeleteMessage | Successful |
| Project Tag | Verified |

---

## 22. Cloud Security Engineering Considerations

### IAM Least Privilege

Applications should receive only the permissions necessary for their responsibilities.

A message producer generally needs SendMessage permission.

A message consumer typically needs permissions such as ReceiveMessage and DeleteMessage.

### Queue Resource Policies

Queue policies control resource-based access and are especially relevant for cross-account integrations.

### Encryption

SQS supports encryption at rest.

Applications using customer-managed KMS keys may require additional KMS permissions.

### Protect Message Data

Avoid storing unnecessary passwords, credentials, tokens, or sensitive customer information in message bodies.

### Queue URL Security

A queue URL identifies a queue but is not an authorization credential.

IAM and relevant resource policies control access.

### Monitoring and Auditing

Investigate unexpected queue deletion, permission changes, and message delivery failures.

CloudTrail can help review relevant queue management activity.

### Safe Error Handling

Applications should distinguish permanent configuration failures from temporary service failures.

Repeatedly retrying an invalid queue URL will not resolve a missing resource.

### Security Principle

**Reliable SQS applications require correct resource identification, least-privilege IAM, secure queue configuration, and operational monitoring.**

---

## 23. Cost Management

### Potential Charges

| AWS Component | Cost Consideration |
|---|---|
| SQS Standard Queue | API requests |
| SendMessage | Request usage |
| ReceiveMessage | Request usage |
| DeleteMessage | Request usage |
| CloudWatch | Applicable monitoring charges |
| AWS CLI | No separate CLI fee |
| IAM | No separate standard IAM role charge |

### Cost-Safety Practices

- Use one temporary queue.
- Send only a few test messages.
- Avoid uncontrolled request loops.
- Use long polling where appropriate.
- Delete unused queues.
- Avoid unnecessary repeated receives.

### Lab Cost Objective

The lab uses a small number of messaging operations.

Actual charges depend on AWS pricing and account usage.

---

## 24. Save Lab Environment

### Step 1 — Save Variables

```bash
cat > lab01-resources.env <<EOF
export AWS_REGION="$AWS_REGION"
export AWS_DEFAULT_REGION="$AWS_REGION"
export ACCOUNT_ID="$ACCOUNT_ID"
export QUEUE_NAME="$QUEUE_NAME"
export QUEUE_ARN="$QUEUE_ARN"
export QUEUE_URL="$QUEUE_URL"
export PROJECT_TAG="$PROJECT_TAG"
EOF

chmod 600 lab01-resources.env
```

### Step 2 — Restore Variables Later

```bash
source lab01-resources.env
```

### Step 3 — Verify Configuration

```bash
echo "$QUEUE_NAME"
echo "$QUEUE_URL"
echo "$QUEUE_ARN"
```

### Security Note

The environment file contains resource identifiers, not credentials.

Still, keep local environment configuration and unreviewed evidence out of the public repository.

---

## 25. Final Recovery Verification

### Step 1 — Verify Queue URL

```bash
ACTUAL_QUEUE_URL=$(aws sqs get-queue-url \
  --queue-name "$QUEUE_NAME" \
  --query QueueUrl \
  --output text \
  --region "$AWS_REGION")

test "$ACTUAL_QUEUE_URL" = "$QUEUE_URL" \
  && echo "Queue URL verified"
```

### Step 2 — Verify Queue ARN

```bash
ACTUAL_QUEUE_ARN=$(aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names QueueArn \
  --query Attributes.QueueArn \
  --output text \
  --region "$AWS_REGION")

test "$ACTUAL_QUEUE_ARN" = "$QUEUE_ARN" \
  && echo "Queue ARN verified"
```

### Step 3 — Verify Message Evidence

```bash
jq -e '.MessageId != null' \
  evidence/send-message.json
```

### Step 4 — Verify Received Message Evidence

```bash
jq -e '
  (.Messages // [] | length) > 0
' evidence/received-messages.json
```

### Recovery Comparison

| Property | Broken | Recovered |
|---|---|---|
| Intended Queue | Missing | Exists |
| Queue URL | Invalid or unavailable | Valid |
| GetQueueUrl | Failed | Successful |
| SendMessage | Failed for missing queue | Successful |
| ReceiveMessage | Not available | Successful |
| DeleteMessage | Not available | Successful |
| Message Processing | Blocked | Restored |

### Final Finding

The intended SQS queue is available and can complete the basic message lifecycle.

---

## 26. Cleanup AWS Resources

### Step 1 — Verify Queue URL

```bash
echo "$QUEUE_URL"
```

### Step 2 — Verify Queue ARN

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names QueueArn \
  --region "$AWS_REGION"
```

### Step 3 — Verify Project Tag

```bash
aws sqs list-queue-tags \
  --queue-url "$QUEUE_URL" \
  --region "$AWS_REGION"
```

Confirm:

```text
Project = SQS-Troubleshooting-Lab01
```

### Step 4 — Delete Temporary Queue

Only after confirming ownership:

```bash
aws sqs delete-queue \
  --queue-url "$QUEUE_URL" \
  --region "$AWS_REGION"
```

### Step 5 — Verify Queue Deletion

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

### Step 6 — Verify Queue Is Absent

```bash
aws sqs list-queues \
  --queue-name-prefix "$QUEUE_NAME" \
  --region "$AWS_REGION"
```

### Cleanup Summary

| Resource | Expected State |
|---|---|
| SQS Standard Queue | Deleted |
| Remaining Test Messages | Deleted with queue |
| IAM Roles | None created |
| Lambda Functions | None created |
| EC2 Instances | None created |
| CloudWatch Alarms | None created |
| Local Evidence | Retained |
| Local Configuration | Retained but ignored by Git |

---

## 27. Incident Report Summary

### Incident Metadata

| Field | Value |
|---|---|
| Incident ID | INC-SQS-001 |
| Service | Amazon SQS |
| Environment | AWS Lab |
| Region | us-east-1 |
| Severity | Simulated production messaging failure |
| Affected Queue | sqs-lab01-orders |
| Error | QueueDoesNotExist |
| Root Cause | Missing or incorrect queue reference |
| Remediation | Create and verify queue |
| Verification | SendMessage, ReceiveMessage, DeleteMessage |
| Final Status | Resolved upon verification |

### Incident Timeline

| Stage | Action |
|---|---|
| Detection | QueueDoesNotExist observed |
| Investigation | Verified account and Region |
| Fault Validation | Confirmed missing queue |
| Additional Investigation | Tested wrong URL and Region |
| Root Cause | Incorrect resource reference |
| Remediation | Created intended queue |
| Recovery | Verified message delivery |
| Monitoring | Reviewed CloudWatch metrics |
| Closure | Deleted temporary lab queue |

The table describes the simulated incident sequence rather than actual wall-clock timestamps.

### Operational Lessons

- Verify infrastructure before debugging application code.
- Check queue names and URLs.
- Verify the correct AWS Region.
- Verify account ownership.
- Review IAM permissions when appropriate.
- Confirm recovery using actual messaging operations.
- Preserve troubleshooting evidence.
- Clean up temporary resources.

---

## 28. Interview Questions and Answers

### Q1. What is QueueDoesNotExist?

An SQS error indicating that the specified queue cannot be resolved in the request context.

### Q2. What commonly causes QueueDoesNotExist?

Incorrect queue name, incorrect URL, wrong AWS Region, wrong account, deleted queue, or access configuration problems.

### Q3. How do you find an SQS queue URL?

Use GetQueueUrl.

### Q4. What is the difference between queue URL and queue ARN?

The queue URL is used for SQS messaging APIs. The ARN identifies the queue as an AWS resource.

### Q5. Can an incorrect AWS Region cause QueueDoesNotExist?

Yes.

### Q6. How do you verify the AWS account?

Use STS GetCallerIdentity.

### Q7. How do you list queues?

Use ListQueues.

### Q8. What is the difference between Standard and FIFO queues?

Standard queues provide highly scalable at-least-once delivery with best-effort ordering. FIFO queues provide ordering within message groups and message deduplication.

### Q9. Does ReceiveMessage delete a message?

No.

### Q10. What is a receipt handle?

A token returned by ReceiveMessage that is used to delete or change the visibility of a received message.

### Q11. What is visibility timeout?

The period during which a received message is temporarily hidden from other consumers.

### Q12. What happens if a message is not deleted?

After its visibility timeout expires, it can become visible and be received again.

### Q13. Why might ReceiveMessage return an empty result?

There may be no visible messages, messages may be delayed or in flight, or the receive request may return empty because of distributed polling behavior.

### Q14. How can IAM affect SQS troubleshooting?

IAM identity policies and queue resource policies control permitted operations.

### Q15. How can you prevent queue configuration errors?

Use infrastructure as code, validated resource references, and deployment checks.

### Q16. Why should applications avoid hardcoded queue URLs?

Hardcoded values may become incorrect when environments, Regions, accounts, or infrastructure change.

### Q17. How do you monitor SQS message activity?

Use CloudWatch metrics such as NumberOfMessagesSent and ApproximateNumberOfMessagesVisible.

### Q18. Why is long polling useful?

It reduces unnecessary empty receives and can improve message retrieval efficiency.

### Q19. How do you safely delete an SQS queue?

Verify its URL, ARN, and ownership before calling DeleteQueue.

### Q20. How would you explain this lab in a technical interview?

I created a production-style Amazon SQS troubleshooting lab using AWS CLI and WSL2 Ubuntu.

I intentionally reproduced QueueDoesNotExist by attempting to retrieve a queue that had not been created.

I also tested an incorrect queue URL and investigated how using the wrong AWS Region affects queue discovery.

I verified my AWS account and Region using STS and AWS CLI, listed available queues, and inspected the failure responses.

After identifying the root cause, I created the correct SQS Standard queue.

I retrieved its queue URL, verified its ARN and configuration, and successfully sent and received test messages.

I also used DeleteMessage to complete the message lifecycle.

Finally, I reviewed CloudWatch metrics, IAM security considerations, and safely deleted the temporary queue.

This lab demonstrated SQS resource discovery, messaging troubleshooting, AWS CLI operations, and production incident investigation.

---

## 29. Repository Structure

```text
aws-sqs-troubleshooting-labs/
│
├── README.md
├── .gitignore
│
├── 01-queue-does-not-exist/
│   ├── README.md
│   ├── .gitignore
│   ├── lab01-resources.env
│   │
│   └── evidence/
│       ├── missing-queue-output.json
│       ├── missing-queue-error.log
│       ├── incorrect-url-output.json
│       ├── incorrect-url-error.log
│       ├── wrong-region-output.json
│       ├── wrong-region-error.log
│       ├── queue-attributes.json
│       ├── send-message.json
│       ├── received-messages.json
│       └── messages-sent-metrics.json
│
├── 02-sendmessage-access-denied/
├── 03-messages-not-being-received/
├── 04-visibility-timeout-misconfiguration/
├── 05-messages-processed-multiple-times/
├── 06-dlq-not-receiving-messages/
├── 07-fifo-message-deduplication/
├── 08-lambda-sqs-event-source-failure/
├── 09-poison-message-investigation/
└── 10-queue-backlog-processing-delay/
```

This represents the intended local structure after performing the lab.

Evidence files are generated by the corresponding troubleshooting commands.

### Recommended Public GitHub Structure

```text
01-queue-does-not-exist/
├── README.md
└── .gitignore
```

### File Descriptions

| File | Purpose |
|---|---|
| README.md | Complete production-style troubleshooting documentation |
| .gitignore | Excludes local evidence and configuration |
| lab01-resources.env | AWS lab variables |
| missing-queue-output.json | Failed queue lookup stdout |
| missing-queue-error.log | Missing queue error |
| incorrect-url-output.json | Invalid URL request stdout |
| incorrect-url-error.log | Incorrect URL failure |
| wrong-region-output.json | Wrong-Region request stdout |
| wrong-region-error.log | Region mismatch evidence |
| queue-attributes.json | Recovered queue configuration |
| send-message.json | Successful SendMessage evidence |
| received-messages.json | Successful ReceiveMessage evidence |
| messages-sent-metrics.json | CloudWatch message activity |

### Recommended Root `.gitignore`

```gitignore
# Amazon SQS Lab 01
01-queue-does-not-exist/evidence/
01-queue-does-not-exist/lab01-resources.env

# Local environment
.env
.env.*
*-resources.env

# Logs
*.log

# Python
__pycache__/
*.pyc
.venv/

# Credentials
*.pem
*.key
```

Do not commit credentials, secrets, or unreviewed account-specific evidence.

---

## 30. Lessons Learned and Skills Demonstrated

### Lessons Learned

This lab demonstrates how Amazon SQS applications can experience messaging failures because of incorrect queue configuration.

We started by verifying AWS CLI, authentication, account identity, and Region.

We then reproduced QueueDoesNotExist by attempting to retrieve a queue that did not exist.

Next, we investigated an incorrect queue URL and demonstrated that SendMessage could not deliver a message to the missing resource.

We also investigated how an incorrect AWS Region can cause queue discovery failures.

After identifying the root causes, we created the intended SQS Standard queue.

We verified the queue URL, ARN, visibility timeout, long polling configuration, and resource tags.

We then sent test messages to the queue and successfully received them.

We used a receipt handle to delete a processed message and complete the basic SQS message lifecycle.

Finally, we investigated CloudWatch metrics, reviewed IAM and queue security considerations, performed root cause analysis, and deleted the temporary AWS resources.

**Key Lesson:** When an SQS application reports QueueDoesNotExist, verify the queue name, URL, AWS account, Region, and permissions before assuming that the SQS service itself is unavailable.

### Skills Demonstrated

- Amazon SQS.
- Standard queues.
- QueueDoesNotExist troubleshooting.
- AWS CLI v2.
- WSL2 Ubuntu.
- Linux Bash.
- AWS STS.
- AWS Region troubleshooting.
- Queue discovery.
- GetQueueUrl.
- ListQueues.
- CreateQueue.
- GetQueueAttributes.
- SendMessage.
- ReceiveMessage.
- DeleteMessage.
- Receipt handles.
- Visibility timeout fundamentals.
- Long polling.
- CloudWatch SQS metrics.
- IAM least privilege.
- Resource tagging.
- Root cause analysis.
- Production incident investigation.
- AWS resource cleanup.

### Final Outcome

| Item | Expected Result |
|---|---|
| Incident | INC-SQS-001 |
| Scenario | Queue Does Not Exist |
| Region | us-east-1 |
| Queue | sqs-lab01-orders |
| Queue Type | Standard |
| Fault 01 | Missing queue |
| Fault 02 | Incorrect queue URL |
| Fault 03 | Incorrect Region |
| Error | QueueDoesNotExist |
| Root Cause | Incorrect or missing queue reference |
| Remediation | Create correct queue |
| Queue URL | Verified |
| Queue ARN | Verified |
| SendMessage | Successful |
| ReceiveMessage | Successful |
| DeleteMessage | Successful |
| CloudWatch | Investigated |
| Cleanup | Queue deleted |
| Incident Status | Resolved upon successful verification |

**Key Takeaway:** Reliable cloud messaging depends on correct queue identification, AWS account and Region configuration, IAM authorization, and verification of the complete message lifecycle.

---

## Official AWS Documentation

- [Amazon SQS Developer Guide](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/welcome.html)
- [Troubleshooting Amazon SQS API Errors](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/troubleshooting-api-errors.html)
- [AWS CLI — ListQueues](https://docs.aws.amazon.com/cli/latest/reference/sqs/list-queues.html)
- [AWS CLI — GetQueueUrl](https://docs.aws.amazon.com/cli/latest/reference/sqs/get-queue-url.html)
- [AWS CLI — CreateQueue](https://docs.aws.amazon.com/cli/latest/reference/sqs/create-queue.html)
- [AWS CLI — GetQueueAttributes](https://docs.aws.amazon.com/cli/latest/reference/sqs/get-queue-attributes.html)
- [AWS CLI — SendMessage](https://docs.aws.amazon.com/cli/latest/reference/sqs/send-message.html)
- [AWS CLI — ReceiveMessage](https://docs.aws.amazon.com/cli/latest/reference/sqs/receive-message.html)
- [AWS CLI — DeleteMessage](https://docs.aws.amazon.com/cli/latest/reference/sqs/delete-message.html)
- [AWS CLI — DeleteQueue](https://docs.aws.amazon.com/cli/latest/reference/sqs/delete-queue.html)
- [Amazon SQS Visibility Timeout](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html)
- [Amazon SQS Long Polling](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-short-and-long-polling.html)
- [Amazon SQS CloudWatch Metrics](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-available-cloudwatch-metrics.html)
- [Amazon SQS Pricing](https://aws.amazon.com/sqs/pricing/)