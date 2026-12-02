# Lab 09 — Amazon SQS Poison Message Investigation

**Production-Style AWS Cloud Engineering & Cloud Security Engineering Troubleshooting**

## Overview

This lab demonstrates how to investigate an Amazon SQS poison message that repeatedly fails processing through an AWS Lambda consumer and eventually moves to a dead-letter queue (DLQ).

Amazon Simple Queue Service (SQS) is widely used to decouple application components and support asynchronous message processing.

AWS Lambda integrates with SQS through an event source mapping. The Lambda service polls SQS, invokes the configured function, and manages the acknowledgment of successfully processed messages.

However, some messages contain invalid data that the consumer cannot process.

These messages may repeatedly fail, become available again after their visibility timeout expires, and eventually reach a configured DLQ.

This creates a production troubleshooting scenario in which Cloud Engineers must determine whether failures originate from:

- Invalid application messages.
- Lambda application errors.
- Incorrect queue configuration.
- IAM permissions.
- Downstream service failures.
- Visibility timeout settings.
- Event source mapping problems.

In this lab, we deploy a Python Lambda consumer that validates incoming order messages.

We establish a healthy processing baseline using a valid order.

Next, we intentionally send an invalid order containing an unsupported payment token.

The Lambda consumer detects the invalid payload, logs an application error, and raises an exception.

SQS retries the message after visibility timeout expiration.

When the message exceeds the configured receive threshold, SQS automatically transfers it to the DLQ.

We investigate the Lambda logs, error messages, receive counts, event source mapping, and DLQ message contents to identify the root cause.

Finally, we send a corrected test payload, verify successful processing, review production security considerations, and delete the temporary resources.

### Key Learning Outcome

**A poison message is an application-processing problem, not necessarily an SQS infrastructure failure. Reliable cloud systems must validate messages, isolate repeated failures, preserve diagnostic evidence, and recover without creating duplicate business operations.**

---

## 01. Incident Metadata

| Item | Configuration |
|---|---|
| Incident ID | INC-SQS-009 |
| Lab Name | Poison Message Investigation |
| Difficulty | Advanced |
| Primary Services | Amazon SQS, AWS Lambda |
| Supporting Services | IAM, CloudWatch Logs, CloudWatch Metrics |
| AWS Region | `us-east-1` |
| Environment | WSL2 Ubuntu |
| Tools | AWS CLI v2, Python 3.12, Bash, jq, zip |
| Source Queue | `sqs-lab09-orders` |
| Dead-Letter Queue | `sqs-lab09-orders-dlq` |
| Lambda Function | `sqs-lab09-order-processor` |
| IAM Role | `sqs-lab09-lambda-role` |
| Lambda Timeout | 3 seconds |
| Lambda Memory | 128 MB |
| SQS Visibility Timeout | 18 seconds |
| Event Source Batch Size | 1 |
| DLQ maxReceiveCount | 3 (lab only) |
| DLQ Retention | 14 days |
| Healthy Message | `ORD-9001` |
| Poison Message | `ORD-9002` |
| Recovery Test Message | `ORD-9003` |
| Injected Error | `INVALID_PAYMENT_TOKEN` |
| Root Cause | Invalid message payload |
| Remediation | Validate and correct payload |
| Verification | Lambda logs, receive attempts, DLQ contents |
| Project Tag | SQS-Troubleshooting-Lab09 |
| Cleanup | Delete SQS, Lambda, IAM and logging resources |

---

## 02. Learning Objectives

By completing this lab, engineers should understand:

1. Amazon SQS poison messages.
2. AWS Lambda SQS event source mappings.
3. Lambda exception-based processing failures.
4. SQS message visibility timeout.
5. ApproximateReceiveCount.
6. Automatic SQS redrive.
7. Dead-letter queue investigation.
8. RedrivePolicy configuration.
9. Lambda application logging.
10. CloudWatch error investigation.
11. Python message validation.
12. Permanent versus transient failures.
13. Message acknowledgment behavior.
14. Message replay considerations.
15. Idempotent consumer design.
16. Partial batch failure reporting.
17. IAM least-privilege principles.
18. CloudWatch operational metrics.
19. Production incident root cause analysis.
20. AWS resource cleanup.

---

## 03. Production Incident Scenario

### Business Context

An e-commerce company processes customer orders asynchronously.

When a customer submits an order, the application publishes a JSON message to Amazon SQS.

AWS Lambda receives the message and validates the order before processing it.

The application expects a valid payment token.

### Normal Processing

```text
Customer Application
         |
         v
Order Producer
         |
         v
Amazon SQS Source Queue
         |
         v
Lambda Event Source Mapping
         |
         v
Python Lambda Consumer
         |
         v
Validate Order
         |
         v
ORDER_PROCESSED
         |
         v
Successful Acknowledgment
```

### Production Failure

An order arrives with an invalid payment token.

Example:

```json
{
  "order_id": "ORD-9002",
  "payment_token": "INVALID"
}
```

The Lambda function rejects the message.

The invocation fails, leaving the message unacknowledged.

After its visibility timeout expires, SQS makes the message available again.

Repeated failures eventually cause SQS to move it to the configured DLQ.

### Production Symptoms

- SendMessage succeeds.
- Lambda is invoked.
- Lambda logs application exceptions.
- The same order ID appears repeatedly in logs.
- ApproximateReceiveCount increases.
- Lambda Errors increases.
- The message does not complete processing.
- The poison message eventually reaches the DLQ.

### Potential Business Impact

- Delayed order processing.
- Increased Lambda invocation costs.
- Repeated application exceptions.
- Unnecessary processing retries.
- Growing queue backlogs.
- Delayed customer transactions.
- Potential duplicate processing during recovery.
- Additional operational investigation work.

### Incident Objective

Identify why the message repeatedly fails, confirm DLQ isolation, and demonstrate a safe corrected-payload processing path.

---

## 04. AWS Architecture

### Healthy Architecture

```text
              Order Application
                     |
                     v
                  Amazon SQS
                     |
                     v
             Lambda Event Source
                  Mapping
                     |
                     v
                AWS Lambda
                     |
                     v
                JSON Validation
                     |
                     v
                Valid Payload
                     |
                     v
              ORDER_PROCESSED
                     |
                     v
             CloudWatch Logs
                     |
                     v
              Message Deleted
```

### Faulty Architecture

```text
                Order Producer
                      |
                      v
                 Source Queue
                      |
                      v
                 Poison Order
                      |
                      v
                  AWS Lambda
                      |
                      v
              Validate Payment Token
                      |
                      v
               INVALID_PAYMENT_TOKEN
                      |
                      v
               Lambda Exception
                      |
                      v
                 CloudWatch Logs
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
              Receive Count Exceeded
                      |
                      v
                Dead-Letter Queue
```

### Recovery Architecture

```text
                  DLQ Investigation
                         |
                         v
                  Identify Error
                         |
                         v
                  Correct Test Data
                         |
                         v
                    SendMessage
                         |
                         v
                    Source Queue
                         |
                         v
                    AWS Lambda
                         |
                         v
                  Validation Success
                         |
                         v
                   ORDER_PROCESSED
                         |
                         v
                    CloudWatch Logs
```

---

## 05. Understanding Poison Messages

