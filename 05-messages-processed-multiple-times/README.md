# Lab 05 — Amazon SQS Messages Processed Multiple Times

**Production-Style AWS Cloud Engineering & Cloud Security Engineering Troubleshooting**

## Overview

This lab demonstrates how Amazon SQS messages can be processed multiple times when an application completes a business operation but fails to delete the corresponding SQS message.

Amazon Simple Queue Service (SQS) is a managed messaging service used for asynchronous communication between applications, background workers, microservices, and distributed systems.

Amazon SQS Standard queues provide at-least-once message delivery. Applications must therefore be prepared to receive the same message more than once.

A common production incident occurs when a consumer:

1. Receives an SQS message.
2. Successfully processes the message.
3. Updates a database or performs a business operation.
4. Crashes before calling DeleteMessage.
5. Receives the same message again after its visibility timeout expires.
6. Repeats the business operation.

This can lead to duplicate database operations, repeated inventory updates, duplicate notifications, and potentially duplicate financial transactions.

In this lab, we reproduce this problem using an Amazon SQS Standard queue and a DynamoDB table.

We first build a deliberately non-idempotent Python consumer using Boto3.

The unsafe consumer increments a DynamoDB counter every time it receives a message.

We simulate a worker crash by allowing the business operation to complete without deleting the message.

When the same message is delivered again, the unsafe consumer repeats the operation.

We verify that one logical order results in two database counter increments.

Next, we implement a safer consumer using DynamoDB transactions and conditional writes.

The safe consumer creates a unique completion marker for each business operation and updates the processing counter in the same atomic transaction.

If the message is delivered again, the application detects the existing completion marker and skips the repeated business operation.

Finally, we verify the database state, investigate SQS receive counts, review monitoring and security considerations, and delete all temporary AWS resources.

### Primary Learning Outcome

**SQS message delivery and application-level business processing are different concerns. A message may be delivered multiple times, but an idempotent consumer can prevent those repeated deliveries from producing duplicate business effects.**

---

## 01. Incident Metadata

| Item | Configuration |
|---|---|
| Incident ID | INC-SQS-005 |
| Lab Name | Messages Processed Multiple Times |
| Difficulty | Intermediate–Advanced |
| Primary AWS Service | Amazon SQS |
| Supporting Services | DynamoDB, IAM, STS, CloudWatch |
| AWS Region | `us-east-1` |
| Operating System | WSL2 Ubuntu |
| Tools | AWS CLI v2, Bash, Python 3, Boto3, jq |
| SQS Queue | `sqs-lab05-orders` |
| Queue Type | Standard |
| DynamoDB Table | `sqs-lab05-idempotency` |
| DynamoDB Billing | On-demand |
| Queue Visibility Timeout | 30 seconds |
| Consumer Visibility Override | 3 seconds |
| Fault Message | `ORD-5001` |
| Remediation Message | `ORD-5002` |
| Fault | Message processed but not deleted |
| Main Symptom | Business operation applied twice |
| Root Cause | Missing idempotency and missing acknowledgment |
| Remediation | DynamoDB transactional idempotency |
| Verification | Counter values and completion marker |
| Project Tag | SQS-Troubleshooting-Lab05 |
| Cleanup | Delete SQS queue and DynamoDB table |

---

## 02. Production Incident Scenario

### Business Context

An e-commerce company uses Amazon SQS to process customer orders asynchronously.

The order application publishes messages to an SQS queue.

Background workers receive messages and update business records.

### Expected Workflow

```text
                Customer Application
                         |
                         v
                    Create Order
                         |
                         v
                    SendMessage
                         |
                         v
                    Amazon SQS
                         |
                         v
                    Consumer Worker
                         |
                         v
                  Process Business
                      Operation
                         |
                         v
                    DeleteMessage
                         |
                         v
                   Order Completed
```

### Production Failure

A worker receives an order and successfully updates the database.

Before the worker can delete the SQS message, the worker crashes.

The visibility timeout eventually expires.

SQS makes the message eligible for another receive.

A second worker processes the same order.

Because the consumer does not check whether the order has already been completed, the database is updated again.

### Example Incident

```text
Order ID: ORD-5001

First Processing:
    Business Counter = 1

Worker Crashes:
    DeleteMessage not called

Message Redelivered:
    ORD-5001 received again

Second Processing:
    Business Counter = 2
```

### Production Symptoms

- Same order ID appears multiple times in consumer logs.
- Same SQS MessageId is received more than once.
- ApproximateReceiveCount increases.
- Business operations execute repeatedly.
- Duplicate database updates occur.
- Message processing may succeed despite repeated delivery.
- Users may observe duplicate business effects.

### Potential Business Impact

- Duplicate inventory deductions.
- Repeated account updates.
- Duplicate email notifications.
- Repeated external API requests.
- Duplicate financial operations if downstream controls are missing.
- Increased database write costs.
- Inconsistent business records.
- Reduced customer trust.

### Incident Objective

Identify the cause of duplicate processing and implement durable idempotency so that repeated SQS deliveries cannot repeat the simulated business operation.

---

## 03. AWS Architecture

### Faulty Architecture

```text
                   Order Producer
                         |
                         v
                    SendMessage
                         |
                         v
                    Amazon SQS
                         |
                         v
                    ORD-5001
                         |
                         v
                      Worker A
                         |
                         v
                 DynamoDB Update
                         |
                         v
                    Counter = 1
                         |
                         v
               Crash Before Delete
                         |
                         v
              Visibility Timeout Ends
                         |
                         v
                      Worker B
                         |
                         v
                 DynamoDB Update
                         |
                         v
                    Counter = 2
                         |
                         v
                 Duplicate Processing
```

### Remediated Architecture

```text
                   Order Producer
                         |
                         v
                    SendMessage
                         |
                         v
                    Amazon SQS
                         |
                         v
                    ORD-5002
                         |
                         v
                  Python Consumer
                         |
                         v
                DynamoDB Transaction
                         |
                +--------+--------+
                |                 |
                v                 v
          Marker Absent      Marker Exists
                |                 |
                v                 v
           Create Marker    Skip Business
           + Increment       Operation
             Counter              |
                |                 |
                +--------+--------+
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
| Amazon SQS | Stores messages |
| SQS Standard Queue | Provides at-least-once message delivery |
| DynamoDB | Stores business state and idempotency markers |
| DynamoDB Transaction | Atomically creates marker and updates counter |
| Boto3 | Python SDK for AWS |
| AWS CLI | Creates resources and investigates incidents |
| AWS STS | Verifies caller identity |
| IAM | Controls resource access |
| CloudWatch | Monitors messaging activity |
| Bash | Runs the lab |
| jq | Validates JSON evidence |

---

## 04. Understanding At-Least-Once Delivery

Amazon SQS Standard queues provide at-least-once message delivery.

A consumer should not assume that receiving and processing a message once prevents a future delivery of that same message.

### Example

```text
SendMessage
     |
     v
