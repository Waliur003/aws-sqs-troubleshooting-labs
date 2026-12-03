# Lab 10 — Amazon SQS Queue Backlog Processing Delay

**Production-Style AWS Cloud Engineering & Cloud Security Engineering Troubleshooting**

## Overview

This lab demonstrates how to investigate and remediate an Amazon SQS message-processing backlog caused by slow AWS Lambda consumers and restricted processing concurrency.

Amazon Simple Queue Service (SQS) is commonly used to decouple applications and support asynchronous message processing.

AWS Lambda integrates with Amazon SQS through an event source mapping, which polls the queue and invokes the function with message batches.

In production, a queue backlog develops when incoming messages arrive faster than consumers can process them.

Unlike incidents caused by missing permissions, disabled event source mappings, or application exceptions, a performance-related backlog can occur while the queue and consumer remain operational.

This makes the incident more difficult to diagnose.

In this lab, we deploy a Python Lambda function that simulates a slow external dependency using a two-second processing delay per message.

We deliberately configure the Lambda event source mapping with:

- Batch size of one.
- Maximum concurrency of two.
- Two-second processing delay per record.

Next, we publish 40 simulated customer orders using Amazon SQS SendMessageBatch.

We observe the source queue backlog, capture Lambda processing logs, and investigate event source mapping limits and function duration.

After identifying the throughput bottleneck, we optimize the integration by:

1. Reducing simulated processing delay from two seconds to 0.1 seconds per record.
2. Increasing batch size from one to five.
3. Increasing maximum event source mapping concurrency from two to five.

We then publish another 40 orders and verify that every order is processed.

Finally, we compare the slow and optimized phases, investigate CloudWatch metrics, review production security and scaling considerations, and clean up the temporary AWS resources.

### Primary Learning Outcome

**An SQS queue can accumulate messages even when Lambda is healthy. Production troubleshooting must investigate consumer processing duration, batching, concurrency limits, incoming message rates, and downstream capacity together.**

---

## 01. Incident Metadata

| Item | Configuration |
|---|---|
| Incident ID | INC-SQS-010 |
| Lab Name | Queue Backlog Processing Delay |
| Difficulty | Advanced |
| Primary Services | Amazon SQS, AWS Lambda |
| Supporting Services | IAM, CloudWatch Logs, CloudWatch Metrics |
| AWS Region | `us-east-1` |
| Operating System | WSL2 Ubuntu |
| Tools | AWS CLI v2, Bash, Python 3.12, jq, zip |
| SQS Queue | `sqs-lab10-orders` |
| Lambda Function | `sqs-lab10-order-processor` |
| IAM Role | `sqs-lab10-lambda-role` |
| Lambda Timeout | 10 seconds |
| Lambda Memory | 128 MB |
| SQS Visibility Timeout | 60 seconds |
| Initial Batch Size | 1 |
| Initial Maximum Concurrency | 2 |
| Initial Processing Delay | 2 seconds/record |
| Optimized Batch Size | 5 |
| Optimized Maximum Concurrency | 5 |
| Optimized Processing Delay | 0.1 seconds/record |
| Slow Workload | 40 messages |
| Optimized Workload | 40 messages |
| Root Cause | Constrained consumer processing capacity |
| Remediation | Processing optimization, batching, concurrency |
| Project Tag | SQS-Troubleshooting-Lab10 |
| Cleanup | Delete SQS, Lambda, mapping, IAM role and logs |

---

## 02. Learning Objectives

By completing this lab, engineers should understand:

1. Amazon SQS queue backlogs.
2. Asynchronous message-processing throughput.
3. AWS Lambda event source mappings.
4. MaximumConcurrency configuration.
5. Lambda batch size.
6. Lambda function execution duration.
7. Lambda invocation concurrency.
8. SQS visible and in-flight messages.
9. ApproximateAgeOfOldestMessage.
10. AWS CLI troubleshooting.
11. SendMessageBatch.
12. Bash traffic generation.
13. Lambda processing simulations.
14. Message-processing verification.
15. CloudWatch Logs investigation.
16. CloudWatch metrics analysis.
17. Lambda performance optimization.
18. Consumer capacity planning.
19. Processing latency comparisons.
20. Root cause analysis.
21. Production scaling risks.
22. IAM least privilege.
23. Idempotency requirements.
24. Retry and failure handling.
25. AWS resource cleanup.

---

## 03. Production Incident Scenario

### Business Context

An e-commerce company uses Amazon SQS to buffer incoming customer orders.

The order-processing architecture contains:

- A customer-facing application.
- An order producer.
- An SQS Standard queue.
- A Lambda event source mapping.
- A Python Lambda consumer.
- CloudWatch monitoring.

The producer submits order messages asynchronously.

Lambda receives the messages and performs a processing operation.

### Production Incident

During a promotional sale, the application receives a sudden increase in customer orders.

The producer publishes new messages much faster than Lambda can process them.

The event source mapping allows only two concurrent Lambda invocations.

Each Lambda invocation processes one order and takes approximately two seconds.

As incoming messages accumulate, customer orders experience increasing processing delays.

### Production Symptoms

- SendMessage succeeds.
- SQS queue remains available.
- Lambda function remains Active.
- Event source mapping remains Enabled.
- No Lambda application error is required.
- Visible message count increases.
- Oldest-message age can increase.
- Lambda concurrency reaches the configured mapping limit.
- Message-processing completion is delayed.

### Potential Business Impact

- Delayed customer orders.
- Slow inventory updates.
- Delayed notifications.
- Increased processing latency.
- Queue retention risks during prolonged backlogs.
- Higher operational costs.
- Increased pressure on downstream dependencies.
- Reduced application responsiveness.

### Incident Objective

Identify the consumer throughput bottleneck and improve processing capacity while preserving message reliability and operational safety.

---

## 04. AWS Architecture

### Initial Architecture — Slow Processing

```text
                 Order Producer
                       |
                       v
                 SendMessageBatch
                       |
                       v
                 Amazon SQS
                  40 Messages
                       |
                       v
                  Queue Backlog
                       |
                       v
              Lambda Event Source
                    Mapping
                       |
             BatchSize = 1
             MaximumConcurrency = 2
                       |
                +------+------+
                |             |
                v             v
            Lambda A      Lambda B
                |             |
                v             v
             2 Seconds     2 Seconds
             Per Record    Per Record
                |             |
                +------+------+
                       |
                       v
                 Slow Processing
                       |
                       v
                Backlog Decreases
                     Slowly
```

### Optimized Architecture

```text
                 Order Producer
                       |
                       v
                 SendMessageBatch
                       |
                       v
                 Amazon SQS
                  40 Messages
                       |
                       v
              Lambda Event Source
                    Mapping
                       |
                BatchSize = 5
              MaximumConcurrency = 5
                       |
        +--------------+--------------+
        |              |              |
        v              v              v
     Lambda A       Lambda B       Lambda C
        |              |              |
        v              v              v
    Batch of 5     Batch of 5     Batch of 5
        |              |              |
        v              v              v
      0.1 Second Processing Per Record
                       |
                       v
                 Faster Processing
                       |
                       v
                  Queue Drains
```

### AWS Components

| Component | Purpose |
|---|---|
| Amazon SQS | Stores order messages |
| AWS Lambda | Processes order batches |
| Event Source Mapping | Connects SQS to Lambda |
| MaximumConcurrency | Limits concurrent invocations from the mapping |
| BatchSize | Controls records per invocation |
| IAM Execution Role | Grants Lambda access to SQS and logging |
| CloudWatch Logs | Records individual processing completion |
| CloudWatch Metrics | Measures backlog, duration, concurrency and errors |
| AWS CLI | Creates resources and investigates performance |
| Bash | Generates traffic and collects evidence |
| Python | Implements the consumer |
| jq | Parses and validates JSON |