A poison message is a message that repeatedly fails processing.

### Common Causes

- Invalid JSON.
- Missing required fields.
- Unsupported message schema.
- Incorrect field types.
- Invalid business data.
- Unexpected application assumptions.
- Serialization failures.
- Permanent validation errors.
- Consumer application bugs.

### Example

```json
{
  "order_id": "ORD-9002",
  "payment_token": "INVALID"
}
```

The consumer requires:

```text
payment_token = PAYMENT_OK
```

The payload therefore fails validation.

### Important Distinction

Not every failed message is a poison message.

A temporary database outage may cause a valid message to fail temporarily.

A permanently invalid payload may fail every time until the data or application is corrected.

### Production Recommendation

Classify failures into:

| Failure Type | Example | Typical Response |
|---|---|---|
| Transient | Database unavailable | Retry safely |
| Permanent | Invalid required field | Investigate and correct |
| Authorization | Access denied | Review permissions |
| Application Bug | Unhandled exception | Fix application |
| Dependency Failure | External API outage | Retry with backoff |

---

## 06. Understanding Lambda–SQS Retry Behavior

The Lambda service polls SQS and invokes the function with message batches.

If an invocation fails, Lambda does not acknowledge the failed batch as successfully processed.

The messages can become available again after their visibility timeout expires.

### Message Lifecycle

```text
Source Queue
     |
     v
ReceiveMessage
     |
     v
Lambda Invocation
     |
     v
Processing Failure
     |
     v
Message Remains In-Flight
     |
     v
Visibility Timeout Expires
     |
     v
Message Available Again
     |
     v
Another Receive
```

### Important Properties

| Configuration | Value |
|---|---|
| Lambda Timeout | 3 seconds |
| SQS Visibility Timeout | 18 seconds |
| Batch Size | 1 |
| maxReceiveCount | 3 |

The 18-second visibility timeout follows the six-times-function-timeout baseline.

The DLQ receive threshold of three is deliberately low for this isolated lab. For typical Lambda–SQS production integrations, AWS recommends allowing at least five receives to accommodate retries.

### Important Lesson

A Lambda exception does not immediately move a message to the DLQ.

SQS redrive depends on the source queue's receive count and RedrivePolicy.

---

## 07. Understanding Dead-Letter Queue Redrive

### Source Queue Configuration

The source queue contains a RedrivePolicy specifying:

```json
{
  "deadLetterTargetArn": "arn:aws:sqs:us-east-1:123456789012:sqs-lab09-orders-dlq",
  "maxReceiveCount": 3
}
```

The account number is illustrative.

### Key Fields

| Field | Purpose |
|---|---|
| deadLetterTargetArn | Destination DLQ |
| maxReceiveCount | Receive threshold for redrive |

### Redrive Workflow

```text
Receive Attempt 1
        |
        v
Lambda Failure
        |
        v
Receive Attempt 2
        |
        v
Lambda Failure
        |
        v
Receive Attempt 3
        |
        v
Lambda Failure
        |
        v
Threshold Exceeded
        |
        v
Automatic DLQ Transfer
```

The exact number of observed invocations before movement can vary with timing and redrive behavior.

### Important Note

SQS automatically moves eligible messages.

The application should not assume it must manually send poison messages to the DLQ.

---

## 08. Understanding ApproximateReceiveCount

SQS includes ApproximateReceiveCount as a message system attribute.

It indicates approximately how many times the message has been received.

### Example

```text
First Receive:
ApproximateReceiveCount = 1

Second Receive:
ApproximateReceiveCount = 2

Third Receive:
ApproximateReceiveCount = 3
```

### Why It Matters

Increasing receive counts can indicate:

- Repeated consumer failures.
- Visibility timeout expiration.
- Missing successful acknowledgments.
- Application retry activity.
- Potential poison messages.

### Limitation

ApproximateReceiveCount does not directly measure completed business operations.

A message may be received repeatedly without successfully processing even once.

---

## 09. Prerequisites and Safety

### Required Tools

- WSL2 Ubuntu.
- AWS CLI v2.
- Python 3.
- Bash.
- jq.
- zip.
- AWS credentials.

### Required Resource Types

- Two SQS Standard queues.
- One Lambda function.
- One dedicated IAM execution role.
- One Lambda event source mapping.
- One CloudWatch log group created through Lambda execution.

### Relevant IAM Actions

```text
sts:GetCallerIdentity

sqs:CreateQueue
sqs:GetQueueUrl
sqs:GetQueueAttributes
sqs:SetQueueAttributes
sqs:SendMessage
sqs:ReceiveMessage
sqs:DeleteMessage
sqs:ListQueueTags
sqs:DeleteQueue

lambda:CreateFunction
lambda:GetFunction
lambda:GetFunctionConfiguration
lambda:CreateEventSourceMapping
lambda:GetEventSourceMapping
lambda:DeleteEventSourceMapping
lambda:ListTags
lambda:DeleteFunction

iam:CreateRole
iam:PassRole
iam:GetRole
iam:AttachRolePolicy
iam:ListAttachedRolePolicies
iam:ListRoleTags
iam:DetachRolePolicy
iam:DeleteRole

logs:FilterLogEvents
logs:DescribeLogGroups
logs:DeleteLogGroup

cloudwatch:GetMetricStatistics
```

These are relevant actions rather than a complete IAM policy.

### Safety Requirements

- Use dedicated lab resources.
- Do not modify production queues.
- Do not use actual payment credentials.
- Use fabricated order payloads.
- Keep retries bounded.
- Protect DLQ message contents.
- Verify resource ownership before deletion.
- Review evidence files before publishing.
- Delete temporary AWS resources after testing.

### Project Tag

```text
Project = SQS-Troubleshooting-Lab09
```

---

## 10. Prepare WSL2 Ubuntu

### Step 1 — Create the Directory

```bash
cd ~/aws-sqs-troubleshooting-labs

mkdir -p 09-poison-message-investigation

cd 09-poison-message-investigation

mkdir -p evidence
```

### Step 2 — Verify Tools

```bash
aws --version
python3 --version
jq --version
zip -v | head -n 2
```

### Step 3 — Install Missing Dependencies

```bash
sudo apt update

sudo apt install -y jq zip python3
```

### Step 4 — Verify AWS Identity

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

export SOURCE_QUEUE_NAME="sqs-lab09-orders"
export DLQ_NAME="sqs-lab09-orders-dlq"

export FUNCTION_NAME="sqs-lab09-order-processor"
export ROLE_NAME="sqs-lab09-lambda-role"

export PROJECT_TAG="SQS-Troubleshooting-Lab09"

export SOURCE_QUEUE_ARN="arn:aws:sqs:${AWS_REGION}:${ACCOUNT_ID}:${SOURCE_QUEUE_NAME}"

export DLQ_ARN="arn:aws:sqs:${AWS_REGION}:${ACCOUNT_ID}:${DLQ_NAME}"

export ROLE_ARN="arn:aws:iam::${ACCOUNT_ID}:role/${ROLE_NAME}"