Message Stored
     |
     v
ReceiveMessage
     |
     v
Processing Completed
     |
     v
DeleteMessage Not Called
     |
     v
Visibility Timeout Expires
     |
     v
ReceiveMessage Again
```

### Causes of Repeated Delivery

- Consumer crashes before deletion.
- DeleteMessage fails.
- Visibility timeout expires during processing.
- Consumer loses network connectivity.
- Worker terminates unexpectedly.
- Standard queue at-least-once delivery behavior.

### Important Distinction

**Duplicate delivery:** The same message is received more than once.

**Duplicate processing:** The same logical business operation is performed more than once.

This lab demonstrates both behaviors.

---

## 05. Understanding Idempotency

Idempotency means that applying the same logical operation multiple times does not create additional business effects after the first successful application.

### Without Idempotency

```text
Process ORD-5001
      |
      v
Counter = 1
      |
      v
Process ORD-5001 Again
      |
      v
Counter = 2
```

### With Idempotency

```text
Process ORD-5002
      |
      v
Create Completion Marker
      |
      v
Counter = 1
      |
      v
Process ORD-5002 Again
      |
      v
Completion Marker Found
      |
      v
Skip Business Operation
      |
      v
Counter = 1
```

### Benefits

- Prevents duplicate business effects.
- Improves fault tolerance.
- Supports safe retries.
- Protects data integrity.
- Improves consumer reliability.
- Reduces repeated database changes.

---

## 06. Understanding Idempotency Keys

An idempotency key uniquely identifies a logical business operation.

For order processing, a suitable key is often the order ID.

### Example

```text
ORDER#ORD-5002
```

The application uses this identifier to determine whether the order has already been completed.

### SQS MessageId vs. Business Order ID

| Identifier | Purpose |
|---|---|
| SQS MessageId | Identifies an SQS message |
| Receipt Handle | Identifies a particular receive operation |
| Order ID | Identifies the logical business order |
| Idempotency Key | Prevents repeated processing of a logical operation |

### Important Production Lesson

Two separate SQS messages may represent the same business operation.

Therefore, SQS MessageId alone may not be a sufficient idempotency key.

Use a stable business-operation identifier when appropriate.

---

## 07. Understanding DynamoDB Conditional Writes

DynamoDB supports condition expressions that determine whether a write is allowed.

An important condition is:

```text
attribute_not_exists(pk)
```

This condition prevents creating an item when the partition key already exists.

### First Processing

```text
ORDER#ORD-5002 does not exist
              |
              v
         Condition True
              |
              v
        Create Marker
```

### Duplicate Processing

```text
ORDER#ORD-5002 already exists
              |
              v
         Condition False
              |
              v
       Reject Repeated Creation
```

### Why a Separate Read Is Not Enough

A consumer should not rely only on:

```text
Check whether marker exists
             |
             v
If missing, update counter
```

Two concurrent consumers might both read the marker as missing.

A conditional write enforces the uniqueness requirement during the database operation itself.

---

## 08. Understanding DynamoDB Transactions

DynamoDB transactions allow multiple supported database operations to succeed or fail atomically.

For this lab, the safe consumer performs:

```text
Transaction
     |
     +---- Put ORDER#ORD-5002
     |     Condition:
     |     attribute_not_exists(pk)
     |
     +---- Update COUNTER#SAFE
           ADD processed_count 1
```

### First Processing

Both operations succeed.

### Duplicate Processing

The marker already exists.

The conditional Put fails, so the transaction does not increment the counter.

### Why This Matters

Without a transaction, this sequence could be unsafe:

```text
Create Marker
      |
      v
Application Crashes
      |
      v
Counter Not Updated
```

A transaction keeps the marker and simulated business counter consistent.

### Limitation

This transaction protects the two DynamoDB writes in this lab.

It does not automatically make external services, payment APIs, emails, or third-party operations transactional.

Those workflows need additional idempotency and recovery controls.

---

## 09. Prerequisites and Safety

### Required Tools

- WSL2 Ubuntu.
- AWS CLI v2.
- Python 3.
- Boto3.
- jq.
- Bash.
- AWS credentials.

### Relevant IAM Permissions

```text
sts:GetCallerIdentity

sqs:CreateQueue
sqs:GetQueueUrl
sqs:GetQueueAttributes
sqs:ListQueueTags
sqs:SendMessage
sqs:ReceiveMessage
sqs:DeleteMessage
sqs:DeleteQueue

dynamodb:CreateTable
dynamodb:DescribeTable
dynamodb:UpdateItem
dynamodb:GetItem
dynamodb:TransactWriteItems
dynamodb:ListTagsOfResource
dynamodb:DeleteTable

cloudwatch:GetMetricStatistics
```

These are relevant actions, not a complete IAM policy.

### Safety Requirements

- Use dedicated temporary resources.
- Verify AWS account and Region.
- Use fabricated order messages.
- Do not process real financial transactions.
- Do not modify production DynamoDB tables.
- Do not create uncontrolled consumer loops.
- Avoid storing credentials in source code.
- Verify resource tags before cleanup.
- Keep operational evidence private unless reviewed.

### Lab Resource Tag

```text
Project = SQS-Troubleshooting-Lab05
```

---

## 10. Prepare WSL2 Ubuntu

### Step 1 — Create Lab Directory

```bash
cd ~/aws-sqs-troubleshooting-labs

mkdir -p 05-messages-processed-multiple-times

cd 05-messages-processed-multiple-times

mkdir -p evidence
```

### Step 2 — Verify Tools

```bash
aws --version
python3 --version
jq --version
```

### Step 3 — Verify AWS Authentication

```bash
aws sts get-caller-identity
```

### Step 4 — Install Python Environment Support

```bash
sudo apt update
sudo apt install -y jq python3-venv
```

### Step 5 — Create Python Environment

```bash
python3 -m venv .venv

source .venv/bin/activate

python -m pip install boto3
```

### Step 6 — Configure Environment Variables

```bash
export AWS_REGION="us-east-1"
export AWS_DEFAULT_REGION="$AWS_REGION"
export AWS_PAGER=""

export ACCOUNT_ID=$(aws sts get-caller-identity \
  --query Account \
  --output text)

export QUEUE_NAME="sqs-lab05-orders"

export TABLE_NAME="sqs-lab05-idempotency"