---

## 05. Understanding SQS Queue Backlogs

An SQS backlog occurs when messages accumulate faster than they can be processed.

### Basic Relationship

```text
Incoming Message Rate
          |
          v
       SQS Queue
          |
          v
Consumer Processing Capacity
```

A sustained backlog can occur when:

```text
Incoming Rate > Processing Rate
```

### Example

If a producer sends 100 messages per second while consumers process only 50 messages per second:

```text
Incoming:   100 messages/second

Processed:   50 messages/second

Backlog Growth:
             50 messages/second
```

### Common Causes

- Slow application code.
- Slow database queries.
- Slow external APIs.
- Low Lambda concurrency.
- Small batch size.
- Lambda throttling.
- Consumer errors and retries.
- Insufficient downstream capacity.
- Sudden increases in incoming traffic.

### Important Lesson

An increasing backlog does not necessarily indicate a failed consumer.

The consumer may be functioning correctly but operating below the required throughput.

---

## 06. Understanding Lambda Concurrency

Lambda concurrency represents the number of function invocations executing simultaneously.

For SQS event source mappings, maximum concurrency can limit the number of concurrent invocations initiated through the mapping.

### Initial Configuration

```text
MaximumConcurrency = 2
```

This means the mapping is limited to two concurrent Lambda invocations.

### Example

```text
SQS Queue
    |
    v
Event Source Mapping
    |
    +--------+--------+
    |                 |
    v                 v
Lambda Invocation 1  Lambda Invocation 2
    |                 |
    v                 v
Processing           Processing
```

### Optimized Configuration

```text
MaximumConcurrency = 5
```

The mapping can use up to five concurrent invocations, subject to other Lambda scaling and concurrency constraints.

### Important Distinction

MaximumConcurrency belongs to the event source mapping.

Reserved concurrency belongs to the Lambda function.

They control different aspects of concurrency.

### Production Consideration

Increasing concurrency can overwhelm downstream systems.

Always evaluate database connections, API rate limits, account quotas, and workload characteristics before increasing parallelism.

---

## 07. Understanding Lambda Batch Size

Batch size determines the maximum number of records Lambda receives in a single invocation.

### Initial Configuration

```text
BatchSize = 1
```

One invocation processes one message.

### Optimized Configuration

```text
BatchSize = 5
```

One invocation can process up to five messages.

### Example

```text
SQS Messages
     |
     +---- Message 1
     +---- Message 2
     +---- Message 3
     +---- Message 4
     +---- Message 5
     |
     v
Lambda Invocation
     |
     v
Process Batch
```

### Benefits

- Reduces invocation overhead per message.
- Can improve throughput.
- Supports efficient batch operations.

### Risks

- Larger batches can increase invocation duration.
- A failed invocation can cause the whole batch to be retried.
- Consumers must handle partial failures correctly.
- Large batches may put additional pressure on memory and dependencies.

### Important Lesson

Larger batches can improve throughput, but the optimal size depends on processing behavior and failure handling.

---

## 08. Understanding Processing Throughput

A simplified throughput estimate is:

```text
Throughput ≈
(Concurrent Invocations × Messages Per Invocation)
÷ Invocation Duration
```

### Slow Configuration

```text
Concurrency = 2

Batch Size = 1

Processing Time = 2 seconds
```

Estimated steady-state throughput:

```text
(2 × 1) / 2

= 1 message per second
```

### Optimized Configuration

```text
Concurrency = 5

Batch Size = 5

Processing Time = 0.1 second per record
```

Assuming sequential processing within each batch:

```text
Batch Duration ≈ 5 × 0.1

= 0.5 seconds
```

Estimated steady-state throughput:

```text
(5 × 5) / 0.5

= 50 messages per second
```

### Important Limitation

These estimates exclude:

- Lambda cold starts.
- Event source polling overhead.
- CloudWatch logging overhead.
- SQS delivery timing.
- AWS scaling behavior.
- Network latency.
- Downstream dependencies.
- Account concurrency restrictions.

The actual lab may not achieve the theoretical throughput.

We use real processing evidence to evaluate the configuration.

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

### Relevant IAM Actions

```text
sts:GetCallerIdentity

sqs:CreateQueue
sqs:GetQueueUrl
sqs:GetQueueAttributes
sqs:ListQueueTags
sqs:SendMessageBatch
sqs:DeleteQueue

lambda:CreateFunction
lambda:GetFunction
lambda:GetFunctionConfiguration
lambda:UpdateFunctionConfiguration
lambda:DeleteFunction
lambda:CreateEventSourceMapping
lambda:GetEventSourceMapping
lambda:UpdateEventSourceMapping
lambda:DeleteEventSourceMapping
lambda:ListTags

iam:CreateRole
iam:GetRole
iam:PassRole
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

These actions are relevant to the exercise and are not a complete IAM policy.

### Safety Rules

- Use dedicated lab resources.
- Do not modify production queues or Lambda functions.
- Generate only fabricated orders.
- Keep traffic generation bounded.
- Do not create uncontrolled processing loops.
- Avoid unnecessarily high concurrency.
- Verify resource tags before deletion.
- Protect operational evidence.
- Remove temporary AWS resources after completion.

### Lab Tag

```text
Project = SQS-Troubleshooting-Lab10
```

---

## 10. Prepare WSL2 Ubuntu

### Step 1 — Create Directory

```bash
cd ~/aws-sqs-troubleshooting-labs

mkdir -p 10-queue-backlog-processing-delay

cd 10-queue-backlog-processing-delay

mkdir -p evidence
```

### Step 2 — Verify Tools

```bash
aws --version
python3 --version
jq --version
zip -v | head -n 2
```

### Step 3 — Install Dependencies

```bash
sudo apt update

sudo apt install -y jq zip python3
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

export QUEUE_NAME="sqs-lab10-orders"

export FUNCTION_NAME="sqs-lab10-order-processor"

export ROLE_NAME="sqs-lab10-lambda-role"

export PROJECT_TAG="SQS-Troubleshooting-Lab10"

export QUEUE_ARN="arn:aws:sqs:${AWS_REGION}:${ACCOUNT_ID}:${QUEUE_NAME}"

export ROLE_ARN="arn:aws:iam::${ACCOUNT_ID}:role/${ROLE_NAME}"

export FUNCTION_ARN="arn:aws:lambda:${AWS_REGION}:${ACCOUNT_ID}:function:${FUNCTION_NAME}"

export LOG_GROUP="/aws/lambda/${FUNCTION_NAME}"
```

### Step 6 — Verify

```bash
echo "$AWS_REGION"
echo "$ACCOUNT_ID"
echo "$QUEUE_NAME"
echo "$FUNCTION_NAME"
echo "$ROLE_NAME"
```

### Step 7 — Create `.gitignore`

```bash
cat > .gitignore <<'EOF'
evidence/
lab10-resources.env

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

## 11. Verify Existing Resources

Before creating the environment, check that the resource names are available.

### Step 1 — Check SQS Queue

```bash
aws sqs get-queue-url \
  --queue-name "$QUEUE_NAME" \
  --region "$AWS_REGION"
```

Expected for a clean environment:

```text
QueueDoesNotExist
```

### Step 2 — Check Lambda Function

```bash
aws lambda get-function \
  --function-name "$FUNCTION_NAME" \
  --region "$AWS_REGION"
```

Expected:

```text
ResourceNotFoundException
```

### Step 3 — Check IAM Role

```bash
aws iam get-role \
  --role-name "$ROLE_NAME"
```