export LOG_GROUP="/aws/lambda/${FUNCTION_NAME}"
```

### Step 6 — Verify Variables

```bash
echo "$AWS_REGION"
echo "$ACCOUNT_ID"
echo "$SOURCE_QUEUE_NAME"
echo "$DLQ_NAME"
echo "$FUNCTION_NAME"
echo "$ROLE_ARN"
```

### Step 7 — Create `.gitignore`

```bash
cat > .gitignore <<'EOF'
evidence/
lab09-resources.env

*.zip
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

## 11. Verify Existing AWS Resources

Before creating the resources, verify that the dedicated names are available.

### Step 1 — Check Source Queue

```bash
aws sqs get-queue-url \
  --queue-name "$SOURCE_QUEUE_NAME" \
  --region "$AWS_REGION"
```

### Step 2 — Check DLQ

```bash
aws sqs get-queue-url \
  --queue-name "$DLQ_NAME" \
  --region "$AWS_REGION"
```

### Step 3 — Check Lambda

```bash
aws lambda get-function \
  --function-name "$FUNCTION_NAME" \
  --region "$AWS_REGION"
```

### Step 4 — Check IAM Role

```bash
aws iam get-role \
  --role-name "$ROLE_NAME"
```

Expected for a clean environment: resource-not-found responses.

If any resource already exists, verify ownership before proceeding.

---

## 12. Create the Dead-Letter Queue

### Step 1 — Create DLQ

```bash
aws sqs create-queue \
  --queue-name "$DLQ_NAME" \
  --attributes \
    MessageRetentionPeriod=1209600 \
  --tags "Project=$PROJECT_TAG" \
  --region "$AWS_REGION"
```

The retention period is 14 days.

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

### Step 4 — Save Evidence

```bash
aws sqs get-queue-attributes \
  --queue-url "$DLQ_URL" \
  --attribute-names All \
  --region "$AWS_REGION" \
  > evidence/dlq-baseline.json
```

### Important Detail

The DLQ should retain failed messages long enough for investigation.

For Standard queues, a DLQ retention period longer than the source queue's retention period is generally recommended.

---

## 13. Create Source Queue With RedrivePolicy

### Step 1 — Create the Redrive Policy

```bash
jq -n \
  --arg arn "$DLQ_ARN" \
  '{
    deadLetterTargetArn: $arn,
    maxReceiveCount: 3
  }' > redrive-policy.json
```

### Step 2 — Create Source Queue Attributes

```bash
jq -n \
  --arg policy "$(jq -c . redrive-policy.json)" \
  '{
    VisibilityTimeout: "18",
    ReceiveMessageWaitTimeSeconds: "10",
    RedrivePolicy: $policy
  }' > source-attributes.json
```

### Step 3 — Inspect the Configuration

```bash
jq . source-attributes.json
```

### Step 4 — Create Source Queue

```bash
aws sqs create-queue \
  --queue-name "$SOURCE_QUEUE_NAME" \
  --attributes file://source-attributes.json \
  --tags "Project=$PROJECT_TAG" \
  --region "$AWS_REGION"
```

### Step 5 — Retrieve Source Queue URL

```bash
export SOURCE_QUEUE_URL=$(aws sqs get-queue-url \
  --queue-name "$SOURCE_QUEUE_NAME" \
  --query QueueUrl \
  --output text \
  --region "$AWS_REGION")
```

### Step 6 — Verify Redrive Policy

```bash
aws sqs get-queue-attributes \
  --queue-url "$SOURCE_QUEUE_URL" \
  --attribute-names \
    QueueArn \
    VisibilityTimeout \
    RedrivePolicy \
  --region "$AWS_REGION"
```

### Step 7 — Save Evidence

```bash
aws sqs get-queue-attributes \
  --queue-url "$SOURCE_QUEUE_URL" \
  --attribute-names All \
  --region "$AWS_REGION" \
  > evidence/source-baseline.json
```

### Expected Configuration

| Attribute | Expected |
|---|---|
| VisibilityTimeout | 18 |
| ReceiveMessageWaitTimeSeconds | 10 |
| maxReceiveCount | 3 |
| DLQ destination | sqs-lab09-orders-dlq |

---

## 14. Create the Lambda Execution Role

### Step 1 — Create Trust Policy

Create `trust-policy.json`:

```bash
cat > trust-policy.json <<'EOF'
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Service": "lambda.amazonaws.com"
      },
      "Action": "sts:AssumeRole"
    }
  ]
}
EOF
```

### Step 2 — Create IAM Role

```bash
aws iam create-role \
  --role-name "$ROLE_NAME" \
  --assume-role-policy-document file://trust-policy.json \
  --tags "Key=Project,Value=$PROJECT_TAG"
```

### Step 3 — Attach Execution Policy

```bash
aws iam attach-role-policy \
  --role-name "$ROLE_NAME" \
  --policy-arn \
    arn:aws:iam::aws:policy/service-role/AWSLambdaSQSQueueExecutionRole
```

### Step 4 — Verify Role

```bash
aws iam get-role \
  --role-name "$ROLE_NAME"
```

### Step 5 — Verify Policy Attachment

```bash
aws iam list-attached-role-policies \
  --role-name "$ROLE_NAME"
```

Expected:

```text
AWSLambdaSQSQueueExecutionRole
```

### Production Consideration

For a real production function, prefer an execution policy scoped to the intended SQS queue and necessary CloudWatch Logs resources.

---

## 15. Create the Python Lambda Consumer

### Application Objective

Validate SQS order messages and log successful or failed processing attempts.

### Complete `lambda_function.py`

```python
import json
import logging

logger = logging.getLogger()
logger.setLevel(logging.INFO)


def lambda_handler(event, context):

    for record in event.get("Records", []):

        message_id = record["messageId"]

        receive_count = record.get(
            "attributes", {}
        ).get("ApproximateReceiveCount", "unknown")

        order_id = "UNKNOWN"

        try:

            body = json.loads(record["body"])

            order_id = body["order_id"]

            payment_token = body.get("payment_token")

            if not isinstance(order_id, str) or not order_id:

                raise ValueError("INVALID_ORDER_ID")

            if payment_token != "PAYMENT_OK":

                raise ValueError("INVALID_PAYMENT_TOKEN")

            logger.info(json.dumps({
                "event": "ORDER_PROCESSED",
                "order_id": order_id,
                "message_id": message_id,
                "receive_count": receive_count,
                "aws_request_id": context.aws_request_id
            }))

        except (ValueError, KeyError, TypeError) as error:

            logger.error(json.dumps({
                "event": "POISON_MESSAGE_DETECTED",
                "order_id": order_id,
                "message_id": message_id,
                "receive_count": receive_count,
                "error": str(error),
                "aws_request_id": context.aws_request_id
            }))

            raise

    return {"statusCode": 200}
```

### Application Behavior

| Condition | Result |
|---|---|
| Valid order ID | Continue |
| Invalid order ID | Raise error |
| Payment token `PAYMENT_OK` | Continue |
| Invalid payment token | Raise ValueError |
| Valid processing | Log ORDER_PROCESSED |
| Invalid processing | Log POISON_MESSAGE_DETECTED |
| Exception raised | Lambda invocation fails |

### Step 1 — Verify Syntax

```bash
python3 -m py_compile lambda_function.py
```

### Step 2 — Package Lambda

```bash
zip lambda_function.zip lambda_function.py
```