export PROJECT_TAG="SQS-Troubleshooting-Lab05"

export QUEUE_ARN="arn:aws:sqs:${AWS_REGION}:${ACCOUNT_ID}:${QUEUE_NAME}"

export TABLE_ARN="arn:aws:dynamodb:${AWS_REGION}:${ACCOUNT_ID}:table/${TABLE_NAME}"
```

### Step 7 — Verify Variables

```bash
echo "$AWS_REGION"
echo "$ACCOUNT_ID"
echo "$QUEUE_NAME"
echo "$TABLE_NAME"
```

### Step 8 — Create `.gitignore`

```bash
cat > .gitignore <<'EOF'
.venv/
evidence/
lab05-resources.env

__pycache__/
*.pyc
*.log

.env
.env.*
*.pem
*.key
EOF
```

---

## 11. Create Amazon SQS Standard Queue

### Step 1 — Check for Existing Queue

```bash
aws sqs get-queue-url \
  --queue-name "$QUEUE_NAME" \
  --region "$AWS_REGION"
```

Expected for a new lab:

```text
QueueDoesNotExist
```

If the queue exists, verify ownership before proceeding.

### Step 2 — Create Queue

```bash
aws sqs create-queue \
  --queue-name "$QUEUE_NAME" \
  --attributes \
    VisibilityTimeout=30,ReceiveMessageWaitTimeSeconds=10 \
  --tags "Project=$PROJECT_TAG" \
  --region "$AWS_REGION"
```

### Step 3 — Retrieve Queue URL

```bash
export QUEUE_URL=$(aws sqs get-queue-url \
  --queue-name "$QUEUE_NAME" \
  --query QueueUrl \
  --output text \
  --region "$AWS_REGION")
```

### Step 4 — Verify Queue URL

```bash
echo "$QUEUE_URL"
```

Expected format:

```text
https://sqs.us-east-1.amazonaws.com/ACCOUNT_ID/sqs-lab05-orders
```

### Step 5 — Inspect Queue Attributes

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names All \
  --region "$AWS_REGION"
```

### Step 6 — Save Evidence

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names All \
  --region "$AWS_REGION" \
  > evidence/queue-baseline.json
```

### Step 7 — Verify Project Tag

```bash
aws sqs list-queue-tags \
  --queue-url "$QUEUE_URL" \
  --region "$AWS_REGION"
```

Expected:

```text
Project = SQS-Troubleshooting-Lab05
```

---

## 12. Create DynamoDB Idempotency Table

### Table Design

| Attribute | Type | Purpose |
|---|---|---|
| pk | String | Partition key |
| processed_count | Number | Business operation counter |
| order_id | String | Logical order identifier |
| status | String | Completion status |

### Item Examples

```text
pk = COUNTER#UNSAFE
processed_count = 2

pk = COUNTER#SAFE
processed_count = 1

pk = ORDER#ORD-5002
status = COMPLETED
```

### Step 1 — Check Existing Table

```bash
aws dynamodb describe-table \
  --table-name "$TABLE_NAME" \
  --region "$AWS_REGION"
```

Expected for a new lab:

```text
ResourceNotFoundException
```

### Step 2 — Create Table

```bash
aws dynamodb create-table \
  --table-name "$TABLE_NAME" \
  --attribute-definitions \
    AttributeName=pk,AttributeType=S \
  --key-schema \
    AttributeName=pk,KeyType=HASH \
  --billing-mode PAY_PER_REQUEST \
  --tags "Key=Project,Value=$PROJECT_TAG" \
  --region "$AWS_REGION"
```

### Step 3 — Wait for Table

```bash
aws dynamodb wait table-exists \
  --table-name "$TABLE_NAME" \
  --region "$AWS_REGION"
```

### Step 4 — Verify Table

```bash
aws dynamodb describe-table \
  --table-name "$TABLE_NAME" \
  --query 'Table.{
    Name:TableName,
    Status:TableStatus,
    BillingMode:BillingModeSummary.BillingMode
  }' \
  --region "$AWS_REGION"
```

### Step 5 — Save Evidence

```bash
aws dynamodb describe-table \
  --table-name "$TABLE_NAME" \
  --region "$AWS_REGION" \
  > evidence/table-baseline.json
```

---

## 13. Python Consumer — Unsafe and Safe Processing

Create the following Python source file:

```text
consumer.py
```

The consumer has two modes:

- `unsafe`: increments the business-operation counter every time a message is received.
- `safe`: atomically creates a completion marker and increments the counter only if the order has not already been completed.

The `--delete` option controls whether the consumer acknowledges the SQS message after processing.

Omitting `--delete` simulates a crash after processing but before acknowledgment.

### Complete `consumer.py`

```python
import argparse
import json
from datetime import datetime, timezone

import boto3
from botocore.exceptions import ClientError