Expected:

```text
NoSuchEntity
```

If resources already exist, verify that they belong to this disposable lab before proceeding.

---

## 12. Create Amazon SQS Source Queue

### Step 1 — Create Queue

```bash
aws sqs create-queue \
  --queue-name "$QUEUE_NAME" \
  --attributes \
    VisibilityTimeout=60,ReceiveMessageWaitTimeSeconds=10 \
  --tags "Project=$PROJECT_TAG" \
  --region "$AWS_REGION"
```

### Step 2 — Retrieve URL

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

### Step 4 — Inspect Queue Attributes

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names All \
  --region "$AWS_REGION" \
  > evidence/queue-baseline.json
```

### Step 5 — Verify Visibility Timeout

```bash
jq -e '
  .Attributes.VisibilityTimeout == "60"
' evidence/queue-baseline.json
```

Expected:

```text
true
```

### Why 60 Seconds?

The Lambda function timeout is 10 seconds.

A 60-second visibility timeout follows the AWS recommended baseline of at least six times the function timeout for this integration.

---

## 13. Create Lambda IAM Execution Role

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

### Step 2 — Create Role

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

### Step 4 — Verify

```bash
aws iam list-attached-role-policies \
  --role-name "$ROLE_NAME"
```

Expected policy:

```text
AWSLambdaSQSQueueExecutionRole
```

### Security Consideration

The managed policy is convenient for an isolated training exercise.

Production execution roles should use resource-scoped permissions wherever practical.

---

## 14. Create the Slow Lambda Consumer

### Application Objective

Simulate slow message processing using a configurable delay.

The Lambda function reads:

```text
PROCESSING_DELAY
PHASE
```

The initial configuration is:

```text
PROCESSING_DELAY = 2
PHASE = slow
```

### Complete `lambda_function.py`

```python
import json
import logging
import os
import time

logger = logging.getLogger()
logger.setLevel(logging.INFO)


def lambda_handler(event, context):
    processing_delay = float(
        os.environ.get("PROCESSING_DELAY", "2")
    )

    phase = os.environ.get("PHASE", "slow")

    records = event.get("Records", [])

    for record in records:
        body = json.loads(record["body"])

        order_id = body["order_id"]

        start = time.monotonic()

        # Simulate a database or external API operation
        time.sleep(processing_delay)

        elapsed = time.monotonic() - start

        logger.info(json.dumps({
            "event": "ORDER_PROCESSED",
            "phase": phase,
            "order_id": order_id,
            "message_id": record["messageId"],
            "processing_seconds": round(elapsed, 3),
            "aws_request_id": context.aws_request_id
        }))

    logger.info(json.dumps({
        "event": "BATCH_COMPLETED",
        "phase": phase,
        "record_count": len(records),
        "aws_request_id": context.aws_request_id
    }))

    return {
        "statusCode": 200,
        "processed_count": len(records)
    }
```

### Step 1 — Verify Syntax

```bash
python3 -m py_compile lambda_function.py
```

### Step 2 — Create Deployment Package

```bash
zip lambda_function.zip lambda_function.py
```

### Step 3 — Deploy Lambda

```bash
aws lambda create-function \
  --function-name "$FUNCTION_NAME" \
  --runtime python3.12 \
  --handler lambda_function.lambda_handler \
  --role "$ROLE_ARN" \
  --zip-file fileb://lambda_function.zip \
  --timeout 10 \
  --memory-size 128 \
  --environment 'Variables={PROCESSING_DELAY=2,PHASE=slow}' \
  --tags "Project=$PROJECT_TAG" \
  --region "$AWS_REGION"
```

### Step 4 — Wait for Active State

```bash
aws lambda wait function-active-v2 \
  --function-name "$FUNCTION_NAME" \
  --region "$AWS_REGION"
```

### Step 5 — Save Configuration

```bash
aws lambda get-function-configuration \
  --function-name "$FUNCTION_NAME" \
  --query '{
    State:State,
    Timeout:Timeout,
    Memory:MemorySize,
    Environment:Environment.Variables
  }' \
  --region "$AWS_REGION" \
  > evidence/lambda-slow-configuration.json
```

### Step 6 — Inspect

```bash
jq . evidence/lambda-slow-configuration.json
```

Expected values:

```text
Timeout = 10
Memory = 128
PROCESSING_DELAY = 2
PHASE = slow
```

### Application Behavior

| Component | Purpose |
|---|---|
| PROCESSING_DELAY | Simulates slow processing |
| PHASE | Identifies test phase |
| time.sleep | Introduces controlled delay |
| ORDER_PROCESSED | Records successful message processing |
| BATCH_COMPLETED | Records batch completion |
| processing_seconds | Records simulated processing time |

The function does not access a real database.

---

## 15. Create Constrained Event Source Mapping

### Objective

Limit processing capacity using:

```text
BatchSize = 1
MaximumConcurrency = 2
```

### Step 1 — Create Mapping

```bash
aws lambda create-event-source-mapping \
  --function-name "$FUNCTION_NAME" \
  --event-source-arn "$QUEUE_ARN" \
  --batch-size 1 \
  --scaling-config '{"MaximumConcurrency":2}' \
  --enabled \
  --region "$AWS_REGION" \
  > evidence/mapping-created.json
```

### Step 2 — Extract UUID

```bash
export MAPPING_UUID=$(jq -r \
  '.UUID' evidence/mapping-created.json)

echo "$MAPPING_UUID"
```

### Step 3 — Wait for Enabled State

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

### Step 4 — Save Configuration

```bash
aws lambda get-event-source-mapping \
  --uuid "$MAPPING_UUID" \
  --query '{
    State:State,
    BatchSize:BatchSize,
    ScalingConfig:ScalingConfig,
    EventSourceArn:EventSourceArn
  }' \
  --region "$AWS_REGION" \
  > evidence/mapping-slow-configuration.json
```

### Step 5 — Verify

```bash
jq -e '
  .State == "Enabled"
  and .BatchSize == 1
  and .ScalingConfig.MaximumConcurrency == 2
' evidence/mapping-slow-configuration.json
```

Expected:

```text
true
```

### Finding

The event source mapping is healthy but deliberately constrained.

---

## 16. Create the SQS Traffic Generator

### Objective

Generate a controlled workload of 40 simulated orders.

SQS SendMessageBatch supports up to 10 message entries per request.

### Complete `send-orders.sh`

```bash
cat > send-orders.sh <<'EOF'
#!/usr/bin/env bash

set -euo pipefail

PHASE="${1:?Usage: $0 PHASE COUNT}"
COUNT="${2:?Usage: $0 PHASE COUNT}"

: "${QUEUE_URL:?Missing QUEUE_URL}"
: "${AWS_REGION:?Missing AWS_REGION}"

if ! [[ "$COUNT" =~ ^[0-9]+$ ]] || (( COUNT < 1 )); then
  echo "COUNT must be a positive integer."
  exit 1
fi

mkdir -p evidence

for ((start=1; start<=COUNT; start+=10)); do

  end=$((start + 9))

  if (( end > COUNT )); then
    end=$COUNT
  fi

  FILE="evidence/${PHASE}-batch-${start}.json"

  jq -n \
    --arg phase "$PHASE" \
    --argjson start "$start" \
    --argjson end "$end" \
    '[
      range($start; $end + 1)
      | {
          Id: ("msg-" + tostring),
          MessageBody: ({
            order_id: ($phase + "-ORD-" + tostring),
            phase: $phase,
            status: "PENDING"
          } | tojson)
        }
    ]' > "$FILE"

  echo "Sending orders $start through $end"

  aws sqs send-message-batch \
    --queue-url "$QUEUE_URL" \
    --entries "file://$FILE" \
    --region "$AWS_REGION" \
    > "evidence/${PHASE}-send-${start}.json"

  FAILED=$(jq -r \
    '(.Failed // [] | length)' \
    "evidence/${PHASE}-send-${start}.json")

  if (( FAILED > 0 )); then
    echo "ERROR: $FAILED messages failed to send."
    jq '.Failed' "evidence/${PHASE}-send-${start}.json"
    exit 1
  fi