### Step 3 — Deploy Function

```bash
aws lambda create-function \
  --function-name "$FUNCTION_NAME" \
  --runtime python3.12 \
  --handler lambda_function.lambda_handler \
  --role "$ROLE_ARN" \
  --zip-file fileb://lambda_function.zip \
  --timeout 3 \
  --memory-size 128 \
  --tags "Project=$PROJECT_TAG" \
  --region "$AWS_REGION"
```

### Step 4 — Wait for Activation

```bash
aws lambda wait function-active-v2 \
  --function-name "$FUNCTION_NAME" \
  --region "$AWS_REGION"
```

### Step 5 — Save Evidence

```bash
aws lambda get-function-configuration \
  --function-name "$FUNCTION_NAME" \
  --region "$AWS_REGION" \
  > evidence/lambda-baseline.json
```

### Important Limitation

The function uses fabricated test payment markers.

It does not process real payments, contact payment providers, or perform financial transactions.

---

## 16. Create the Event Source Mapping

### Step 1 — Create Mapping

```bash
aws lambda create-event-source-mapping \
  --function-name "$FUNCTION_NAME" \
  --event-source-arn "$SOURCE_QUEUE_ARN" \
  --batch-size 1 \
  --enabled \
  --region "$AWS_REGION" \
  > evidence/mapping-created.json
```

### Step 2 — Extract UUID

```bash
export MAPPING_UUID=$(jq -r \
  '.UUID' \
  evidence/mapping-created.json)

echo "$MAPPING_UUID"
```

### Step 3 — Inspect Mapping

```bash
aws lambda get-event-source-mapping \
  --uuid "$MAPPING_UUID" \
  --region "$AWS_REGION"
```

### Step 4 — Wait for Enabled State

```bash
for attempt in {1..20}; do

  STATE=$(aws lambda get-event-source-mapping \
    --uuid "$MAPPING_UUID" \
    --query State \
    --output text \
    --region "$AWS_REGION")

  echo "Mapping state: $STATE"

  [[ "$STATE" == "Enabled" ]] && break

  [[ "$STATE" == "Failed" ]] && break

  sleep 3

done

test "$STATE" = "Enabled" || {
  echo "Mapping did not become Enabled."
  exit 1
}
```

### Step 5 — Save Healthy Mapping

```bash
aws lambda get-event-source-mapping \
  --uuid "$MAPPING_UUID" \
  --region "$AWS_REGION" \
  > evidence/mapping-healthy.json
```

### Mapping Configuration

| Parameter | Value |
|---|---|
| Event Source | Source SQS queue |
| Destination | Lambda function |
| BatchSize | 1 |
| Enabled | True |

### Why BatchSize=1?

Each invocation processes one message.

This isolates the poison-message behavior and avoids retrying valid records together with an invalid record in the same batch.

---

## 17. Establish a Healthy Baseline

### Step 1 — Send ORD-9001

```bash
aws sqs send-message \
  --queue-url "$SOURCE_QUEUE_URL" \
  --message-body '{"order_id":"ORD-9001","payment_token":"PAYMENT_OK"}' \
  --region "$AWS_REGION" \
  > evidence/healthy-send.json
```

### Step 2 — Verify SendMessage

```bash
jq . evidence/healthy-send.json
```

### Step 3 — Check CloudWatch Logs

```bash
aws logs filter-log-events \
  --log-group-name "$LOG_GROUP" \
  --filter-pattern '"ORD-9001"' \
  --region "$AWS_REGION" \
  > evidence/healthy-logs.json
```

Log delivery may take time.

If the log group does not yet exist, wait for the first invocation to create it before querying again.

### Step 4 — Verify Processing

```bash
jq -e '
  [.events[]?.message
   | select(contains("ORDER_PROCESSED")
            and contains("ORD-9001"))]
  | length > 0
' evidence/healthy-logs.json
```

Expected after processing:

```text
true
```

### Step 5 — Inspect Queue

```bash
aws sqs get-queue-attributes \
  --queue-url "$SOURCE_QUEUE_URL" \
  --attribute-names \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesNotVisible \
  --region "$AWS_REGION"
```

Expected eventually:

```text
Visible Messages ≈ 0

In-Flight Messages ≈ 0
```

### Baseline Conclusion

The source queue, event source mapping, Lambda function, execution role, and CloudWatch logging are functioning correctly.

---

## 18. Fault Injection — Invalid Payment Token

### Production Fault

The producer sends an order with an invalid payment token.

### Step 1 — Send ORD-9002

```bash
aws sqs send-message \
  --queue-url "$SOURCE_QUEUE_URL" \
  --message-body '{"order_id":"ORD-9002","payment_token":"INVALID"}' \
  --region "$AWS_REGION" \
  > evidence/poison-send.json
```

### Step 2 — Capture MessageId

```bash
export POISON_MESSAGE_ID=$(jq -r \
  '.MessageId' \
  evidence/poison-send.json)

echo "$POISON_MESSAGE_ID"
```

### Step 3 — Verify SendMessage

```bash
jq -e '.MessageId != null' \
  evidence/poison-send.json
```

Expected:

```text
true
```

### Expected Failure

```text
ORD-9002
     |
     v
Lambda Receives Message
     |
     v
payment_token = INVALID
     |
     v
Validation Fails
     |
     v
ValueError: INVALID_PAYMENT_TOKEN
     |
     v
Lambda Invocation Fails
     |
     v
Message Not Deleted
     |
     v
Visibility Timeout Expires
     |
     v
Message Retried
```

### Fault Finding

The message reaches the Lambda consumer, but application-level validation prevents successful processing.

---

## 19. Investigate Lambda Exceptions

### Step 1 — Query Poison Logs

```bash
aws logs filter-log-events \
  --log-group-name "$LOG_GROUP" \
  --filter-pattern '"POISON_MESSAGE_DETECTED"' \
  --region "$AWS_REGION" \
  > evidence/poison-logs.json
```

### Step 2 — Inspect ORD-9002 Errors

```bash
jq -r '
  .events[]?.message
  | select(contains("ORD-9002"))
' evidence/poison-logs.json
```

Expected log contents include:

```json
{
  "event": "POISON_MESSAGE_DETECTED",
  "order_id": "ORD-9002",
  "receive_count": "1",
  "error": "INVALID_PAYMENT_TOKEN"
}
```

### Step 3 — Inspect Receive Counts

```bash
jq -r '
  .events[]?.message
  | fromjson?
  | select(.event == "POISON_MESSAGE_DETECTED"
           and .order_id == "ORD-9002")
  | .receive_count
' evidence/poison-logs.json
```

With repeated invocations, counts may increase.

### Step 4 — Inspect Mapping

```bash
aws lambda get-event-source-mapping \
  --uuid "$MAPPING_UUID" \
  --query '{
    State:State,
    LastProcessingResult:LastProcessingResult,
    StateTransitionReason:StateTransitionReason
  }' \
  --region "$AWS_REGION" \
  > evidence/poison-mapping.json
```

### Investigation Findings

| Check | Finding |
|---|---|
| SendMessage | Successful |
| Event Source Mapping | Enabled |
| Lambda Invoked | Yes |
| Message Validation | Failed |
| Logged Error | INVALID_PAYMENT_TOKEN |
| Receive Count | Increases |
| Processing Completed | No |
| Root Cause | Invalid payload |