def main():
    parser = argparse.ArgumentParser()

    parser.add_argument("--queue-url", required=True)
    parser.add_argument("--table", required=True)
    parser.add_argument("--region", default="us-east-1")
    parser.add_argument(
        "--mode",
        choices=["unsafe", "safe"],
        required=True
    )
    parser.add_argument("--delete", action="store_true")
    parser.add_argument("--output", required=True)

    args = parser.parse_args()

    sqs = boto3.client("sqs", region_name=args.region)
    dynamodb = boto3.client("dynamodb", region_name=args.region)

    result = sqs.receive_message(
        QueueUrl=args.queue_url,
        MaxNumberOfMessages=1,
        WaitTimeSeconds=10,
        VisibilityTimeout=3,
        MessageSystemAttributeNames=["ApproximateReceiveCount"],
    )

    messages = result.get("Messages", [])

    if not messages:
        raise RuntimeError(
            "No message received. Retry after checking visibility."
        )

    message = messages[0]
    body = json.loads(message["Body"])

    order_id = body["order_id"]

    if not isinstance(order_id, str) or not order_id:
        raise ValueError("Invalid order_id")

    receive_count = message.get(
        "Attributes", {}
    ).get("ApproximateReceiveCount", "unknown")

    applied = False
    duplicate = False

    if args.mode == "unsafe":

        response = dynamodb.update_item(
            TableName=args.table,
            Key={
                "pk": {"S": "COUNTER#UNSAFE"}
            },
            UpdateExpression="ADD processed_count :one",
            ExpressionAttributeValues={
                ":one": {"N": "1"}
            },
            ReturnValues="UPDATED_NEW",
        )

        processed_count = int(
            response["Attributes"]["processed_count"]["N"]
        )

        applied = True

    else:

        try:
            dynamodb.transact_write_items(
                TransactItems=[
                    {
                        "Put": {
                            "TableName": args.table,
                            "Item": {
                                "pk": {
                                    "S": f"ORDER#{order_id}"
                                },
                                "order_id": {
                                    "S": order_id
                                },
                                "status": {
                                    "S": "COMPLETED"
                                },
                            },
                            "ConditionExpression":
                                "attribute_not_exists(pk)",
                        }
                    },
                    {
                        "Update": {
                            "TableName": args.table,
                            "Key": {
                                "pk": {
                                    "S": "COUNTER#SAFE"
                                }
                            },
                            "UpdateExpression":
                                "ADD processed_count :one",
                            "ExpressionAttributeValues": {
                                ":one": {"N": "1"}
                            },
                        }
                    },
                ]
            )

            applied = True

        except ClientError as error:
            if error.response["Error"]["Code"] != "TransactionCanceledException":
                raise

            existing = dynamodb.get_item(
                TableName=args.table,
                Key={
                    "pk": {
                        "S": f"ORDER#{order_id}"
                    }
                },
                ConsistentRead=True,
            ).get("Item")

            if (
                not existing
                or existing.get("status", {}).get("S")
                != "COMPLETED"
            ):
                raise

            duplicate = True

        counter = dynamodb.get_item(
            TableName=args.table,
            Key={
                "pk": {"S": "COUNTER#SAFE"}
            },
            ConsistentRead=True,
        ).get("Item", {})

        processed_count = int(
            counter.get(
                "processed_count", {"N": "0"}
            )["N"]
        )

    if args.delete:
        sqs.delete_message(
            QueueUrl=args.queue_url,
            ReceiptHandle=message["ReceiptHandle"],
        )

    output = {
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "mode": args.mode,
        "order_id": order_id,
        "message_id": message["MessageId"],
        "receive_count": receive_count,
        "business_operation_applied": applied,
        "duplicate_skipped": duplicate,
        "processed_count": processed_count,
        "message_deleted": args.delete,
    }

    with open(args.output, "w") as file:
        json.dump(output, file, indent=2)

    print(json.dumps(output, indent=2))


if __name__ == "__main__":
    main()
```

### Verify Syntax

```bash
python -m py_compile consumer.py
```

### Script Responsibilities

| Component | Purpose |
|---|---|
| receive_message | Receives one SQS message |
| VisibilityTimeout=3 | Allows quick redelivery after simulated crash |
| unsafe mode | Applies every receipt as a new operation |
| safe mode | Uses DynamoDB transactional idempotency |
| attribute_not_exists | Prevents duplicate marker creation |
| TransactWriteItems | Atomically updates marker and counter |
| GetItem | Checks completion marker after transaction cancellation |
| --delete | Deletes the received message after processing |
| JSON output | Records evidence |

### Production Implementation Notes

This is an educational consumer rather than a complete production worker.

The short visibility timeout is intentional for the lab.

In production, visibility should accommodate processing duration, and longer jobs may require visibility extensions.

The transaction-cancellation handler demonstrates duplicate detection, but a production implementation should also inspect transaction cancellation reasons and handle database errors, contention, retries, and application-level idempotency-key conflicts carefully.

A completed marker alone should not be treated as sufficient proof of duplicate success if unrelated transaction errors or conflicting payloads are possible.

For financial or otherwise critical operations, validate that the stored completion record corresponds to the same business request before acknowledging a repeated message.

---

## 14. Fault Injection — Unsafe Consumer

### Production Fault

The consumer completes the business operation but does not delete the SQS message.

The message later becomes visible and is processed again.

### Step 1 — Send ORD-5001

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-5001","amount":150,"status":"PENDING"}' \
  --region "$AWS_REGION" \
  > evidence/unsafe-send.json
```

### Step 2 — Verify Message Sent

```bash
jq -e '.MessageId != null' \
  evidence/unsafe-send.json
```

Expected:

```text
true
```

### Step 3 — Worker A Processes Without Deleting

```bash
python consumer.py \
  --queue-url "$QUEUE_URL" \
  --table "$TABLE_NAME" \
  --region "$AWS_REGION" \
  --mode unsafe \
  --output evidence/unsafe-first.json
```

No `--delete` argument is provided.

### Expected Output

```json
{
  "mode": "unsafe",
  "order_id": "ORD-5001",
  "business_operation_applied": true,
  "duplicate_skipped": false,
  "processed_count": 1,
  "message_deleted": false
}
```

Additional metadata fields are included in the actual output.

### Step 4 — Simulate Worker Crash

```bash
echo "Worker A completed the business operation."

echo "Simulating crash before DeleteMessage."
```

The script exits without deleting the message.

### Step 5 — Wait for Visibility Timeout

```bash
sleep 4
```

The consumer specified a three-second visibility timeout.

### Step 6 — Worker B Processes Same Message

```bash
python consumer.py \
  --queue-url "$QUEUE_URL" \
  --table "$TABLE_NAME" \
  --region "$AWS_REGION" \
  --mode unsafe \
  --delete \
  --output evidence/unsafe-second.json
```

### Expected Output

```json
{
  "mode": "unsafe",
  "order_id": "ORD-5001",
  "business_operation_applied": true,
  "duplicate_skipped": false,
  "processed_count": 2,
  "message_deleted": true
}
```

### Fault Finding

The same logical order was applied twice.

No idempotency validation prevented the repeated database operation.

---

## 15. Investigate Duplicate Delivery

### Step 1 — Compare Message IDs

```bash
jq -r '.message_id' \
  evidence/unsafe-first.json

jq -r '.message_id' \
  evidence/unsafe-second.json
```

Expected: matching MessageIds.

### Step 2 — Compare Receive Counts

```bash
jq -r '.receive_count' \
  evidence/unsafe-first.json

jq -r '.receive_count' \
  evidence/unsafe-second.json
```

Expected in this controlled scenario:

```text
1
2
```

### Step 3 — Compare Processing Results

```bash
jq -s '
  [
    .[] |
    {
      order_id,
      receive_count,
      processed_count,
      business_operation_applied
    }
  ]
' evidence/unsafe-first.json evidence/unsafe-second.json
```

### Expected Findings

| Measurement | First Receive | Second Receive |
|---|---:|---:|
| Order ID | ORD-5001 | ORD-5001 |
| MessageId | Same | Same |
| Receive Count | 1 | 2 |
| Business Operation Applied | Yes | Yes |
| Counter | 1 | 2 |
| Message Deleted | No | Yes |

### Investigation Conclusion

A repeated SQS delivery caused a repeated business effect because the consumer was not idempotent.

---

## 16. Verify Unsafe DynamoDB Counter