done

echo "Producer completed $COUNT send attempts."
EOF

chmod +x send-orders.sh
```

### Step 1 — Verify Syntax

```bash
bash -n send-orders.sh
```

### Step 2 — Understand Script

| Component | Purpose |
|---|---|
| PHASE | Identifies slow or optimized workload |
| COUNT | Number of messages |
| jq | Creates valid JSON entries |
| SendMessageBatch | Publishes messages efficiently |
| Evidence files | Records each producer response |
| Failed array | Detects partial batch failures |
| Bounded loop | Prevents uncontrolled traffic |

### Important Production Detail

SendMessageBatch can return a successful API response while individual entries fail.

Always inspect both Successful and Failed arrays.

---

## 17. Fault Injection — Slow Consumer Backlog

### Step 1 — Record Start Time

```bash
export SLOW_START=$(date -u '+%Y-%m-%dT%H:%M:%SZ')

echo "$SLOW_START" \
  > evidence/slow-start.txt
```

### Step 2 — Send 40 Orders

```bash
./send-orders.sh slow 40
```

### Step 3 — Verify Producer Success

```bash
jq -s '
  {
    successful_entries:
      ([.[] | .Successful[]?] | length),
    failed_entries:
      ([.[] | .Failed[]?] | length)
  }
' evidence/slow-send-*.json
```

Expected:

```json
{
  "successful_entries": 40,
  "failed_entries": 0
}
```

### Step 4 — Inspect Backlog

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesNotVisible \
  --region "$AWS_REGION" \
  > evidence/slow-initial-backlog.json
```

### Step 5 — Inspect Evidence

```bash
jq . evidence/slow-initial-backlog.json
```

### Expected Behavior

The producer sends 40 messages.

Lambda processes messages with two concurrent invocations.

Each record takes approximately two seconds.

The queue develops a temporary backlog while the consumer works through the messages.

Actual visible and in-flight message counts depend on timing and SQS metric approximation.

---

## 18. Monitor the Backlog

### Objective

Capture queue-state snapshots as Lambda processes the workload.

### Complete `monitor-backlog.sh`

```bash
cat > monitor-backlog.sh <<'EOF'
#!/usr/bin/env bash

set -euo pipefail

PHASE="${1:?Usage: $0 PHASE}"

MAX_CHECKS=45

: "${QUEUE_URL:?Missing QUEUE_URL}"
: "${AWS_REGION:?Missing AWS_REGION}"

OUTPUT="evidence/${PHASE}-backlog.jsonl"

: > "$OUTPUT"

START=$(date +%s)
DRAINED=0

for ((attempt=1; attempt<=MAX_CHECKS; attempt++)); do

  RESPONSE=$(aws sqs get-queue-attributes \
    --queue-url "$QUEUE_URL" \
    --attribute-names \
      ApproximateNumberOfMessages \
      ApproximateNumberOfMessagesNotVisible \
    --region "$AWS_REGION")

  VISIBLE=$(jq -r \
    '.Attributes.ApproximateNumberOfMessages // "0"' \
    <<< "$RESPONSE")

  INFLIGHT=$(jq -r \
    '.Attributes.ApproximateNumberOfMessagesNotVisible // "0"' \
    <<< "$RESPONSE")

  ELAPSED=$(($(date +%s) - START))

  jq -nc \
    --arg phase "$PHASE" \
    --argjson elapsed "$ELAPSED" \
    --argjson visible "$VISIBLE" \
    --argjson inflight "$INFLIGHT" \
    '{
      phase: $phase,
      elapsed_seconds: $elapsed,
      visible_messages: $visible,
      inflight_messages: $inflight
    }' >> "$OUTPUT"

  echo "Time=${ELAPSED}s Visible=$VISIBLE InFlight=$INFLIGHT"

  if (( VISIBLE == 0 && INFLIGHT == 0 )); then
    echo "Queue appears drained."
    DRAINED=1
    break
  fi

  sleep 3

done

END=$(date +%s)

echo "$((END - START))" \
  > "evidence/${PHASE}-monitor-duration.txt"

if (( DRAINED == 0 )); then
  echo "Queue did not appear drained within bounded checks."
  exit 1
fi
EOF

chmod +x monitor-backlog.sh
```

### Step 1 — Validate Syntax

```bash
bash -n monitor-backlog.sh
```

### Step 2 — Run Monitoring

```bash
./monitor-backlog.sh slow
```

### Step 3 — Inspect Snapshots

```bash
jq . evidence/slow-backlog.jsonl
```

### Step 4 — Inspect Monitoring Duration

```bash
cat evidence/slow-monitor-duration.txt
```

### Important Limitation

This measures how long the monitor ran.

It does not measure the full producer-to-consumer latency because monitoring begins after message production.

SQS queue counts are approximate.

A reported zero backlog must be corroborated with actual order-processing evidence.

---

## 19. Verify All 40 Slow Messages

### Step 1 — Retrieve Lambda Logs

```bash
aws logs filter-log-events \
  --log-group-name "$LOG_GROUP" \
  --filter-pattern '"ORDER_PROCESSED"' \
  --region "$AWS_REGION" \
  > evidence/slow-processing-logs.json
```

### Step 2 — Count Unique Processed Orders

```bash
jq '
  [
    .events[]?.message
    | capture("slow-ORD-(?<id>[0-9]+)")?
    | .id
  ]
  | unique
  | length
' evidence/slow-processing-logs.json
```

Expected after all processing and logs arrive:

```text
40
```

### Step 3 — Save Verification Summary

```bash
jq '
  [
    .events[]?.message
    | capture("slow-ORD-(?<id>[0-9]+)")?
    | .id
  ]
  | unique
  | {
      processed_unique_orders: length,
      expected_orders: 40,
      all_processed: (length == 40)
    }
' evidence/slow-processing-logs.json \
  > evidence/slow-verification.json
```

### Step 4 — Validate

```bash
jq -e '.all_processed == true' \
  evidence/slow-verification.json
```

Expected:

```text
true
```

### Important Verification Note

If fewer than 40 unique orders appear:

1. Check Lambda errors.
2. Check the event source mapping state.
3. Check SQS visible and in-flight message counts.
4. Check log delivery.
5. Repeat the log query before continuing.

Do not assume completion solely because the queue appears empty.

---

## 20. Investigate the Bottleneck

### Step 1 — Inspect Event Source Mapping

```bash
aws lambda get-event-source-mapping \
  --uuid "$MAPPING_UUID" \
  --query '{
    State:State,
    BatchSize:BatchSize,
    ScalingConfig:ScalingConfig
  }' \
  --region "$AWS_REGION"
```

Expected:

```json
{
  "State": "Enabled",
  "BatchSize": 1,
  "ScalingConfig": {
    "MaximumConcurrency": 2
  }
}
```

### Step 2 — Inspect Lambda Processing Delay

```bash
aws lambda get-function-configuration \
  --function-name "$FUNCTION_NAME" \
  --query '{
    Timeout:Timeout,
    Environment:Environment.Variables
  }' \
  --region "$AWS_REGION"
```

Expected:

```text
PROCESSING_DELAY = 2
```