### Important Observation

A Lambda event source mapping can remain Enabled even while the function repeatedly fails for a specific message.

---

## 20. Verify Automatic DLQ Transfer

### Objective

Observe ORD-9002 in the dead-letter queue after repeated Lambda failures.

### Step 1 — Create `investigate-poison.sh`

```bash
cat > investigate-poison.sh <<'EOF'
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
EOF

chmod +x investigate-poison.sh
```

### Step 2 — Validate Script

```bash
bash -n investigate-poison.sh
```

### Step 3 — Execute Investigation

```bash
./investigate-poison.sh
```

### Step 4 — Verify ORD-9002

```bash
jq -e '
  [.Messages[]?
    | .Body
    | fromjson?
    | select(.order_id == "ORD-9002")]
  | length > 0
' evidence/poison-in-dlq.json
```

Expected:

```text
true
```

### Step 5 — Inspect the DLQ Message

```bash
jq '
  .Messages[]?
  | select((.Body | fromjson? | .order_id) == "ORD-9002")
  | {
      MessageId,
      Body,
      Attributes
    }
' evidence/poison-in-dlq.json
```

### Important Observation

The investigation script receives the poison message from the DLQ.

Therefore, it may temporarily be in-flight.

An approximate visible message count of zero does not mean DLQ transfer failed.

The actual ReceiveMessage evidence is more reliable for this lab.

---

## 21. Root Cause Analysis

### Primary Root Cause

The order payload contained a payment token that failed the Lambda consumer's validation rule.

The consumer raised an exception each time the message was delivered.

The message remained unacknowledged and was eventually transferred to the DLQ.

### Five Whys

**Why 1 — Why did ORD-9002 reach the DLQ?**

It repeatedly failed Lambda processing.

**Why 2 — Why did Lambda processing fail?**

The payment token failed validation.

**Why 3 — Why was the payment token invalid?**

The producer supplied `INVALID` instead of the expected fabricated test value.

**Why 4 — Why did retries not resolve the issue?**

The underlying payload remained unchanged.

**Why 5 — How can the incident be prevented?**

Validate messages before publishing, enforce message schemas, monitor failure reasons, and implement a controlled recovery workflow.

### Root Cause Diagram

```text
Producer Sends ORD-9002
           |
           v
Invalid Payment Token
           |
           v
Lambda Validation Fails
           |
           v
ValueError Raised
           |
           v
Lambda Invocation Fails
           |
           v
Message Retried
           |
           v
Repeated Validation Failure
           |
           v
DLQ Transfer
```

### Root Cause Classification

| Category | Finding |
|---|---|
| SQS Infrastructure | Working |
| Lambda Infrastructure | Working |
| Event Source Mapping | Enabled |
| IAM Permissions | Sufficient for test |
| Application Logic | Validation correctly rejected message |
| Message Data | Invalid |
| Failure Type | Permanent payload validation |
| Primary Root Cause | Invalid payment token |

### Key Lesson

A DLQ may be evidence that infrastructure is correctly isolating a failure rather than evidence that the queue itself is broken.

---

## 22. Remediation — Corrected Message Processing

### Remediation Objective

Verify that a valid payload can be successfully processed after identifying the poison-message cause.

### Step 1 — Inspect Invalid Payload

```bash
jq -r '
  .Messages[]?
  | select((.Body | fromjson? | .order_id) == "ORD-9002")
  | .Body
' evidence/poison-in-dlq.json
```

Expected:

```json
{
  "order_id": "ORD-9002",
  "payment_token": "INVALID"
}
```

### Step 2 — Create Corrected Test Payload

Create `corrected-order.json`:

```bash
cat > corrected-order.json <<'EOF'
{
  "order_id": "ORD-9003",
  "payment_token": "PAYMENT_OK",
  "recovery_of": "ORD-9002"
}
EOF
```

### Step 3 — Send Corrected Test Message

```bash
aws sqs send-message \
  --queue-url "$SOURCE_QUEUE_URL" \
  --message-body file://corrected-order.json \
  --region "$AWS_REGION" \
  > evidence/recovery-send.json
```

### Step 4 — Verify SendMessage

```bash
jq -e '.MessageId != null' \
  evidence/recovery-send.json
```

Expected:

```text
true
```

### Step 5 — Check Lambda Logs

```bash
aws logs filter-log-events \
  --log-group-name "$LOG_GROUP" \
  --filter-pattern '"ORD-9003"' \
  --region "$AWS_REGION" \
  > evidence/recovery-logs.json
```

### Step 6 — Verify Successful Processing

```bash
jq -e '
  [.events[]?.message
   | select(contains("ORDER_PROCESSED")
            and contains("ORD-9003"))]
  | length > 0
' evidence/recovery-logs.json
```

Expected after processing and log delivery:

```text
true
```

### Remediation Finding

The corrected test message satisfies the Lambda validation rules and processes successfully.

### Important Production Limitation

ORD-9003 is a new test message associated with the failed ORD-9002.

It does not demonstrate replaying or completing the original order.

In production, preserving the original business identity and avoiding duplicate business effects are essential.

A real replay procedure should use durable idempotency checks and account for any operations that may have succeeded before the original failure.

---

## 23. Optional — Remove Investigated DLQ Message

### Objective

Remove the original poison message after evidence has been captured.

This is appropriate for a disposable lab.

In production, preserve failed messages according to the organization's incident and recovery procedures.

### Step 1 — Receive Current DLQ Message

```bash
aws sqs receive-message \
  --queue-url "$DLQ_URL" \
  --max-number-of-messages 10 \
  --wait-time-seconds 10 \
  --region "$AWS_REGION" \
  > evidence/dlq-final-receive.json
```

If no message is returned, its previous visibility timeout may not have expired.

### Step 2 — Extract Receipt Handle

```bash
export POISON_RECEIPT=$(jq -r '
  .Messages[]?
  | select((.Body | fromjson? | .order_id) == "ORD-9002")
  | .ReceiptHandle
' evidence/dlq-final-receive.json)
```

### Step 3 — Delete Only the Matching Message

```bash
if [[ -n "$POISON_RECEIPT" ]]; then

  aws sqs delete-message \
    --queue-url "$DLQ_URL" \
    --receipt-handle "$POISON_RECEIPT" \
    --region "$AWS_REGION"

  echo "Poison message removed from DLQ."

else

  echo "ORD-9002 not currently available."

fi
```

### Safety Note

Deleting a message from the DLQ removes that particular stored copy.

It should not be used as a substitute for a business recovery or reconciliation procedure.

---

## 24. Verify Recovery

### Step 1 — Inspect Source Queue

```bash
aws sqs get-queue-attributes \
  --queue-url "$SOURCE_QUEUE_URL" \
  --attribute-names \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesNotVisible \
  --region "$AWS_REGION" \
  > evidence/source-after-recovery.json
```

### Step 2 — Inspect DLQ

```bash
aws sqs get-queue-attributes \
  --queue-url "$DLQ_URL" \
  --attribute-names \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesNotVisible \
  --region "$AWS_REGION" \
  > evidence/dlq-after-recovery.json
```