### Step 1 — Retrieve Counter

```bash
aws dynamodb get-item \
  --table-name "$TABLE_NAME" \
  --key '{"pk":{"S":"COUNTER#UNSAFE"}}' \
  --consistent-read \
  --region "$AWS_REGION" \
  > evidence/unsafe-counter.json
```

### Step 2 — Inspect Counter

```bash
jq . evidence/unsafe-counter.json
```

Expected:

```json
{
  "Item": {
    "pk": {
      "S": "COUNTER#UNSAFE"
    },
    "processed_count": {
      "N": "2"
    }
  }
}
```

### Step 3 — Validate

```bash
jq -e '
  .Item.processed_count.N == "2"
' evidence/unsafe-counter.json
```

Expected:

```text
true
```

### Evidence Summary

```text
Logical Orders = 1

Message Receives = 2

Business Operations = 2
```

**The unsafe application performed one extra business operation.**

---

## 17. Root Cause Analysis

### Primary Root Cause

The consumer performed the business operation without checking whether the logical order had already been completed.

The consumer also failed to delete the message after the first successful operation.

### Five Whys

**Why 1 — Why was ORD-5001 processed twice?**

The same SQS message was received twice.

**Why 2 — Why was it received again?**

Worker A did not delete the message.

**Why 3 — Why wasn't the message deleted?**

The simulated worker crashed after completing the database update.

**Why 4 — Why did Worker B repeat the business operation?**

The consumer lacked durable idempotency protection.

**Why 5 — How can this be prevented?**

Use a stable business-operation identifier, enforce conditional processing, commit related database updates atomically, and delete messages after successful processing.

### Root Cause Diagram

```text
Worker A Receives ORD-5001
            |
            v
Business Operation Applied
            |
            v
Counter = 1
            |
            v
Crash Before DeleteMessage
            |
            v
Visibility Timeout Expires
            |
            v
Worker B Receives ORD-5001
            |
            v
No Idempotency Protection
            |
            v
Business Operation Applied Again
            |
            v
Counter = 2
```

### Root Cause Classification

| Category | Finding |
|---|---|
| SQS Availability | Healthy |
| Queue Configuration | Working |
| Initial SendMessage | Successful |
| Message Delivery | At least once |
| Consumer A Processing | Successful |
| Consumer A Deletion | Missing |
| Consumer B Processing | Repeated |
| Application Design | Non-idempotent |
| Root Cause | Missing durable duplicate protection |

---

## 18. Remediation — DynamoDB Transactional Idempotency

### Remediation Objective

Prevent repeated SQS deliveries from applying the same business operation more than once.

### Idempotency Strategy

The safe consumer uses the order ID to create a unique completion marker.

Example:

```text
ORDER#ORD-5002
```

The transaction contains two operations:

1. Conditionally create the completed-order marker.
2. Increment the safe business-operation counter.

If the marker already exists, the transaction cannot increment the counter again.

### Transaction Architecture

```text
Receive ORD-5002
        |
        v
DynamoDB Transaction
        |
        v
Conditional Put
ORDER#ORD-5002
        |
        +------------------+
        |                  |
        v                  v
Marker Missing        Marker Exists
        |                  |
        v                  v
Create Marker         Transaction Rejected
        |                  |
        v                  v
Increment Counter     Verify Completion
        |                  |
        v                  v
Transaction Success   Skip Repeated Operation
        |                  |
        +--------+---------+
                 |
                 v
            DeleteMessage
```

### Security and Reliability Benefit

The application can safely receive the same order multiple times without incrementing its completed-operation counter more than once.

---

## 19. Verify Safe Processing — First Receive

### Step 1 — Send ORD-5002

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-5002","amount":200,"status":"PENDING"}' \
  --region "$AWS_REGION" \
  > evidence/safe-send.json
```

### Step 2 — Worker A Processes Without Deleting

```bash
python consumer.py \
  --queue-url "$QUEUE_URL" \
  --table "$TABLE_NAME" \
  --region "$AWS_REGION" \
  --mode safe \
  --output evidence/safe-first.json
```

### Expected Output

```json
{
  "mode": "safe",
  "order_id": "ORD-5002",
  "business_operation_applied": true,
  "duplicate_skipped": false,
  "processed_count": 1,
  "message_deleted": false
}
```

### Processing Result

The transaction commits:

```text
ORDER#ORD-5002 → COMPLETED

COUNTER#SAFE → 1
```

The message remains unacknowledged because the `--delete` flag was omitted.

---

## 20. Verify Safe Processing — Duplicate Receive

### Step 1 — Simulate Worker Crash

```bash
echo "Business operation committed."

echo "Worker A crashed before DeleteMessage."
```

### Step 2 — Wait for Visibility Expiration

```bash
sleep 4
```

### Step 3 — Worker B Processes the Message

```bash
python consumer.py \
  --queue-url "$QUEUE_URL" \
  --table "$TABLE_NAME" \
  --region "$AWS_REGION" \
  --mode safe \
  --delete \
  --output evidence/safe-second.json
```

### Expected Output

```json
{
  "mode": "safe",
  "order_id": "ORD-5002",
  "business_operation_applied": false,
  "duplicate_skipped": true,
  "processed_count": 1,
  "message_deleted": true
}
```

### Explanation

The duplicate message is received.

The transaction attempts to create the same completed-order marker.

The condition prevents a second transaction from applying the business operation.

The consumer confirms the marker represents completed work and skips the repeated operation.

The message is then deleted.

### Remediation Finding

The same logical order was delivered twice, but its business-operation counter remained equal to one.

---

## 21. Verify DynamoDB Idempotency Marker

### Step 1 — Retrieve Marker

```bash
aws dynamodb get-item \
  --table-name "$TABLE_NAME" \
  --key '{"pk":{"S":"ORDER#ORD-5002"}}' \
  --consistent-read \
  --region "$AWS_REGION" \
  > evidence/idempotency-marker.json
```

### Step 2 — Inspect Marker

```bash
jq . evidence/idempotency-marker.json
```

### Expected Item

```json
{
  "Item": {
    "pk": {
      "S": "ORDER#ORD-5002"
    },
    "order_id": {
      "S": "ORD-5002"
    },
    "status": {
      "S": "COMPLETED"
    }
  }
}
```

### Step 3 — Validate

```bash
jq -e '
  .Item.pk.S == "ORDER#ORD-5002"
  and .Item.status.S == "COMPLETED"