### Step 3 — Investigate Lambda Errors

```bash
aws cloudwatch get-metric-statistics \
  --namespace AWS/Lambda \
  --metric-name Errors \
  --dimensions Name=FunctionName,Value="$FUNCTION_NAME" \
  --start-time "$SLOW_START" \
  --end-time "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" \
  --period 60 \
  --statistics Sum \
  --region "$AWS_REGION" \
  > evidence/slow-lambda-errors.json
```

### Investigation Findings

| Check | Expected Finding |
|---|---|
| SQS Queue | Operational |
| Lambda Function | Active |
| Event Source Mapping | Enabled |
| Processing Delay | Approximately 2 seconds |
| Batch Size | 1 |
| Maximum Concurrency | 2 |
| Lambda Errors | No application errors required |
| Queue Backlog | Temporarily increases |
| Primary Bottleneck | Processing capacity |

### Important Conclusion

The integration is not broken.

The system is processing messages, but its configured capacity is too low for the incoming burst.

---

## 21. Root Cause Analysis

### Primary Root Cause

The consumer's processing capacity is constrained by:

- Long per-record processing duration.
- Small batch size.
- Low maximum concurrency.

### Five Whys

**Why 1 — Why did the SQS queue backlog increase?**

Messages arrived faster than Lambda could process them.

**Why 2 — Why was Lambda processing slow?**

The simulated application required two seconds per message.

**Why 3 — Why couldn't more invocations run simultaneously?**

The event source mapping limited maximum concurrency to two.

**Why 4 — Why wasn't the backlog caused by an AWS service outage?**

The queue and Lambda function remained operational, and processing continued.

**Why 5 — How can the incident be prevented?**

Capacity-test the workload, optimize expensive operations, configure safe batching and concurrency, and monitor backlog latency.

### Root Cause Diagram

```text
40 Messages Published
          |
          v
BatchSize = 1
          |
          v
MaximumConcurrency = 2
          |
          v
Processing Delay = 2 Seconds
          |
          v
Low Consumer Throughput
          |
          v
Queue Backlog
          |
          v
Delayed Message Processing
```

### Root Cause Classification

| Category | Finding |
|---|---|
| SQS Infrastructure | Healthy |
| Lambda Runtime | Healthy |
| Event Source Mapping | Enabled |
| IAM Permissions | Working |
| Application Errors | Not required |
| Processing Performance | Slow |
| Concurrency | Restricted |
| Root Cause | Insufficient consumer throughput |

---

## 22. Remediation — Optimize Processing Delay

### Objective

Reduce the simulated per-record processing time from two seconds to 0.1 seconds.

### Step 1 — Update Lambda Environment

```bash
aws lambda update-function-configuration \
  --function-name "$FUNCTION_NAME" \
  --environment \
    'Variables={PROCESSING_DELAY=0.1,PHASE=optimized}' \
  --region "$AWS_REGION" \
  > evidence/lambda-optimization-request.json
```

### Step 2 — Wait for Update

```bash
aws lambda wait function-updated-v2 \
  --function-name "$FUNCTION_NAME" \
  --region "$AWS_REGION"
```

### Step 3 — Verify Updated Configuration

```bash
aws lambda get-function-configuration \
  --function-name "$FUNCTION_NAME" \
  --query '{
    LastUpdateStatus:LastUpdateStatus,
    Environment:Environment.Variables
  }' \
  --region "$AWS_REGION" \
  > evidence/lambda-optimized-configuration.json
```

### Step 4 — Inspect

```bash
jq . evidence/lambda-optimized-configuration.json
```

Expected:

```text
PROCESSING_DELAY = 0.1

PHASE = optimized
```

### Production Interpretation

In this lab, we reduce an artificial sleep delay.

In production, comparable improvements could involve:

- Optimizing database queries.
- Reducing unnecessary API calls.
- Using connection reuse.
- Reducing serialization overhead.
- Improving algorithms.
- Optimizing dependency latency.
- Using efficient batch operations.

---

## 23. Remediation — Increase Batch Size and Concurrency

### Objective

Improve processing capacity through batching and safe parallelism.

### Step 1 — Update Event Source Mapping

```bash
aws lambda update-event-source-mapping \
  --uuid "$MAPPING_UUID" \
  --batch-size 5 \
  --scaling-config '{"MaximumConcurrency":5}' \
  --region "$AWS_REGION" \
  > evidence/mapping-optimization-request.json
```

### Step 2 — Wait for Enabled State

```bash
for attempt in {1..30}; do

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
  echo "Mapping update did not finish successfully."
  exit 1
}
```

### Step 3 — Save Updated Mapping

```bash
aws lambda get-event-source-mapping \
  --uuid "$MAPPING_UUID" \
  --query '{
    State:State,
    BatchSize:BatchSize,
    ScalingConfig:ScalingConfig
  }' \
  --region "$AWS_REGION" \
  > evidence/mapping-optimized.json
```

### Step 4 — Verify Configuration

```bash
jq -e '
  .State == "Enabled"
  and .BatchSize == 5
  and .ScalingConfig.MaximumConcurrency == 5
' evidence/mapping-optimized.json
```

Expected:

```text
true
```

### Remediation Summary

| Setting | Before | After |
|---|---|---|
| Processing Delay | 2 seconds | 0.1 seconds |
| Batch Size | 1 | 5 |
| Maximum Concurrency | 2 | 5 |
| Expected Throughput | Lower | Higher |

### Important Production Consideration

Increasing concurrency may overload databases or downstream APIs.

The correct concurrency setting depends on workload requirements, available capacity, and operational risk.

---

## 24. Verify Optimized Processing

### Step 1 — Record Start Time

```bash
export OPTIMIZED_START=$(date -u '+%Y-%m-%dT%H:%M:%SZ')

echo "$OPTIMIZED_START" \
  > evidence/optimized-start.txt
```

### Step 2 — Send 40 New Orders

```bash
./send-orders.sh optimized 40
```

### Step 3 — Verify Producer Sends

```bash
jq -s '
  {
    successful_entries:
      ([.[] | .Successful[]?] | length),
    failed_entries:
      ([.[] | .Failed[]?] | length)
  }
' evidence/optimized-send-*.json
```

Expected:

```json
{
  "successful_entries": 40,
  "failed_entries": 0
}
```

### Step 4 — Monitor Optimized Queue

```bash
./monitor-backlog.sh optimized
```

### Step 5 — Inspect Backlog Evidence

```bash
jq . evidence/optimized-backlog.jsonl
```

### Step 6 — Inspect Monitoring Duration

```bash
cat evidence/optimized-monitor-duration.txt
```

### Step 7 — Retrieve Lambda Logs

```bash
aws logs filter-log-events \
  --log-group-name "$LOG_GROUP" \
  --filter-pattern '"ORDER_PROCESSED"' \
  --region "$AWS_REGION" \
  > evidence/optimized-processing-logs.json
```

### Step 8 — Count Unique Optimized Orders

```bash
jq '
  [
    .events[]?.message
    | capture("optimized-ORD-(?<id>[0-9]+)")?
    | .id
  ]
  | unique
  | length
' evidence/optimized-processing-logs.json
```

Expected:

```text
40
```

### Step 9 — Save Verification

```bash
jq '
  [
    .events[]?.message
    | capture("optimized-ORD-(?<id>[0-9]+)")?
    | .id
  ]
  | unique
  | {
      processed_unique_orders: length,
      expected_orders: 40,
      all_processed: (length == 40)
    }
' evidence/optimized-processing-logs.json \
  > evidence/optimized-verification.json
```

### Step 10 — Validate

```bash
jq -e '.all_processed == true' \
  evidence/optimized-verification.json
```