### Step 3 — Inspect Mapping

```bash
aws lambda get-event-source-mapping \
  --uuid "$MAPPING_UUID" \
  --region "$AWS_REGION" \
  > evidence/mapping-after-recovery.json
```

### Step 4 — Inspect Evidence

```bash
jq . evidence/source-after-recovery.json

jq . evidence/dlq-after-recovery.json

jq . evidence/mapping-after-recovery.json
```

### Expected Results

| Test | Expected |
|---|---|
| ORD-9001 | Processed |
| ORD-9002 | Failed validation |
| Error | INVALID_PAYMENT_TOKEN |
| Repeated receives | Observed |
| DLQ transfer | Verified |
| ORD-9003 | Processed |
| Mapping state | Enabled |
| Source queue | Drains |
| Original DLQ message | Retained or removed after investigation |

---

## 25. CloudWatch Investigation

### Relevant Metrics

| Metric | AWS Service | Purpose |
|---|---|---|
| Invocations | Lambda | Invocation activity |
| Errors | Lambda | Failed invocations |
| ApproximateNumberOfMessagesVisible | SQS | Available messages |
| ApproximateNumberOfMessagesNotVisible | SQS | In-flight messages |
| ApproximateAgeOfOldestMessage | SQS | Message age |

### Step 1 — Configure Time Window

```bash
export START_TIME=$(date -u -d '30 minutes ago' \
  '+%Y-%m-%dT%H:%M:%SZ')

export END_TIME=$(date -u \
  '+%Y-%m-%dT%H:%M:%SZ')
```

### Step 2 — Retrieve Lambda Errors

```bash
aws cloudwatch get-metric-statistics \
  --namespace AWS/Lambda \
  --metric-name Errors \
  --dimensions Name=FunctionName,Value="$FUNCTION_NAME" \
  --start-time "$START_TIME" \
  --end-time "$END_TIME" \
  --period 60 \
  --statistics Sum \
  --region "$AWS_REGION" \
  > evidence/lambda-errors.json
```

### Step 3 — Retrieve Lambda Invocations

```bash
aws cloudwatch get-metric-statistics \
  --namespace AWS/Lambda \
  --metric-name Invocations \
  --dimensions Name=FunctionName,Value="$FUNCTION_NAME" \
  --start-time "$START_TIME" \
  --end-time "$END_TIME" \
  --period 60 \
  --statistics Sum \
  --region "$AWS_REGION" \
  > evidence/lambda-invocations.json
```

### Step 4 — Retrieve DLQ Metrics

```bash
aws cloudwatch get-metric-statistics \
  --namespace AWS/SQS \
  --metric-name ApproximateNumberOfMessagesVisible \
  --dimensions Name=QueueName,Value="$DLQ_NAME" \
  --start-time "$START_TIME" \
  --end-time "$END_TIME" \
  --period 60 \
  --statistics Maximum \
  --region "$AWS_REGION" \
  > evidence/dlq-metrics.json
```

### Step 5 — Inspect Metrics

```bash
jq . evidence/lambda-errors.json

jq . evidence/lambda-invocations.json

jq . evidence/dlq-metrics.json
```

### Production Interpretation

Lambda Errors should increase when the poison message repeatedly causes exceptions.

The DLQ can receive the failed message after redrive conditions are satisfied.

CloudWatch data may appear with a delay.

For this short lab, Lambda application logs and the DLQ message body provide the strongest direct incident evidence.

---

## 26. Advanced Production Concepts

### A. Permanent vs. Transient Errors

Permanent errors are unlikely to succeed when the same unchanged payload is retried.

Transient errors may succeed after a dependency recovers.

### B. Partial Batch Responses

If a Lambda invocation receives several records and one fails, the entire batch can otherwise be retried.

Lambda supports `ReportBatchItemFailures` for reporting individual failed records.

Example response:

```python
return {
    "batchItemFailures": [
        {
            "itemIdentifier": failed_message_id
        }
    ]
}
```

The event source mapping must enable the feature, and the handler must implement the required response format correctly.

### C. Idempotent Processing

Repeated deliveries must not create duplicate business operations.

Use stable business identifiers and durable conditional processing when appropriate.

### D. DLQ Replay

Do not blindly replay messages before fixing the underlying issue.

A replay should preserve business identity and account for any previously completed side effects.

### E. Message Schema Validation

Define and enforce message contracts between producers and consumers.

### F. Observability

Record structured failure information that can identify the logical operation and root cause without exposing sensitive data.

---

## 27. Cloud Security Engineering Considerations

### Input Validation

Treat incoming SQS messages as untrusted input.

Validate JSON types, required fields, and application rules.

### Least-Privilege IAM

Restrict Lambda access to required queues and logging resources.

### DLQ Protection

Failed messages may contain sensitive information.

Use appropriate IAM and encryption controls.

### KMS

For customer-managed encryption keys, verify necessary permissions and key policies.

### Logging Security

Avoid logging actual payment credentials or unnecessary personal data.

### Idempotency

Protect the business workflow against duplicate deliveries and unsafe replay.

### Auditing

Record relevant configuration changes and application errors for incident investigation.

### Monitoring

Investigate repeated Lambda failures, unusual message receive counts, and DLQ accumulation.

### Security Principle

**A reliable cloud security architecture must assume that invalid messages, repeated deliveries, and processing failures will occur, and must handle them without exposing sensitive data or creating duplicate business effects.**

---

## 28. Cost Management and Cleanup

### Cost Considerations

| Resource | Potential Charges |
|---|---|
| SQS Source Queue | Request usage |
| SQS DLQ | Request usage |
| Lambda | Invocations and execution time |
| CloudWatch Logs | Log ingestion and storage |
| CloudWatch Metrics | Applicable monitoring usage |
| IAM Role | No separate standard IAM charge |

### Cost Controls

- Use a low-memory Lambda function.
- Send only fabricated messages.
- Limit poison-message retries.
- Keep the investigation loop bounded.
- Avoid unnecessary resources.
- Delete temporary resources after verification.

### Save Environment

```bash
cat > lab09-resources.env <<EOF
export AWS_REGION="$AWS_REGION"
export AWS_DEFAULT_REGION="$AWS_REGION"
export ACCOUNT_ID="$ACCOUNT_ID"
export SOURCE_QUEUE_NAME="$SOURCE_QUEUE_NAME"
export SOURCE_QUEUE_URL="$SOURCE_QUEUE_URL"
export SOURCE_QUEUE_ARN="$SOURCE_QUEUE_ARN"
export DLQ_NAME="$DLQ_NAME"
export DLQ_URL="$DLQ_URL"
export DLQ_ARN="$DLQ_ARN"
export FUNCTION_NAME="$FUNCTION_NAME"
export ROLE_NAME="$ROLE_NAME"
export ROLE_ARN="$ROLE_ARN"
export MAPPING_UUID="$MAPPING_UUID"
export LOG_GROUP="$LOG_GROUP"
export PROJECT_TAG="$PROJECT_TAG"
EOF

chmod 600 lab09-resources.env
```

Restore later:

```bash
source lab09-resources.env
```

### Cleanup Step 1 — Verify Tags