' evidence/idempotency-marker.json
```

Expected:

```text
true
```

### Finding

The completed-order marker provides durable evidence that the logical business operation has already been applied within the lab's transactional model.

---

## 22. Verify Safe Business Counter

### Step 1 — Retrieve Safe Counter

```bash
aws dynamodb get-item \
  --table-name "$TABLE_NAME" \
  --key '{"pk":{"S":"COUNTER#SAFE"}}' \
  --consistent-read \
  --region "$AWS_REGION" \
  > evidence/safe-counter.json
```

### Step 2 — Inspect Counter

```bash
jq . evidence/safe-counter.json
```

### Expected Result

```json
{
  "Item": {
    "pk": {
      "S": "COUNTER#SAFE"
    },
    "processed_count": {
      "N": "1"
    }
  }
}
```

### Step 3 — Validate

```bash
jq -e '
  .Item.processed_count.N == "1"
' evidence/safe-counter.json
```

Expected:

```text
true
```

### Recovery Finding

The counter remains at one after two receives.

---

## 23. Final Idempotency Verification

### Step 1 — Combine Consumer Evidence

```bash
jq -s '
  {
    attempts: length,
    business_operations_applied:
      ([.[] | select(.business_operation_applied == true)] | length),
    duplicate_attempts_skipped:
      ([.[] | select(.duplicate_skipped == true)] | length),
    final_count: .[-1].processed_count
  }
' evidence/safe-first.json evidence/safe-second.json \
  > evidence/idempotency-verification.json
```

### Step 2 — Inspect Summary

```bash
jq . evidence/idempotency-verification.json
```

Expected:

```json
{
  "attempts": 2,
  "business_operations_applied": 1,
  "duplicate_attempts_skipped": 1,
  "final_count": 1
}
```

### Step 3 — Validate

```bash
jq -e '
  .attempts == 2
  and .business_operations_applied == 1
  and .duplicate_attempts_skipped == 1
  and .final_count == 1
' evidence/idempotency-verification.json
```

Expected:

```text
true
```

### Before and After Comparison

| Measurement | Unsafe Consumer | Safe Consumer |
|---|---:|---:|
| Logical Orders | 1 | 1 |
| Message Receives | 2 | 2 |
| Business Operations | 2 | 1 |
| Duplicate Detected | No | Yes |
| Duplicate Skipped | No | Yes |
| Idempotency Marker | No | Yes |
| Final Message Deleted | Yes | Yes |

### Final Remediation Result

**Duplicate delivery still occurred, but duplicate business processing was prevented.**

---

## 24. CloudWatch Monitoring

Amazon SQS publishes operational metrics to CloudWatch.

### Relevant Metrics

| Metric | Purpose |
|---|---|
| NumberOfMessagesSent | Producer activity |
| NumberOfMessagesReceived | Message receive activity |
| NumberOfMessagesDeleted | Message deletion activity |
| ApproximateNumberOfMessagesVisible | Queue backlog |
| ApproximateNumberOfMessagesNotVisible | In-flight messages |
| ApproximateAgeOfOldestMessage | Aging messages |

### Step 1 — Configure Time Range

```bash
export START_TIME=$(date -u -d '30 minutes ago' \
  '+%Y-%m-%dT%H:%M:%SZ')

export END_TIME=$(date -u \
  '+%Y-%m-%dT%H:%M:%SZ')
```

### Step 2 — Inspect Message Receives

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
  > evidence/messages-received-metrics.json
```

### Step 3 — Inspect Message Deletions

```bash
aws cloudwatch get-metric-statistics \
  --namespace AWS/SQS \
  --metric-name NumberOfMessagesDeleted \
  --dimensions Name=QueueName,Value="$QUEUE_NAME" \
  --start-time "$START_TIME" \
  --end-time "$END_TIME" \
  --period 60 \
  --statistics Sum \
  --region "$AWS_REGION" \
  > evidence/messages-deleted-metrics.json
```

### Step 4 — Review Evidence

```bash
jq . evidence/messages-received-metrics.json

jq . evidence/messages-deleted-metrics.json
```

### Monitoring Interpretation

SQS message receive metrics do not directly measure unique business operations.

A message received more than once can contribute multiple receive events.

CloudWatch metrics may also appear with a delay.

The DynamoDB counters and stored idempotency marker provide direct evidence of the simulated business-operation outcome.

---

## 25. Cloud Security Engineering Considerations

### Data Integrity

Duplicate processing can damage business data when operations are not idempotent.

### Least-Privilege IAM

Consumers should receive only the SQS and DynamoDB permissions required for their workload.

Avoid using broad permissions such as unrestricted access to all queues and tables.

### Transactional Protection

DynamoDB conditional writes and transactions can enforce business constraints across concurrent consumer attempts.

### Authorization

Validate whether the caller is authorized to perform the requested business operation.

Idempotency prevents duplicates but does not replace authorization.

### Input Validation

Validate order IDs and message payloads before using them in business operations.

### Sensitive Data

Avoid storing credentials or unnecessary personal information in SQS messages.

### Retry Safety

Expect messages to be retried following consumer failures, visibility expiration, or acknowledgment failures.

### Monitoring

Investigate unexpected increases in receive attempts, processing failures, and duplicate-detection events.

### Security Principle

**Reliable message-processing systems must treat repeated delivery as an expected possibility and protect important business operations with durable idempotency.**

---

## 26. Production Prevention and Best Practices

### Idempotency Keys

Use a stable identifier for each logical business operation.

### Conditional Writes

Enforce uniqueness during database writes rather than relying only on an initial read.

### Atomic Transactions

Commit related database operations together whenever the business workflow requires consistency.

### Message Acknowledgment

Delete SQS messages only after confirming that processing has completed successfully or was previously completed.

### Visibility Timeout

Configure visibility timeouts based on expected processing duration.

### Error Handling

Differentiate duplicate attempts from database errors and application failures.

### Dead-Letter Queues

Use dead-letter queues to isolate repeatedly failing messages.

### Monitoring

Track message receives, deletions, retry activity, and application-level duplicate detection.

### External Side Effects

Use external service idempotency mechanisms, transactional outbox patterns, or reconciliation where appropriate.

### Retention Policy

Maintain idempotency records for a period consistent with the business's retry and duplicate-request window.

Do not expire them before relevant repeated requests can no longer cause harmful effects.

---

## 27. Cost Management

### AWS Resources

| Resource | Billing Consideration |
|---|---|
| SQS Standard Queue | API request usage |
| DynamoDB On-Demand Table | Read/write and storage usage |
| DynamoDB Transactions | Transactional write capacity usage |
| CloudWatch | Applicable monitoring charges |
| AWS CLI | No separate CLI charge |
| IAM | No separate standard IAM charge |

### Cost Risks

Non-idempotent consumers may repeat expensive operations.