Expected:

```text
true
```

If the logs are incomplete, investigate message state and repeat the log query before marking verification successful.

### Recovery Finding

The optimized configuration supports a higher potential processing rate than the original configuration.

Actual performance improvements must be established from the captured measurements.

---

## 25. Compare Performance and CloudWatch Metrics

### A. Generate Processing Comparison

The following command compares the time span between the first and last matching ORDER_PROCESSED log events for each phase.

```bash
jq -n \
  --slurpfile slow evidence/slow-processing-logs.json \
  --slurpfile fast evidence/optimized-processing-logs.json '
  def summary($events; $phase):
    [
      $events
      | .events[]?
      | select(.message | contains("ORDER_PROCESSED"))
      | select(.message | contains($phase + "-ORD-"))
      | .timestamp
    ] as $times
    | {
        order_phase: $phase,
        logged_events: ($times | length),
        processing_span_seconds:
          (if ($times | length) >= 2
           then (($times | max) - ($times | min)) / 1000
           else null end)
      };

  {
    slow: summary($slow[0]; "slow"),
    optimized: summary($fast[0]; "optimized")
  }
' > evidence/performance-comparison.json
```

Inspect:

```bash
jq . evidence/performance-comparison.json
```

### B. Performance Comparison

| Measurement | Slow | Optimized |
|---|---|---|
| Orders Submitted | 40 | 40 |
| Processing Delay | 2 seconds | 0.1 seconds |
| Batch Size | 1 | 5 |
| Maximum Concurrency | 2 | 5 |
| Unique Orders Expected | 40 | 40 |
| Processing Span | Measured | Measured |
| Queue Backlog | Monitored | Monitored |

### Measurement Limitation

The processing span is a rough comparison based on log event timestamps.

It does not represent exact end-to-end customer latency.

For production benchmarking, collect:

- Producer submission timestamps.
- Consumer completion timestamps.
- Throughput measurements.
- P50 latency.
- P95 latency.
- P99 latency.
- Lambda duration.
- Scaling behavior.
- Dependency latency.

### C. CloudWatch Metrics

Relevant metrics include:

| Service | Metric | Purpose |
|---|---|---|
| SQS | ApproximateNumberOfMessagesVisible | Available backlog |
| SQS | ApproximateNumberOfMessagesNotVisible | In-flight messages |
| SQS | ApproximateAgeOfOldestMessage | Message processing delay |
| Lambda | Duration | Invocation duration |
| Lambda | ConcurrentExecutions | Function concurrency |
| Lambda | Invocations | Invocation count |
| Lambda | Errors | Failed invocations |
| Lambda | Throttles | Throttling |

### Step 1 — Configure Monitoring Window

```bash
export START_TIME=$(date -u -d '60 minutes ago' \
  '+%Y-%m-%dT%H:%M:%SZ')

export END_TIME=$(date -u \
  '+%Y-%m-%dT%H:%M:%SZ')
```

### Step 2 — Retrieve SQS Backlog Metrics

```bash
aws cloudwatch get-metric-statistics \
  --namespace AWS/SQS \
  --metric-name ApproximateNumberOfMessagesVisible \
  --dimensions Name=QueueName,Value="$QUEUE_NAME" \
  --start-time "$START_TIME" \
  --end-time "$END_TIME" \
  --period 60 \
  --statistics Maximum \
  --region "$AWS_REGION" \
  > evidence/sqs-visible-metrics.json
```

### Step 3 — Retrieve Oldest Message Age

```bash
aws cloudwatch get-metric-statistics \
  --namespace AWS/SQS \
  --metric-name ApproximateAgeOfOldestMessage \
  --dimensions Name=QueueName,Value="$QUEUE_NAME" \
  --start-time "$START_TIME" \
  --end-time "$END_TIME" \
  --period 60 \
  --statistics Maximum \
  --region "$AWS_REGION" \
  > evidence/sqs-message-age.json
```

### Step 4 — Retrieve Lambda Duration

```bash
aws cloudwatch get-metric-statistics \
  --namespace AWS/Lambda \
  --metric-name Duration \
  --dimensions Name=FunctionName,Value="$FUNCTION_NAME" \
  --start-time "$START_TIME" \
  --end-time "$END_TIME" \
  --period 60 \
  --statistics Average Maximum \
  --region "$AWS_REGION" \
  > evidence/lambda-duration.json
```

### Step 5 — Retrieve Concurrency

```bash
aws cloudwatch get-metric-statistics \
  --namespace AWS/Lambda \
  --metric-name ConcurrentExecutions \
  --dimensions Name=FunctionName,Value="$FUNCTION_NAME" \
  --start-time "$START_TIME" \
  --end-time "$END_TIME" \
  --period 60 \
  --statistics Maximum \
  --region "$AWS_REGION" \
  > evidence/lambda-concurrency.json
```

### Step 6 — Retrieve Throttling

```bash
aws cloudwatch get-metric-statistics \
  --namespace AWS/Lambda \
  --metric-name Throttles \
  --dimensions Name=FunctionName,Value="$FUNCTION_NAME" \
  --start-time "$START_TIME" \
  --end-time "$END_TIME" \
  --period 60 \
  --statistics Sum \
  --region "$AWS_REGION" \
  > evidence/lambda-throttles.json
```

### Step 7 — Inspect Metrics

```bash
jq . evidence/sqs-visible-metrics.json

jq . evidence/sqs-message-age.json

jq . evidence/lambda-duration.json

jq . evidence/lambda-concurrency.json

jq . evidence/lambda-throttles.json
```

### Important Monitoring Detail

ApproximateAgeOfOldestMessage is a CloudWatch metric, not an SQS GetQueueAttributes attribute.

Use the AWS/SQS CloudWatch namespace to retrieve it.

CloudWatch data can appear with a delay. For this short lab, actual Lambda processing logs provide more direct verification of completed work.

---

## 26. Production Troubleshooting Decision Tree

```text
SQS Queue Backlog Increasing
             |
             v
Verify Source Queue
             |
             v
Verify Event Source Mapping
             |
       +-----+------+
       |            |
       v            v
    Disabled      Enabled
       |            |
       v            v
Enable Mapping  Inspect Lambda Errors
                    |
              +-----+------+
              |            |
              v            v
           Errors       No Errors
              |            |
              v            v
        Fix Application Check Duration
                           |
                           v
                     Check Concurrency
                           |
                           v
                       Check Batch
                           |
                           v
                     Profile Dependencies
                           |
                           v
                      Optimize Safely
                           |
                           v
                     Verify Queue Drains
```

### Common Production Scenarios

| Symptom | Possible Cause | Investigation |
|---|---|---|
| Backlog grows, no invocations | Mapping disabled | Check mapping state |
| Backlog grows, low concurrency | Processing limit | Inspect scaling configuration |
| Lambda duration high | Slow application | Profile code and dependencies |
| Lambda Errors increase | Processing failures | Inspect CloudWatch Logs |
| Lambda Throttles increase | Concurrency restrictions | Review limits |
| Messages repeatedly appear | Retry or visibility problems | Inspect receive counts |
| Valid records retried | Batch failure | Review partial batch responses |
| Queue age increases | Sustained capacity problem | Evaluate throughput |

### Production Recommendation

Investigate the cause before increasing concurrency.

A concurrency increase can make an overloaded database or external API even less reliable.

---

## 27. Cloud Security Engineering Considerations

### IAM Least Privilege

Restrict Lambda execution permissions to the intended SQS queue and necessary logging resources.

### Concurrency Protection

Higher Lambda concurrency may overload downstream dependencies.

Define safe processing limits.