```bash
aws sqs list-queue-tags \
  --queue-url "$SOURCE_QUEUE_URL" \
  --region "$AWS_REGION"

aws sqs list-queue-tags \
  --queue-url "$DLQ_URL" \
  --region "$AWS_REGION"

aws lambda list-tags \
  --resource \
    "arn:aws:lambda:${AWS_REGION}:${ACCOUNT_ID}:function:${FUNCTION_NAME}" \
  --region "$AWS_REGION"

aws iam list-role-tags \
  --role-name "$ROLE_NAME"
```

Confirm all resources belong to Lab 09.

### Cleanup Step 2 — Delete Event Source Mapping

```bash
aws lambda delete-event-source-mapping \
  --uuid "$MAPPING_UUID" \
  --region "$AWS_REGION"
```

### Cleanup Step 3 — Wait for Mapping Deletion

```bash
for attempt in {1..30}; do

  RESULT=$(aws lambda get-event-source-mapping \
    --uuid "$MAPPING_UUID" \
    --region "$AWS_REGION" 2>&1) && STATUS=0 || STATUS=$?

  if [[ "$STATUS" -ne 0 ]]; then

    if [[ "$RESULT" == *"ResourceNotFoundException"* ]]; then
      echo "Event source mapping deleted."
      break
    fi

    echo "$RESULT"
    exit 1

  fi

  sleep 3

done
```

Confirm the mapping is absent before proceeding.

### Cleanup Step 4 — Delete Lambda

```bash
aws lambda delete-function \
  --function-name "$FUNCTION_NAME" \
  --region "$AWS_REGION"
```

### Cleanup Step 5 — Delete Source Queue

```bash
aws sqs delete-queue \
  --queue-url "$SOURCE_QUEUE_URL" \
  --region "$AWS_REGION"
```

### Cleanup Step 6 — Delete DLQ

```bash
aws sqs delete-queue \
  --queue-url "$DLQ_URL" \
  --region "$AWS_REGION"
```

### Cleanup Step 7 — Detach IAM Policy

```bash
aws iam detach-role-policy \
  --role-name "$ROLE_NAME" \
  --policy-arn \
    arn:aws:iam::aws:policy/service-role/AWSLambdaSQSQueueExecutionRole
```

### Cleanup Step 8 — Delete IAM Role

```bash
aws iam delete-role \
  --role-name "$ROLE_NAME"
```

### Cleanup Step 9 — Verify CloudWatch Log Group

```bash
aws logs describe-log-groups \
  --log-group-name-prefix "$LOG_GROUP" \
  --region "$AWS_REGION"
```

After confirming the exact log group belongs to the lab:

```bash
aws logs delete-log-group \
  --log-group-name "$LOG_GROUP" \
  --region "$AWS_REGION"
```

### Cleanup Step 10 — Verify Resources Are Removed

```bash
aws sqs get-queue-url \
  --queue-name "$SOURCE_QUEUE_NAME" \
  --region "$AWS_REGION"

aws sqs get-queue-url \
  --queue-name "$DLQ_NAME" \
  --region "$AWS_REGION"

aws lambda get-function \
  --function-name "$FUNCTION_NAME" \
  --region "$AWS_REGION"

aws iam get-role \
  --role-name "$ROLE_NAME"
```

Expected after deletion propagates: resource-not-found responses.

### Cleanup Summary

| Resource | Expected Final State |
|---|---|
| Source Queue | Deleted |
| Dead-Letter Queue | Deleted |
| Lambda Function | Deleted |
| Event Source Mapping | Deleted |
| Dedicated IAM Role | Deleted |
| Managed Policy Attachment | Detached |
| CloudWatch Log Group | Deleted |
| Existing Account Resources | Unchanged |
| Local Source Code | Retained |
| Local Evidence | Retained privately |

---

## 29. Incident Report and Interview Preparation

### Incident Report

| Field | Value |
|---|---|
| Incident ID | INC-SQS-009 |
| AWS Services | SQS, Lambda |
| Region | us-east-1 |
| Source Queue | sqs-lab09-orders |
| DLQ | sqs-lab09-orders-dlq |
| Lambda Function | sqs-lab09-order-processor |
| Fault Type | Permanent validation error |
| Healthy Order | ORD-9001 |
| Poison Order | ORD-9002 |
| Error | INVALID_PAYMENT_TOKEN |
| Root Cause | Invalid message payload |
| Recovery Test | ORD-9003 |
| DLQ Transfer | Expected after threshold |
| Verification | CloudWatch Logs and DLQ contents |
| Incident Status | Resolved upon successful verification |

### Simulated Incident Timeline

| Stage | Activity |
|---|---|
| Preparation | Created SQS queues |
| Redrive Setup | Configured maxReceiveCount |
| IAM Setup | Created execution role |
| Deployment | Created Python Lambda |
| Integration | Configured event source mapping |
| Healthy Baseline | ORD-9001 processed |
| Fault Injection | ORD-9002 sent |
| Detection | Lambda validation failure |
| Investigation | Error logs and receives inspected |
| Isolation | Message transferred to DLQ |
| Root Cause | Invalid payment token |
| Recovery Test | ORD-9003 processed |
| Monitoring | CloudWatch reviewed |
| Closure | Temporary resources deleted |

This represents the simulated lab sequence, not measured incident timestamps.

### Interview Questions and Answers

**Q1. What is a poison message?**

A message that repeatedly fails application processing.

**Q2. Why do poison messages occur?**

They can result from invalid data, schema mismatches, unsupported values, or consumer bugs.

**Q3. What happens when an SQS-triggered Lambda function throws an exception?**

The affected message batch is not successfully acknowledged and can be retried.

**Q4. What does visibility timeout control?**

The period during which a received message is temporarily hidden.

**Q5. What is ApproximateReceiveCount?**

A message attribute indicating approximately how many times it has been received.

**Q6. When does a message reach a DLQ?**

When it satisfies the source queue's configured redrive conditions.

**Q7. Does a Lambda exception immediately transfer a message to a DLQ?**

No. SQS redrive depends on the receive count and source queue configuration.

**Q8. What is the difference between permanent and transient errors?**

Permanent errors require correction; transient errors may succeed when retried.

**Q9. Why did ORD-9002 fail?**

Its payment token did not satisfy the consumer's validation rule.

**Q10. Why did repeated retries not fix the problem?**

The underlying invalid payload remained unchanged.

**Q11. How can CloudWatch help investigate poison messages?**

Lambda logs record validation errors, message identifiers, and receive counts.

**Q12. Can a Lambda mapping remain Enabled while a message repeatedly fails?**

Yes. Mapping state and application invocation success are separate.

**Q13. Why use BatchSize=1 for troubleshooting?**

It isolates each invocation to one message, simplifying failure investigation.

**Q14. What are partial batch responses?**

A mechanism for reporting failed records within a batch instead of retrying all records.

**Q15. Why should DLQ messages be protected?**

They may contain sensitive or malformed business data.

**Q16. Why shouldn't engineers blindly replay DLQ messages?**

The underlying error may still exist, and replay can duplicate business effects.

**Q17. What is an idempotency key?**

A stable identifier used to prevent repeated business effects for the same logical operation.

**Q18. What is the relationship between visibility timeout and retries?**

An unacknowledged message can become available again when visibility expires.