Repeated message deliveries can increase:

- SQS request volume.
- Database writes.
- Compute usage.
- External API requests.
- Retry processing.
- Operational investigation costs.

### Lab Cost Controls

- Use one SQS queue.
- Use one small DynamoDB table.
- Send two logical order messages.
- Keep consumer attempts bounded.
- Avoid high-volume simulations.
- Delete temporary resources after verification.

Actual charges depend on AWS account usage and current pricing.

---

## 28. Save Environment and Cleanup

### Step 1 — Save Resource Variables

```bash
cat > lab05-resources.env <<EOF
export AWS_REGION="$AWS_REGION"
export AWS_DEFAULT_REGION="$AWS_REGION"
export ACCOUNT_ID="$ACCOUNT_ID"
export QUEUE_NAME="$QUEUE_NAME"
export QUEUE_URL="$QUEUE_URL"
export QUEUE_ARN="$QUEUE_ARN"
export TABLE_NAME="$TABLE_NAME"
export TABLE_ARN="$TABLE_ARN"
export PROJECT_TAG="$PROJECT_TAG"
EOF

chmod 600 lab05-resources.env
```

### Step 2 — Restore Variables Later

```bash
source lab05-resources.env

source .venv/bin/activate
```

### Step 3 — Verify SQS Queue Identity

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names QueueArn \
  --region "$AWS_REGION"
```

### Step 4 — Verify SQS Project Tag

```bash
aws sqs list-queue-tags \
  --queue-url "$QUEUE_URL" \
  --region "$AWS_REGION"
```

Confirm:

```text
Project = SQS-Troubleshooting-Lab05
```

### Step 5 — Verify DynamoDB Table

```bash
aws dynamodb describe-table \
  --table-name "$TABLE_NAME" \
  --query 'Table.{
    Name:TableName,
    ARN:TableArn,
    Status:TableStatus
  }' \
  --region "$AWS_REGION"
```

### Step 6 — Verify DynamoDB Tag

```bash
aws dynamodb list-tags-of-resource \
  --resource-arn "$TABLE_ARN" \
  --region "$AWS_REGION"
```

Confirm the matching project tag.

### Step 7 — Delete SQS Queue

After confirming ownership:

```bash
aws sqs delete-queue \
  --queue-url "$QUEUE_URL" \
  --region "$AWS_REGION"
```

### Step 8 — Delete DynamoDB Table

After confirming ownership:

```bash
aws dynamodb delete-table \
  --table-name "$TABLE_NAME" \
  --region "$AWS_REGION"
```

### Step 9 — Wait for DynamoDB Deletion

```bash
aws dynamodb wait table-not-exists \
  --table-name "$TABLE_NAME" \
  --region "$AWS_REGION"
```

### Step 10 — Verify SQS Deletion

```bash
aws sqs get-queue-url \
  --queue-name "$QUEUE_NAME" \
  --region "$AWS_REGION"
```

Expected after deletion propagates:

```text
QueueDoesNotExist
```

### Step 11 — Deactivate Python Environment

```bash
deactivate
```

### Cleanup Summary

| Resource | Expected Final State |
|---|---|
| SQS Queue | Deleted |
| SQS Messages | Deleted with queue |
| DynamoDB Table | Deleted |
| DynamoDB Counters | Deleted with table |
| Idempotency Marker | Deleted with table |
| IAM Policies | Unchanged |
| Lambda Functions | None created |
| EC2 Instances | None created |
| Python Source Code | Retained |
| Local Evidence | Retained |

---

## 29. Incident Report and Interview Preparation

### Incident Report

| Field | Value |
|---|---|
| Incident ID | INC-SQS-005 |
| AWS Services | SQS, DynamoDB |
| AWS Region | us-east-1 |
| Queue | sqs-lab05-orders |
| Table | sqs-lab05-idempotency |
| Severity | Simulated duplicate business processing |
| Primary Symptom | Same order applied twice |
| Fault Message | ORD-5001 |
| Unsafe Counter | 2 |
| Remediation Message | ORD-5002 |
| Safe Counter | 1 |
| Root Cause | Missing idempotency |
| Remediation | DynamoDB transactional idempotency |
| Verification | Completion marker and counter |
| Status | Resolved upon successful verification |

### Simulated Incident Timeline

| Stage | Activity |
|---|---|
| Preparation | Created queue and table |
| Fault Injection | Worker A processes without deleting |
| Redelivery | Worker B receives ORD-5001 |
| Detection | Counter reaches 2 |
| Investigation | Compared MessageIds and receive counts |
| Root Cause | No duplicate-processing protection |
| Remediation | Added transactional idempotency |
| Recovery Test | ORD-5002 delivered twice |
| Verification | Counter remains 1 |
| Monitoring | CloudWatch reviewed |
| Closure | Temporary resources deleted |

This timeline describes the simulated sequence rather than actual incident timestamps.

### Interview Questions and Answers

**Q1. Why can SQS messages be processed multiple times?**

Standard queues provide at-least-once delivery, and an unacknowledged message can become visible again.

**Q2. What happens when processing succeeds but DeleteMessage is not called?**

The message may be redelivered after the visibility timeout expires.

**Q3. What is the difference between duplicate delivery and duplicate processing?**

Duplicate delivery is receiving a message more than once. Duplicate processing is applying the business operation more than once.

**Q4. What is idempotency?**

Executing the same logical operation multiple times without producing additional business effects after successful completion.

**Q5. Why is visibility timeout insufficient to prevent duplicates?**

Standard SQS delivery does not guarantee exactly-once delivery.

**Q6. What is an idempotency key?**

A stable identifier used to recognize the same logical business operation.

**Q7. Why use an order ID instead of MessageId?**

Different SQS messages may represent the same logical order.

**Q8. How can DynamoDB support idempotency?**

Using conditional writes, unique completion markers, and transactions.

**Q9. Why use attribute_not_exists?**

It prevents overwriting or recreating a marker for an already-completed operation.

**Q10. Why use DynamoDB transactions?**

To commit the idempotency marker and related business state atomically.

**Q11. What happens when the marker already exists?**

The conditional write prevents the transaction from applying the operation again.

**Q12. Can a transaction failure always be treated as a duplicate?**

No. The application must distinguish duplicate conditions from unrelated transaction failures.

**Q13. Why use strongly consistent reads when verifying the marker?**

To obtain an up-to-date view of the completed marker in the Region where the write occurred.

**Q14. Should the consumer delete duplicate messages?**

After safely confirming that the intended business operation has already completed, the consumer can acknowledge the repeated message.

**Q15. Does DynamoDB idempotency protect external payment APIs automatically?**

No. External operations need their own idempotency and recovery guarantees.

**Q16. What happens if the database operation succeeds but message deletion fails?**

The message may return, but idempotency can prevent reapplying the database operation.

**Q17. Which CloudWatch metrics are useful?**

NumberOfMessagesReceived, NumberOfMessagesDeleted, ApproximateNumberOfMessagesVisible, and ApproximateNumberOfMessagesNotVisible.

**Q18. Why is a separate existence check insufficient for concurrent consumers?**

Two consumers can both observe a missing marker. An atomic conditional write is needed to enforce uniqueness.

**Q19. What is the role of a DLQ?**

It isolates repeatedly failing messages for investigation and controlled recovery.

**Q20. How would you explain this lab in an interview?**

I created a production-style Amazon SQS troubleshooting lab using AWS CLI, Python, Boto3, and DynamoDB.

I simulated a worker that successfully updated business state but crashed before deleting its SQS message.

After the visibility timeout expired, the same message was received and processed again.

I verified that one logical order caused two DynamoDB counter increments.

I then implemented idempotency using a stable order ID and a DynamoDB transaction containing a conditional completion-marker write and an atomic counter update.

I simulated the same failure again and verified that the duplicate message was detected.

The consumer skipped the repeated business operation, and the safe counter remained at one.

Finally, I reviewed SQS CloudWatch metrics, IAM security, retry behavior, and resource cleanup.

This lab demonstrated SQS at-least-once delivery, duplicate-processing investigation, DynamoDB transactional idempotency, and production-style incident remediation.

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
│   ├── consumer.py
│   ├── .gitignore
│   ├── lab05-resources.env
│   │
│   └── evidence/
│       ├── queue-baseline.json
│       ├── table-baseline.json
│       ├── unsafe-send.json
│       ├── unsafe-first.json
│       ├── unsafe-second.json
│       ├── unsafe-counter.json
│       ├── safe-send.json
│       ├── safe-first.json
│       ├── safe-second.json
│       ├── safe-counter.json
│       ├── idempotency-marker.json
│       ├── idempotency-verification.json
│       ├── messages-received-metrics.json
│       └── messages-deleted-metrics.json
│
├── 06-dlq-not-receiving-messages/
├── 07-fifo-message-deduplication/
├── 08-lambda-sqs-event-source-failure/
├── 09-poison-message-investigation/
└── 10-queue-backlog-processing-delay/
```