### Message Idempotency

SQS Standard queues provide at-least-once delivery.

Consumers must protect important business operations from repeated processing.

### Input Validation

Validate message bodies before processing them.

### Dead-Letter Queues

Configure DLQs to isolate messages that repeatedly fail processing.

### Logging Security

Avoid logging sensitive credentials or customer information unnecessarily.

### Cost Protection

Monitor retries, queue backlogs, Lambda execution duration, and unexpected invocation increases.

### Observability

Use application-level and AWS metrics together.

### Security Principle

**Increasing consumer throughput is safe only when the application, downstream services, permissions, and duplicate-processing protections are designed for the additional load.**

---

## 28. Cost Management and Cleanup

### Cost Considerations

| Resource | Billing Consideration |
|---|---|
| SQS Standard Queue | Request usage |
| Lambda Function | Invocation and execution duration |
| CloudWatch Logs | Log ingestion and storage |
| CloudWatch Metrics | Applicable monitoring usage |
| IAM Role | No separate standard IAM charge |

### Cost Controls

- Use one temporary SQS queue.
- Use one Lambda function.
- Keep message counts bounded.
- Avoid repeated traffic generation.
- Do not create unnecessary compute resources.
- Delete resources after verification.

### Save Environment

```bash
cat > lab10-resources.env <<EOF
export AWS_REGION="$AWS_REGION"
export AWS_DEFAULT_REGION="$AWS_REGION"
export ACCOUNT_ID="$ACCOUNT_ID"
export QUEUE_NAME="$QUEUE_NAME"
export QUEUE_URL="$QUEUE_URL"
export QUEUE_ARN="$QUEUE_ARN"
export FUNCTION_NAME="$FUNCTION_NAME"
export FUNCTION_ARN="$FUNCTION_ARN"
export ROLE_NAME="$ROLE_NAME"
export ROLE_ARN="$ROLE_ARN"
export MAPPING_UUID="$MAPPING_UUID"
export LOG_GROUP="$LOG_GROUP"
export PROJECT_TAG="$PROJECT_TAG"
EOF

chmod 600 lab10-resources.env
```

Restore:

```bash
source lab10-resources.env
```

### Cleanup Step 1 — Verify Ownership Tags

```bash
aws sqs list-queue-tags \
  --queue-url "$QUEUE_URL" \
  --region "$AWS_REGION"

aws lambda list-tags \
  --resource "$FUNCTION_ARN" \
  --region "$AWS_REGION"

aws iam list-role-tags \
  --role-name "$ROLE_NAME"
```

Confirm all resources belong to Lab 10.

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
      echo "Mapping deleted."
      break
    fi

    echo "$RESULT"
    exit 1

  fi

  sleep 3

done
```

Confirm the mapping is absent before proceeding.

### Cleanup Step 4 — Delete Lambda Function

```bash
aws lambda delete-function \
  --function-name "$FUNCTION_NAME" \
  --region "$AWS_REGION"
```

### Cleanup Step 5 — Delete SQS Queue

```bash
aws sqs delete-queue \
  --queue-url "$QUEUE_URL" \
  --region "$AWS_REGION"
```

### Cleanup Step 6 — Detach IAM Policy

```bash
aws iam detach-role-policy \
  --role-name "$ROLE_NAME" \
  --policy-arn \
    arn:aws:iam::aws:policy/service-role/AWSLambdaSQSQueueExecutionRole
```

### Cleanup Step 7 — Delete IAM Role

```bash
aws iam delete-role \
  --role-name "$ROLE_NAME"
```

### Cleanup Step 8 — Verify Log Group

```bash
aws logs describe-log-groups \
  --log-group-name-prefix "$LOG_GROUP" \
  --region "$AWS_REGION"
```

After verifying the exact log group:

```bash
aws logs delete-log-group \
  --log-group-name "$LOG_GROUP" \
  --region "$AWS_REGION"
```

### Cleanup Step 9 — Verify Deletion

```bash
aws sqs get-queue-url \
  --queue-name "$QUEUE_NAME" \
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
| SQS Queue | Deleted |
| Lambda Function | Deleted |
| Event Source Mapping | Deleted |
| IAM Execution Role | Deleted |
| Managed Policy Attachment | Detached |
| CloudWatch Log Group | Deleted |
| Existing AWS Resources | Unchanged |
| Source Code | Retained |
| Evidence | Retained locally |

---

## 29. Incident Report and Interview Preparation

### Incident Report

| Field | Value |
|---|---|
| Incident ID | INC-SQS-010 |
| AWS Services | SQS, Lambda |
| Region | us-east-1 |
| Queue | sqs-lab10-orders |
| Function | sqs-lab10-order-processor |
| Fault Type | Consumer throughput bottleneck |
| Slow Workload | 40 orders |
| Initial Batch Size | 1 |
| Initial Maximum Concurrency | 2 |
| Initial Processing Delay | 2 seconds |
| Root Cause | Constrained processing capacity |
| Optimized Batch Size | 5 |
| Optimized Maximum Concurrency | 5 |
| Optimized Processing Delay | 0.1 seconds |
| Recovery Workload | 40 orders |
| Verification | Processing logs and metrics |
| Status | Resolved upon successful verification |

### Simulated Incident Timeline

| Stage | Activity |
|---|---|
| Preparation | Created queue and IAM role |
| Deployment | Created slow Lambda consumer |
| Integration | Configured constrained event source mapping |
| Fault Injection | Published 40 orders |
| Detection | Queue backlog developed |
| Investigation | Checked duration, batch size, concurrency |
| Root Cause | Insufficient consumer throughput |
| Remediation | Reduced processing delay |
| Scaling Update | Increased batch size and concurrency |
| Recovery Test | Published 40 new orders |
| Verification | Checked unique processed orders |
| Monitoring | Reviewed CloudWatch |
| Closure | Deleted temporary resources |

The timeline represents the simulated lab sequence rather than actual incident timestamps.

### Interview Questions and Answers

**Q1. What causes an Amazon SQS backlog?**

A backlog develops when messages arrive faster than consumers can process them or when processing is unavailable.

**Q2. Can Lambda be healthy while SQS backlog grows?**

Yes. Slow processing or restricted concurrency can cause a backlog without any application errors.

**Q3. What is MaximumConcurrency?**

An event source mapping setting limiting concurrent Lambda invocations for a particular SQS source.

**Q4. What is the difference between MaximumConcurrency and reserved concurrency?**

MaximumConcurrency controls one event source mapping. Reserved concurrency limits and reserves concurrency at the function level.

**Q5. How does batch size affect throughput?**

Larger batches can reduce invocation overhead and improve throughput, depending on processing behavior.

**Q6. Why shouldn't batch size always be increased?**

Larger batches can increase invocation duration and failure-handling complexity.

**Q7. What does ApproximateNumberOfMessagesVisible represent?**

The approximate number of available messages.

**Q8. What does ApproximateNumberOfMessagesNotVisible represent?**

The approximate number of in-flight messages.

**Q9. What is ApproximateAgeOfOldestMessage?**

A CloudWatch metric describing the age of the oldest eligible message according to SQS metric semantics.

**Q10. Why is Lambda Duration useful?**

It helps identify long-running function invocations.

**Q11. Why is Lambda ConcurrentExecutions useful?**

It shows actual function concurrency, helping identify scaling behavior.

**Q12. What does Lambda Throttles indicate?**

Invocation attempts that were throttled.

**Q13. How can higher concurrency create new problems?**

It can overload databases, downstream APIs, and other dependencies.

**Q14. Why use SendMessageBatch?**

It allows multiple SQS messages to be sent in one request, reducing API overhead.