**Q19. Why might the DLQ visible-message count show zero after a successful receive?**

The DLQ message may temporarily be in-flight.

**Q20. How would you explain this lab in an interview?**

I built a production-style Amazon SQS and AWS Lambda integration with a source queue, dead-letter queue, IAM execution role, and Python Lambda consumer.

I configured the source queue's RedrivePolicy and established a healthy processing baseline.

Next, I intentionally sent a poison message containing invalid application data.

The Lambda function rejected the message and logged INVALID_PAYMENT_TOKEN errors.

I investigated the error logs, message identifiers, receive counts, and event source mapping state.

After repeated failures, I verified that SQS moved the message to the DLQ.

I identified the invalid message payload as the root cause.

I then submitted a corrected test message and confirmed successful Lambda processing.

Finally, I reviewed CloudWatch monitoring, secure DLQ handling, idempotency considerations, and AWS resource cleanup.

This lab demonstrated poison-message investigation, Lambda failure analysis, automatic DLQ redrive, and production-style remediation.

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
│   └── receive-and-delete.sh
│
├── 08-lambda-sqs-event-source-failure/
│   ├── README.md
│   └── lambda_function.py
│
├── 09-poison-message-investigation/
│   ├── README.md
│   ├── lambda_function.py
│   ├── trust-policy.json
│   ├── redrive-policy.json
│   ├── source-attributes.json
│   ├── corrected-order.json
│   ├── investigate-poison.sh
│   ├── .gitignore
│   ├── lambda_function.zip
│   ├── lab09-resources.env
│   │
│   └── evidence/
│       ├── dlq-baseline.json
│       ├── source-baseline.json
│       ├── lambda-baseline.json
│       ├── mapping-created.json
│       ├── mapping-healthy.json
│       ├── healthy-send.json
│       ├── healthy-logs.json
│       ├── poison-send.json
│       ├── poison-logs.json
│       ├── poison-mapping.json
│       ├── dlq-poll-*.json
│       ├── poison-in-dlq.json
│       ├── recovery-send.json
│       ├── recovery-logs.json
│       ├── dlq-final-receive.json
│       ├── source-after-recovery.json
│       ├── dlq-after-recovery.json
│       ├── mapping-after-recovery.json
│       ├── lambda-errors.json
│       ├── lambda-invocations.json
│       └── dlq-metrics.json
│
└── 10-queue-backlog-processing-delay/
```

### Recommended Public GitHub Structure

```text
09-poison-message-investigation/
├── README.md
├── lambda_function.py
├── trust-policy.json
├── redrive-policy.json
├── source-attributes.json
├── corrected-order.json
├── investigate-poison.sh
└── .gitignore
```

### Recommended `.gitignore`

```gitignore
# Evidence
evidence/

# Local configuration
lab09-resources.env

# Lambda deployment package
*.zip

# Environment
.env
.env.*

# Logs and credentials
*.log
*.pem
*.key

# Python
__pycache__/
*.pyc
.venv/
```

Review generated resource configuration files before publication because they may contain account-specific ARNs.

### Lessons Learned

This lab demonstrates how poison messages can repeatedly fail application processing even when AWS infrastructure is configured correctly.

We created an SQS source queue, a DLQ, an IAM execution role, and a Python Lambda consumer.

We established a healthy baseline using a valid order.

Next, we injected a permanently invalid order containing an unsupported payment token.

The consumer rejected the payload, raised an exception, and logged the failure in CloudWatch.

SQS retried the message because it was not successfully acknowledged.

After repeated failures, SQS transferred the message to the DLQ.

We investigated the message contents, receive counts, and Lambda error logs to identify the root cause.

We then submitted a corrected test message and verified successful processing.

Finally, we reviewed production recovery design, security considerations, monitoring, and cleanup.

### Skills Demonstrated

- Amazon SQS.
- AWS Lambda.
- Python 3.12.
- AWS CLI v2.
- WSL2 Ubuntu.
- Linux Bash.
- IAM execution roles.
- Lambda event source mappings.
- SQS visibility timeout.
- Dead-letter queues.
- RedrivePolicy.
- ApproximateReceiveCount.
- Application validation.
- Lambda exception handling.
- CloudWatch Logs.
- CloudWatch metrics.
- Poison-message investigation.
- Transient versus permanent failures.
- Partial batch responses.
- Idempotent processing concepts.
- Root cause analysis.
- Controlled remediation.
- Cloud security considerations.
- AWS resource cleanup.

### Final Outcome

| Item | Expected Result |
|---|---|
| Incident ID | INC-SQS-009 |
| Scenario | Poison Message Investigation |
| Source Queue | sqs-lab09-orders |
| Dead-Letter Queue | sqs-lab09-orders-dlq |
| Lambda Function | sqs-lab09-order-processor |
| Lambda Runtime | Python 3.12 |
| Healthy Message | ORD-9001 processed |
| Poison Message | ORD-9002 rejected |
| Error | INVALID_PAYMENT_TOKEN |
| Root Cause | Invalid payload |
| Repeated Processing Attempts | Observed |
| DLQ Transfer | Verified |
| Corrected Test | ORD-9003 processed |
| Event Source Mapping | Enabled |
| Security Review | Completed as part of procedure |
| CloudWatch Review | Completed as part of procedure |
| Cleanup | All temporary resources deleted |
| Incident Status | Resolved upon successful verification |

**Key Takeaway:** Poison-message incidents require investigation of both the application and the messaging infrastructure. Dead-letter queues safely isolate repeated failures, while correct validation, idempotency, and controlled replay procedures protect production business workflows.

---

## Official AWS Documentation

- [AWS Lambda with Amazon SQS](https://docs.aws.amazon.com/lambda/latest/dg/with-sqs.html)
- [Lambda SQS Error Handling](https://docs.aws.amazon.com/lambda/latest/dg/services-sqs-errorhandling.html)
- [Configuring SQS Event Source Mappings](https://docs.aws.amazon.com/lambda/latest/dg/services-sqs-configure.html)
- [Amazon SQS Dead-Letter Queues](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-dead-letter-queues.html)
- [DynamoDB and Lambda Idempotency Design Considerations](https://docs.aws.amazon.com/lambda/latest/dg/best-practices.html)
- [Lambda Partial Batch Failure Reporting](https://docs.aws.amazon.com/lambda/latest/dg/example_serverless_SQS_Lambda_batch_item_failures_section.html)
- [AWS CLI — ReceiveMessage](https://docs.aws.amazon.com/cli/latest/reference/sqs/receive-message.html)
- [AWS CLI — GetQueueAttributes](https://docs.aws.amazon.com/cli/latest/reference/sqs/get-queue-attributes.html)
- [AWS CLI — CreateEventSourceMapping](https://docs.aws.amazon.com/cli/latest/reference/lambda/create-event-source-mapping.html)
- [AWS CLI — GetEventSourceMapping](https://docs.aws.amazon.com/cli/latest/reference/lambda/get-event-source-mapping.html)
- [SQS CloudWatch Metrics](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-available-cloudwatch-metrics.html)
- [AWS Lambda Pricing](https://aws.amazon.com/lambda/pricing/)
- [Amazon SQS Pricing](https://aws.amazon.com/sqs/pricing/)