### Recommended Public GitHub Folder

```text
05-messages-processed-multiple-times/
├── README.md
├── consumer.py
└── .gitignore
```

The Python source file is suitable for publication after review.

Local evidence files and resource configuration should remain excluded from Git.

### Recommended Root `.gitignore`

```gitignore
# SQS Lab 05
05-messages-processed-multiple-times/evidence/
05-messages-processed-multiple-times/lab05-resources.env

# Python environments
.venv/
__pycache__/
*.pyc

# Environment
.env
.env.*
*-resources.env

# Logs and credentials
*.log
*.pem
*.key
```

### Lessons Learned

This lab demonstrates how Amazon SQS at-least-once delivery can expose weaknesses in application business logic.

We created an SQS Standard queue and a DynamoDB table.

We developed a Python/Boto3 consumer with two processing modes.

The unsafe mode intentionally applied a business operation on every receive.

We simulated a worker crash after the database update but before DeleteMessage.

After redelivery, the consumer repeated the business operation.

The DynamoDB counter confirmed that one order had been processed twice.

Next, we implemented transactional idempotency.

The safe mode used a conditional completion marker and counter update within one DynamoDB transaction.

When the same order was redelivered, the existing completion marker prevented another counter increment.

The counter remained equal to one.

Finally, we reviewed monitoring, IAM security, production reliability considerations, and cleaned up the AWS resources.

### Skills Demonstrated

- Amazon SQS.
- Standard queue behavior.
- At-least-once message delivery.
- Duplicate message processing.
- AWS CLI v2.
- Linux Bash.
- Python 3.
- Boto3.
- Amazon DynamoDB.
- DynamoDB conditional expressions.
- DynamoDB transactions.
- Idempotency keys.
- Durable completion markers.
- Consistent reads.
- SQS visibility timeout.
- DeleteMessage.
- Message acknowledgment.
- CloudWatch monitoring.
- IAM least privilege.
- Root cause analysis.
- Production incident remediation.
- AWS cost management.
- Resource cleanup.

### Final Outcome

| Item | Expected Result |
|---|---|
| Incident ID | INC-SQS-005 |
| Scenario | Messages Processed Multiple Times |
| AWS Region | us-east-1 |
| SQS Queue | sqs-lab05-orders |
| DynamoDB Table | sqs-lab05-idempotency |
| Fault Message | ORD-5001 |
| Unsafe Receives | 2 |
| Unsafe Business Operations | 2 |
| Root Cause | Missing idempotency |
| Remediation Message | ORD-5002 |
| Safe Receives | 2 |
| Safe Business Operations | 1 |
| Completion Marker | Created |
| Duplicate Detection | Successful |
| Duplicate Operation | Skipped |
| SQS Monitoring | Reviewed |
| Cleanup | Queue and table deleted |
| Incident Status | Resolved upon successful verification |

**Key Takeaway:** Preventing duplicate delivery is not the same as preventing duplicate business processing. Reliable SQS consumers must use durable idempotency controls and safely acknowledge messages after processing.

---

## Official AWS Documentation

- [Amazon SQS Developer Guide](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/welcome.html)
- [Amazon SQS At-Least-Once Delivery](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/standard-queues-at-least-once-delivery.html)
- [Amazon SQS Visibility Timeout](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html)
- [AWS CLI — SendMessage](https://docs.aws.amazon.com/cli/latest/reference/sqs/send-message.html)
- [AWS CLI — ReceiveMessage](https://docs.aws.amazon.com/cli/latest/reference/sqs/receive-message.html)
- [AWS CLI — DeleteMessage](https://docs.aws.amazon.com/cli/latest/reference/sqs/delete-message.html)
- [DynamoDB Conditional Expressions](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/Expressions.ConditionExpressions.html)
- [DynamoDB Transactional Operations](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/transactions.html)
- [DynamoDB TransactWriteItems](https://docs.aws.amazon.com/amazondynamodb/latest/APIReference/API_TransactWriteItems.html)
- [SQS CloudWatch Metrics](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-available-cloudwatch-metrics.html)
- [Amazon SQS Pricing](https://aws.amazon.com/sqs/pricing/)
- [Amazon DynamoDB Pricing](https://aws.amazon.com/dynamodb/pricing/)