**Q15. Why inspect the Failed array after SendMessageBatch?**

Individual entries can fail even when the API request itself succeeds.

**Q16. Why is idempotency important?**

Repeated SQS deliveries must not create duplicate business effects.

**Q17. Can one invalid message affect a batch?**

Yes. Without appropriate partial batch failure handling, a failed batch can cause successful records to be retried.

**Q18. What would you investigate first when SQS backlog increases?**

Queue state, event source mapping, Lambda errors, processing duration, concurrency, and message arrival rate.

**Q19. How do you verify that optimization worked?**

Compare completed business operations, processing duration, queue state, and CloudWatch metrics.

**Q20. How would you explain this lab in an interview?**

I built a production-style Amazon SQS and AWS Lambda integration using AWS CLI, Python, IAM, and CloudWatch.

I configured a Lambda consumer to simulate a two-second processing delay per message.

I also restricted the SQS event source mapping to batch size one and maximum concurrency two.

I then published 40 simulated order messages and monitored the resulting queue backlog.

I investigated the event source mapping, Lambda duration, processing logs, and concurrency configuration.

I identified low consumer throughput as the root cause.

Next, I reduced the simulated processing delay to 0.1 seconds, increased batch size to five, and increased maximum concurrency to five.

I sent another 40 messages and verified their processing using structured Lambda logs.

Finally, I compared the processing evidence, reviewed CloudWatch metrics, evaluated security and scaling considerations, and cleaned up the AWS resources.

This lab demonstrated practical queue backlog investigation, Lambda concurrency tuning, batching, throughput optimization, and production-style incident remediation.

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
│   └── investigate-poison.sh
│
└── 10-queue-backlog-processing-delay/
    ├── README.md
    ├── lambda_function.py
    ├── trust-policy.json
    ├── send-orders.sh
    ├── monitor-backlog.sh
    ├── .gitignore
    ├── lambda_function.zip
    ├── lab10-resources.env
    │
    └── evidence/
        ├── queue-baseline.json
        ├── lambda-slow-configuration.json
        ├── mapping-created.json
        ├── mapping-slow-configuration.json
        ├── slow-start.txt
        ├── slow-batch-*.json
        ├── slow-send-*.json
        ├── slow-initial-backlog.json
        ├── slow-backlog.jsonl
        ├── slow-monitor-duration.txt
        ├── slow-processing-logs.json
        ├── slow-verification.json
        ├── slow-lambda-errors.json
        ├── lambda-optimization-request.json
        ├── lambda-optimized-configuration.json
        ├── mapping-optimization-request.json
        ├── mapping-optimized.json
        ├── optimized-start.txt
        ├── optimized-batch-*.json
        ├── optimized-send-*.json
        ├── optimized-backlog.jsonl
        ├── optimized-monitor-duration.txt
        ├── optimized-processing-logs.json
        ├── optimized-verification.json
        ├── performance-comparison.json
        ├── sqs-visible-metrics.json
        ├── sqs-message-age.json
        ├── lambda-duration.json
        ├── lambda-concurrency.json
        └── lambda-throttles.json
```

### Recommended Public GitHub Structure

```text
10-queue-backlog-processing-delay/
├── README.md
├── lambda_function.py
├── trust-policy.json
├── send-orders.sh
├── monitor-backlog.sh
└── .gitignore
```

### Recommended `.gitignore`

```gitignore
# Evidence
evidence/

# Local AWS configuration
lab10-resources.env

# Lambda packages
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

### Lessons Learned

This lab demonstrates that message-processing failures are not always caused by broken infrastructure or application exceptions.

We created an SQS queue, Lambda function, execution role, and event source mapping.

We deliberately configured a slow consumer with low concurrency and batch size one.

We then generated a controlled workload of 40 messages.

The resulting queue backlog demonstrated how insufficient consumer throughput can delay application processing.

We investigated the source queue, Lambda configuration, processing logs, and CloudWatch metrics.

The root cause was the combination of long processing duration and constrained concurrency.

We remediated the simulated bottleneck by reducing processing delay and increasing batching and concurrency.

We then submitted another 40 messages and verified their processing.

Finally, we compared the evidence, reviewed production reliability and security considerations, and deleted all temporary AWS resources.

### Skills Demonstrated

- Amazon SQS.
- AWS Lambda.
- Event source mappings.
- MaximumConcurrency.
- BatchSize.
- Lambda Duration.
- Lambda ConcurrentExecutions.
- Lambda Throttles.
- SQS message backlog.
- ApproximateNumberOfMessagesVisible.
- ApproximateNumberOfMessagesNotVisible.
- ApproximateAgeOfOldestMessage.
- AWS CLI v2.
- Linux Bash.
- Python 3.12.
- jq.
- SendMessageBatch.
- Batch response validation.
- Traffic generation.
- Performance troubleshooting.
- Throughput optimization.
- CloudWatch Logs.
- CloudWatch Metrics.
- IAM least privilege.
- Root cause analysis.
- Capacity planning.
- Production incident remediation.
- AWS resource cleanup.

### Final Outcome

| Item | Expected Result |
|---|---|
| Incident ID | INC-SQS-010 |
| Scenario | Queue Backlog Processing Delay |
| AWS Region | us-east-1 |
| Queue | sqs-lab10-orders |
| Lambda Function | sqs-lab10-order-processor |
| Runtime | Python 3.12 |
| Slow Workload | 40 orders |
| Slow Processing Delay | 2 seconds |
| Slow Batch Size | 1 |
| Slow Maximum Concurrency | 2 |
| Root Cause | Constrained consumer throughput |
| Optimized Workload | 40 orders |
| Optimized Processing Delay | 0.1 seconds |
| Optimized Batch Size | 5 |
| Optimized Maximum Concurrency | 5 |
| Recovery Verification | 40 unique optimized orders processed |
| Performance Comparison | Captured |
| CloudWatch | Investigated |
| Security | Reviewed |
| Cleanup | All lab resources deleted |
| Incident Status | Resolved upon successful verification |

**Key Takeaway:** Production SQS backlog troubleshooting requires investigating application processing time, event source mapping concurrency, batch size, error rates, and message arrival rates together. Increasing processing capacity should be based on evidence and the safe limits of downstream systems.

---

## Official AWS Documentation

- [AWS Lambda with Amazon SQS](https://docs.aws.amazon.com/lambda/latest/dg/with-sqs.html)
- [SQS Event Source Mapping Configuration](https://docs.aws.amazon.com/lambda/latest/dg/services-sqs-configure.html)
- [Lambda SQS Scaling and Maximum Concurrency](https://docs.aws.amazon.com/lambda/latest/dg/services-sqs-scaling.html)
- [Lambda Event Source Mapping Troubleshooting](https://docs.aws.amazon.com/lambda/latest/dg/troubleshooting-event-source-mapping.html)
- [Lambda SQS Error Handling](https://docs.aws.amazon.com/lambda/latest/dg/services-sqs-errorhandling.html)
- [Amazon SQS CloudWatch Metrics](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-available-cloudwatch-metrics.html)
- [AWS CLI — SendMessageBatch](https://docs.aws.amazon.com/cli/latest/reference/sqs/send-message-batch.html)
- [AWS CLI — GetQueueAttributes](https://docs.aws.amazon.com/cli/latest/reference/sqs/get-queue-attributes.html)
- [AWS CLI — UpdateEventSourceMapping](https://docs.aws.amazon.com/cli/latest/reference/lambda/update-event-source-mapping.html)
- [AWS Lambda Pricing](https://aws.amazon.com/lambda/pricing/)
- [Amazon SQS Pricing](https://aws.amazon.com/sqs/pricing/)