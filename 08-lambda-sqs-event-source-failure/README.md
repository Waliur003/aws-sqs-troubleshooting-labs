# Lab 08 — AWS Lambda–Amazon SQS Event Source Mapping Failure

**Production-Style AWS Cloud Engineering & Cloud Security Engineering Troubleshooting**

## Overview

This lab demonstrates how to investigate and remediate an Amazon SQS queue that successfully receives messages but fails to trigger its AWS Lambda consumer.

Amazon SQS and AWS Lambda are commonly integrated to build asynchronous, event-driven applications.

In this architecture, Amazon SQS stores incoming messages while AWS Lambda processes them through an event source mapping.

The Lambda service polls the queue, invokes the configured function, and manages successful message acknowledgment.

However, a healthy SQS queue and an active Lambda function do not necessarily mean the integration is working.

If the event source mapping is disabled, Lambda stops polling the queue through that mapping.

Messages may accumulate even though producers continue sending successfully.

In this lab, we build a complete SQS-to-Lambda integration using AWS CLI, Python, IAM, and CloudWatch.

We then intentionally disable the Lambda event source mapping, reproduce an order-processing failure, investigate the integration, identify the root cause, restore the mapping, and verify successful processing.

Finally, we review additional production failure scenarios, security implications, CloudWatch monitoring, cost considerations, and cleanup procedures.

### Troubleshooting Workflow

```text
Prepare WSL2 Ubuntu
        |
        v
Verify AWS Identity
        |
        v
Create SQS Standard Queue
        |
        v
Create Lambda IAM Execution Role
        |
        v
Attach SQS Execution Permissions
        |
        v
Create Python Lambda Function
        |
        v
Create Event Source Mapping
        |
        v
Verify Mapping Enabled
        |
        v
Send ORD-8001
        |
        v
Verify Healthy Lambda Processing
        |
        v
Fault Injection
        |
        v
Disable Event Source Mapping
        |
        v
Send ORD-8002
        |
        v
Queue Receives Message
        |
        v
Lambda Does Not Process Message
        |
        v
Inspect Mapping State
        |
        v
Identify Root Cause
        |
        v
Re-enable Mapping
        |
        v
Verify ORD-8002 Processing
        |
        v
Send ORD-8003
        |
        v
Verify Complete Recovery
        |
        v
CloudWatch Investigation
        |
        v
Security and Cost Review
        |
        v
Cleanup AWS Resources
```

---

## 01. Incident Metadata

| Item | Configuration |
|---|---|
| Incident ID | INC-SQS-008 |
| Lab Name | Lambda–SQS Event Source Failure |
| Difficulty | Intermediate–Advanced |
| Primary AWS Services | Amazon SQS, AWS Lambda |
| Supporting Services | IAM, CloudWatch Logs, CloudWatch Metrics |
| AWS Region | `us-east-1` |
| Operating System | WSL2 Ubuntu |
| Tools | AWS CLI v2, Bash, Python 3.12, jq, zip |
| SQS Queue | `sqs-lab08-orders` |
| Lambda Function | `sqs-lab08-order-processor` |
| IAM Role | `sqs-lab08-lambda-role` |
| Lambda Runtime | Python 3.12 |
| Lambda Timeout | 10 seconds |
| Lambda Memory | 128 MB |
| SQS Visibility Timeout | 60 seconds |
| Event Source Batch Size | 1 |
| Fault Injection | Disabled event source mapping |
| Primary Symptom | SQS messages not processed by Lambda |
| Baseline Message | ORD-8001 |
| Fault Message | ORD-8002 |
| Final Verification Message | ORD-8003 |
| Root Cause | Event source mapping disabled |
| Remediation | Re-enable event source mapping |
| Verification | CloudWatch processing logs and queue state |
| Project Tag | SQS-Troubleshooting-Lab08 |
| Cleanup | SQS, Lambda, mapping, IAM role, log group |

### Learning Objectives

- Understand asynchronous SQS-to-Lambda integration.
- Understand event source mappings.
- Create an SQS queue using AWS CLI.
- Create a Lambda IAM execution role.
- Configure Lambda to poll SQS.
- Deploy a Python Lambda consumer.
- Establish a healthy message-processing baseline.
- Disable an event source mapping.
- Reproduce stalled message processing.
- Investigate mapping states.
- Understand Lambda execution role permissions.
- Investigate SQS backlog.
- Use CloudWatch Logs for troubleshooting.
- Restore event source mapping functionality.
- Verify queue processing recovery.
- Understand Lambda retries.
- Understand visibility timeout configuration.
- Investigate Lambda errors and throttling.
- Understand partial batch responses.
- Apply least-privilege security.
- Perform root cause analysis.
- Clean up AWS resources.

---

## 02. Production Incident Scenario

### Business Context

An e-commerce company uses Amazon SQS to decouple customer order submission from background order processing.

When a customer submits an order:

1. The application creates an order message.
2. The producer sends the message to Amazon SQS.
3. Lambda polls SQS through an event source mapping.
4. Lambda processes the order.
5. The application records the processing result.
6. Lambda manages deletion of successfully processed messages.

### Normal Processing

```text
Customer Application
         |
         v
Order Producer
         |
         v
Amazon SQS
         |
         v
Event Source Mapping
         |
         v
AWS Lambda
         |
         v
Process Order
         |
         v
CloudWatch Logs
         |
         v
Message Acknowledged
```

### Production Failure

During a deployment, an operator disables the event source mapping.

The queue continues receiving messages.

The Lambda function remains in the Active state.

However, the connection between SQS and Lambda no longer polls and invokes the function.

### Production Symptoms

- SendMessage succeeds.
- SQS queue exists.
- Lambda function is Active.
- Messages accumulate in the source queue.
- Lambda processing logs stop appearing.
- Lambda invocations stop through the disabled mapping.
- Event source mapping state is Disabled.
- Business workflows experience delays.

### Potential Business Impact

- Delayed customer order processing.
- Background processing outage.
- Increasing SQS backlog.
- Delayed inventory updates.
- Incomplete asynchronous workflows.
- Increased message age.
- Potential message expiration if not restored.
- Increased operational investigation effort.

### Incident Objective

Identify why Lambda is not processing SQS messages and restore the integration without changing unrelated production infrastructure.

---

## 03. AWS Architecture

### Healthy Architecture

```text
                   Order Producer
                         |
                         v
                    SendMessage
                         |
                         v
                  Amazon SQS Queue
                         |
                         v
                Event Source Mapping
                    State: Enabled
                         |
                         v
                     AWS Lambda
                         |
                         v
                  Process Message
                         |
                         v
                  CloudWatch Logs
                         |
                         v
                 Successful Processing
                         |
                         v
                 Message Deleted by
                   Lambda Service
```

### Broken Architecture

```text
                   Order Producer
                         |
                         v
                    SendMessage
                         |
                         v
                  Amazon SQS Queue
                         |
                         v
                 Messages Accumulate
                         |
                         X
                Event Source Mapping
                    State: Disabled
                         |
                         X
                     AWS Lambda
                         |
                         v
                  No Invocation
```

### Recovered Architecture

```text
                  Amazon SQS Queue
                         |
                         v
                  ORD-8002 Pending
                         |
                         v
                Event Source Mapping
                    State: Enabled
                         |
                         v
                    AWS Lambda
                         |
                         v
                 ORDER_PROCESSED
                         |
                         v
                  CloudWatch Logs
                         |
                         v
                  Queue Backlog
                     Decreases
```

### AWS Components

| Component | Purpose |
|---|---|
| Amazon SQS | Stores order messages |
| AWS Lambda | Executes message-processing code |
| Event Source Mapping | Connects SQS polling to Lambda |
| IAM Execution Role | Grants Lambda necessary permissions |
| AWSLambdaSQSQueueExecutionRole | AWS managed SQS execution permissions |
| CloudWatch Logs | Stores Lambda application logs |
| CloudWatch Metrics | Monitors Lambda and SQS activity |
| AWS STS | Verifies AWS identity |
| AWS CLI | Creates and troubleshoots resources |
| Python | Implements the consumer |
| Bash | Automates operational commands |
| jq | Parses JSON responses |

---

## 04. Understanding Lambda Event Source Mappings

An event source mapping connects a supported event source to an AWS Lambda function.

For Amazon SQS, the Lambda service uses the mapping to poll messages and invoke the configured function.

### Processing Lifecycle

```text
SQS Queue
    |
    v
Lambda Polling
    |
    v
Receive Messages
    |
    v
Invoke Lambda
    |
    v
Process Batch
    |
    +-------------------+
    |                   |
    v                   v
 Success              Failure
    |                   |
    v                   v
 Delete Messages    Messages Become
                    Eligible for Retry
```

### Important Properties

| Property | Description |
|---|---|
| UUID | Unique mapping identifier |
| EventSourceArn | ARN of the connected SQS queue |
| FunctionArn | Destination Lambda function |
| State | Current mapping state |
| BatchSize | Maximum records per batch |
| LastProcessingResult | Recent processing information |
| StateTransitionReason | Why the mapping changed state |

### Mapping States

Common states include:

```text
Creating
Enabling
Enabled
Disabling
Disabled
Updating
Deleting
Failed
```

The state should be investigated whenever an SQS-triggered Lambda function stops processing messages.

### Critical Lesson

A Lambda function can remain Active while its event source mapping is Disabled.

These are separate operational states.

---

## 05. Understanding SQS Message Acknowledgment

With an SQS event source mapping, the Lambda service handles queue polling and successful message deletion.

### Successful Processing

```text
SQS Message
     |
     v
Lambda Receives Batch
     |
     v
Function Returns Success
     |
     v
Lambda Deletes Messages
```

### Failed Processing

```text
SQS Message
     |
     v
Lambda Receives Batch
     |
     v
Function Throws Error
     |
     v
Message Not Successfully Acknowledged
     |
     v
Visibility Timeout Expires
     |
     v
Message Eligible for Retry
```

### Important Production Behavior

Lambda can receive a message more than once.

Therefore, consumers should implement idempotency.

The application code normally does not call DeleteMessage when processing messages through a standard SQS event source mapping.

---

## 06. Understanding Visibility Timeout

Visibility timeout determines how long a received message remains temporarily hidden.

The lab uses:

```text
Lambda Timeout = 10 seconds

SQS Visibility Timeout = 60 seconds
```

### Why 60 Seconds?

AWS recommends setting the SQS visibility timeout to at least six times the Lambda function timeout for standard SQS-to-Lambda processing, allowing additional time for throttling and retry behavior.

### Incorrect Configuration Example

```text
Lambda Timeout = 30 seconds
SQS Visibility Timeout = 5 seconds
```

This configuration could make messages eligible for another receive before processing completes.

### Production Considerations

- Match visibility timeout to processing duration.
- Account for potential throttling.
- Configure retry handling.
- Use dead-letter queues for repeated failures.
- Ensure consumers are idempotent.

---

## 07. Understanding Lambda Execution Role Permissions

Lambda needs an execution role to access AWS services.

For SQS integrations, the role needs permissions to poll the queue and delete successfully processed messages.

### Relevant Permissions

```text
sqs:ReceiveMessage

sqs:DeleteMessage

sqs:GetQueueAttributes
```

It also needs appropriate CloudWatch Logs permissions.

### AWS Managed Policy

For this lab, we use:

```text
AWSLambdaSQSQueueExecutionRole
```

This managed policy provides the permissions necessary for common SQS polling and CloudWatch logging.

### Production Recommendation

For production deployments, prefer least-privilege policies scoped to the relevant queues and logging resources.

If using a customer-managed KMS key, additional permissions such as `kms:Decrypt` may be necessary.

---

## 08. Prerequisites and Safety

### Required Tools

- WSL2 Ubuntu.
- AWS CLI v2.
- Python 3.
- jq.
- zip.
- AWS credentials.
- Permissions to create the dedicated lab resources.

### Relevant IAM Actions

```text
sts:GetCallerIdentity

sqs:CreateQueue
sqs:GetQueueUrl
sqs:GetQueueAttributes
sqs:ListQueueTags
sqs:SendMessage
sqs:DeleteQueue

lambda:CreateFunction
lambda:GetFunction
lambda:GetFunctionConfiguration
lambda:DeleteFunction
lambda:CreateEventSourceMapping
lambda:GetEventSourceMapping
lambda:UpdateEventSourceMapping
lambda:DeleteEventSourceMapping
lambda:ListEventSourceMappings
lambda:ListTags

iam:CreateRole
iam:GetRole
iam:PassRole
iam:AttachRolePolicy
iam:ListAttachedRolePolicies
iam:DetachRolePolicy
iam:ListRoleTags
iam:DeleteRole

logs:DescribeLogGroups
logs:FilterLogEvents
logs:DeleteLogGroup

cloudwatch:GetMetricStatistics
```

These are relevant IAM actions, not a complete permissions policy.

### Safety Requirements

- Use only dedicated Lab 08 resources.
- Do not modify production Lambda triggers.
- Verify AWS account and Region.
- Do not modify existing IAM roles.
- Use fabricated order data.
- Keep Lambda invocations limited.
- Save evidence locally.
- Verify ownership tags before deletion.
- Delete temporary resources after verification.

### Project Tag

```text
Project = SQS-Troubleshooting-Lab08
```

---

## 09. Prepare WSL2 Ubuntu

### Step 1 — Create Lab Directory

```bash
cd ~/aws-sqs-troubleshooting-labs

mkdir -p 08-lambda-sqs-event-source-failure

cd 08-lambda-sqs-event-source-failure

mkdir -p evidence
```

### Step 2 — Verify Tools

```bash
aws --version

python3 --version

jq --version

zip -v | head -n 2
```

### Step 3 — Install Missing Tools

```bash
sudo apt update

sudo apt install -y jq zip python3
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

export QUEUE_NAME="sqs-lab08-orders"

export FUNCTION_NAME="sqs-lab08-order-processor"

export ROLE_NAME="sqs-lab08-lambda-role"

export PROJECT_TAG="SQS-Troubleshooting-Lab08"

export ROLE_ARN="arn:aws:iam::${ACCOUNT_ID}:role/${ROLE_NAME}"

export QUEUE_ARN="arn:aws:sqs:${AWS_REGION}:${ACCOUNT_ID}:${QUEUE_NAME}"

export LOG_GROUP="/aws/lambda/${FUNCTION_NAME}"
```

### Step 6 — Verify Configuration

```bash
echo "$ACCOUNT_ID"
echo "$AWS_REGION"
echo "$QUEUE_NAME"
echo "$FUNCTION_NAME"
echo "$ROLE_ARN"
```

### Step 7 — Create `.gitignore`

```bash
cat > .gitignore <<'EOF'
evidence/
lab08-resources.env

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

## 10. Verify AWS Identity and Existing Resources

### Step 1 — Verify Caller

```bash
aws sts get-caller-identity \
  --output json
```

### Step 2 — Check SQS Queue

```bash
aws sqs get-queue-url \
  --queue-name "$QUEUE_NAME" \
  --region "$AWS_REGION"
```

Expected for a new lab:

```text
QueueDoesNotExist
```

### Step 3 — Check Lambda Function

```bash
aws lambda get-function \
  --function-name "$FUNCTION_NAME" \
  --region "$AWS_REGION"
```

Expected:

```text
ResourceNotFoundException
```

### Step 4 — Check IAM Role

```bash
aws iam get-role \
  --role-name "$ROLE_NAME"
```

Expected:

```text
NoSuchEntity
```

If a resource already exists, confirm that it belongs to a previously created disposable Lab 08 environment before changing it.

---

## 11. Create Amazon SQS Source Queue

### Step 1 — Create Queue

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
https://sqs.us-east-1.amazonaws.com/ACCOUNT_ID/sqs-lab08-orders
```

### Step 4 — Inspect Queue Attributes

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names \
    QueueArn \
    VisibilityTimeout \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesNotVisible \
  --region "$AWS_REGION"
```

### Step 5 — Save Baseline

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names All \
  --region "$AWS_REGION" \
  > evidence/queue-baseline.json
```

### Expected Configuration

| Attribute | Expected |
|---|---|
| Queue Type | Standard |
| VisibilityTimeout | 60 |
| ReceiveMessageWaitTimeSeconds | 10 |
| Queue Name | sqs-lab08-orders |

---

## 12. Create the Lambda IAM Execution Role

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

### Step 3 — Attach AWS Managed Policy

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

### Step 5 — Verify Attached Policies

```bash
aws iam list-attached-role-policies \
  --role-name "$ROLE_NAME"
```

Expected:

```text
AWSLambdaSQSQueueExecutionRole
```

### Step 6 — Save Evidence

```bash
aws iam get-role \
  --role-name "$ROLE_NAME" \
  > evidence/lambda-role.json
```

### Important Note

IAM changes can take time to propagate.

If Lambda creation initially reports that the execution role cannot be assumed, verify the trust policy and allow IAM propagation before retrying.

---

## 13. Create the Python Lambda Consumer

### Application Objective

Create a function that reads SQS event records and writes structured order-processing logs.

### Step 1 — Create `lambda_function.py`

```python
import json
import logging

logger = logging.getLogger()
logger.setLevel(logging.INFO)


def lambda_handler(event, context):
    records = event.get("Records", [])

    for record in records:
        body = json.loads(record["body"])

        order_id = body["order_id"]

        logger.info(
            json.dumps(
                {
                    "event": "ORDER_PROCESSED",
                    "order_id": order_id,
                    "message_id": record["messageId"],
                    "aws_request_id": context.aws_request_id,
                }
            )
        )

    return {
        "statusCode": 200,
        "processed_count": len(records),
    }
```

### Step 2 — Verify Python Syntax

```bash
python3 -m py_compile lambda_function.py
```

### Step 3 — Package Function

```bash
zip lambda_function.zip lambda_function.py
```

### Step 4 — Create Lambda Function

```bash
aws lambda create-function \
  --function-name "$FUNCTION_NAME" \
  --runtime python3.12 \
  --handler lambda_function.lambda_handler \
  --role "$ROLE_ARN" \
  --zip-file fileb://lambda_function.zip \
  --timeout 10 \
  --memory-size 128 \
  --tags "Project=$PROJECT_TAG" \
  --region "$AWS_REGION"
```

### Step 5 — Wait for Lambda Activation

```bash
aws lambda wait function-active-v2 \
  --function-name "$FUNCTION_NAME" \
  --region "$AWS_REGION"
```

### Step 6 — Verify Configuration

```bash
aws lambda get-function-configuration \
  --function-name "$FUNCTION_NAME" \
  --query '{
    FunctionName:FunctionName,
    Runtime:Runtime,
    State:State,
    Timeout:Timeout,
    Role:Role
  }' \
  --region "$AWS_REGION"
```

### Step 7 — Save Evidence

```bash
aws lambda get-function-configuration \
  --function-name "$FUNCTION_NAME" \
  --region "$AWS_REGION" \
  > evidence/lambda-baseline.json
```

### Application Behavior

| Operation | Behavior |
|---|---|
| Receive event batch | Lambda handler runs |
| Parse message body | JSON decoded |
| Extract order ID | Reads order_id |
| Record processing result | Writes ORDER_PROCESSED log |
| Return success | Lambda event source mapping can acknowledge batch |

### Important Limitation

The function logs simulated processing success.

It does not update a production database or perform real order fulfillment.

---

## 14. Create the SQS Event Source Mapping

### Step 1 — Create Mapping

```bash
aws lambda create-event-source-mapping \
  --function-name "$FUNCTION_NAME" \
  --event-source-arn "$QUEUE_ARN" \
  --batch-size 1 \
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

  echo "Attempt $attempt: $STATE"

  [[ "$STATE" == "Enabled" ]] && break

  [[ "$STATE" == "Failed" ]] && break

  sleep 3

done

test "$STATE" = "Enabled" || {
  echo "Mapping did not become Enabled."
  exit 1
}
```

### Step 5 — Save Healthy Mapping Evidence

```bash
aws lambda get-event-source-mapping \
  --uuid "$MAPPING_UUID" \
  --region "$AWS_REGION" \
  > evidence/mapping-healthy.json
```

### Expected Configuration

| Attribute | Expected |
|---|---|
| Function | sqs-lab08-order-processor |
| Event Source | sqs-lab08-orders |
| BatchSize | 1 |
| State | Enabled |

---

## 15. Establish Healthy Processing Baseline

### Step 1 — Send ORD-8001

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-8001","status":"PENDING"}' \
  --region "$AWS_REGION" \
  > evidence/baseline-send.json
```

### Step 2 — Verify SendMessage

```bash
jq . evidence/baseline-send.json
```

Expected: MessageId and MD5OfMessageBody.

### Step 3 — Check CloudWatch Logs

```bash
aws logs filter-log-events \
  --log-group-name "$LOG_GROUP" \
  --filter-pattern '"ORD-8001"' \
  --region "$AWS_REGION" \
  > evidence/baseline-logs.json
```

CloudWatch log creation and delivery may not be immediate.

If the log group does not exist yet, allow processing to occur and retry the log query.

### Step 4 — Verify Processing Event

```bash
jq -e '
  [.events[]?.message
   | select(contains("ORD-8001"))]
  | length > 0
' evidence/baseline-logs.json
```

Expected after processing and log delivery:

```text
true
```

### Step 5 — Inspect SQS State

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesNotVisible \
  --region "$AWS_REGION"
```

Expected after processing:

```text
Visible Messages ≈ 0

In-Flight Messages ≈ 0
```

### Baseline Finding

Lambda processes ORD-8001 through the enabled event source mapping.

The integration is healthy before fault injection.

---

## 16. Fault Injection — Disable Event Source Mapping

### Production Fault

A deployment or operator disables the Lambda event source mapping.

The function remains active, but Lambda no longer polls the queue through this mapping.

### Step 1 — Disable Mapping

```bash
aws lambda update-event-source-mapping \
  --uuid "$MAPPING_UUID" \
  --no-enabled \
  --region "$AWS_REGION" \
  > evidence/mapping-disable-request.json
```

### Step 2 — Inspect Mapping State

```bash
aws lambda get-event-source-mapping \
  --uuid "$MAPPING_UUID" \
  --query '{
    UUID:UUID,
    State:State,
    StateTransitionReason:StateTransitionReason,
    LastProcessingResult:LastProcessingResult
  }' \
  --region "$AWS_REGION"
```

The mapping may initially show:

```text
Disabling
```

### Step 3 — Wait for Disabled State

```bash
for attempt in {1..20}; do

  STATE=$(aws lambda get-event-source-mapping \
    --uuid "$MAPPING_UUID" \
    --query State \
    --output text \
    --region "$AWS_REGION")

  echo "Attempt $attempt: $STATE"

  [[ "$STATE" == "Disabled" ]] && break

  sleep 3

done

test "$STATE" = "Disabled" || {
  echo "Mapping did not become Disabled."
  exit 1
}
```

### Step 4 — Save Fault Evidence

```bash
aws lambda get-event-source-mapping \
  --uuid "$MAPPING_UUID" \
  --region "$AWS_REGION" \
  > evidence/mapping-disabled.json
```

### Fault Architecture

```text
Amazon SQS
     |
     v
Message Available
     |
     X
Event Source Mapping Disabled
     |
     X
AWS Lambda
```

### Fault Finding

The event source mapping is disabled while the queue and function remain available.

---

## 17. Reproduce Messages Not Being Processed

### Step 1 — Send ORD-8002

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-8002","status":"PENDING"}' \
  --region "$AWS_REGION" \
  > evidence/fault-send.json
```

### Step 2 — Verify SendMessage

```bash
jq -e '.MessageId != null' \
  evidence/fault-send.json
```

Expected:

```text
true
```

### Step 3 — Inspect Queue State

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesNotVisible \
  --region "$AWS_REGION" \
  > evidence/fault-queue-attributes.json
```

### Step 4 — Inspect Attributes

```bash
jq . evidence/fault-queue-attributes.json
```

Expected conceptual state:

```text
Visible Messages ≈ 1

In-Flight Messages ≈ 0
```

SQS counters are approximate and may not update immediately.

### Step 5 — Inspect Mapping State

```bash
aws lambda get-event-source-mapping \
  --uuid "$MAPPING_UUID" \
  --query '{
    State:State,
    StateTransitionReason:StateTransitionReason,
    LastProcessingResult:LastProcessingResult
  }' \
  --region "$AWS_REGION" \
  > evidence/fault-mapping-state.json
```

### Step 6 — Check Lambda Logs

```bash
aws logs filter-log-events \
  --log-group-name "$LOG_GROUP" \
  --filter-pattern '"ORD-8002"' \
  --region "$AWS_REGION" \
  > evidence/fault-lambda-logs.json
```

### Step 7 — Verify No Processing Event

```bash
jq -e '
  [.events[]?.message
   | select(contains("ORD-8002"))]
  | length == 0
' evidence/fault-lambda-logs.json
```

Expected while the mapping is disabled:

```text
true
```

### Production Symptom Reproduced

The producer successfully sends ORD-8002, but Lambda does not process it through the disabled event source mapping.

---

## 18. Investigate the Integration Failure

### Step 1 — Verify Lambda State

```bash
aws lambda get-function-configuration \
  --function-name "$FUNCTION_NAME" \
  --query '{
    State:State,
    LastUpdateStatus:LastUpdateStatus,
    Runtime:Runtime,
    Role:Role
  }' \
  --region "$AWS_REGION"
```

Expected:

```text
State = Active
```

### Step 2 — List Event Source Mappings

```bash
aws lambda list-event-source-mappings \
  --function-name "$FUNCTION_NAME" \
  --region "$AWS_REGION"
```

### Step 3 — Inspect Specific Mapping

```bash
aws lambda get-event-source-mapping \
  --uuid "$MAPPING_UUID" \
  --region "$AWS_REGION"
```

Expected:

```text
State = Disabled
```

### Step 4 — Inspect Queue Backlog

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesNotVisible \
  --region "$AWS_REGION"
```

### Step 5 — Verify Execution Role

```bash
aws iam list-attached-role-policies \
  --role-name "$ROLE_NAME"
```

Expected: AWSLambdaSQSQueueExecutionRole remains attached.

### Investigation Findings

| Check | Finding |
|---|---|
| SQS Queue | Exists |
| SendMessage | Successful |
| Lambda Function | Active |
| IAM Execution Role | Exists |
| SQS Execution Policy | Attached |
| Event Source Mapping | Disabled |
| ORD-8002 Processing | Not observed |
| Root Cause | Disabled event source mapping |

### Diagnostic Conclusion

The queue and Lambda function are individually operational.

The integration is broken because its event source mapping is disabled.

---

## 19. Root Cause Analysis

### Primary Root Cause

The Lambda event source mapping was disabled.

This prevented the Lambda service from polling SQS and invoking the function through that mapping.

### Five Whys

**Why 1 — Why wasn't ORD-8002 processed?**

Lambda was not invoked for the message.

**Why 2 — Why wasn't Lambda invoked?**

The event source mapping was disabled.

**Why 3 — Why did SQS still accept messages?**

Producers can send messages independently of consumer availability.

**Why 4 — Why was Lambda still shown as healthy?**

The Lambda function's Active state is separate from the event source mapping's Enabled state.

**Why 5 — How can this be prevented?**

Monitor event source mappings, restrict configuration changes, validate event processing after deployment, and alert on queue backlogs.

### Root Cause Diagram

```text
Event Source Mapping Disabled
             |
             v
Lambda Polling Stops
             |
             v
SQS Continues Accepting Messages
             |
             v
Messages Accumulate
             |
             v
Lambda Processing Logs Stop
             |
             v
Application Processing Delayed
```

### Root Cause Classification

| Category | Finding |
|---|---|
| SQS Service Outage | Not demonstrated |
| Lambda Runtime Failure | Not required |
| IAM Failure | Not observed |
| Failed Component | Event source mapping |
| Fault Type | Configuration |
| Root Cause | Disabled mapping |
| Remediation | Re-enable mapping |

---

## 20. Remediation — Re-enable Event Source Mapping

### Remediation Objective

Restore Lambda polling without recreating the queue or function.

### Step 1 — Enable Mapping

```bash
aws lambda update-event-source-mapping \
  --uuid "$MAPPING_UUID" \
  --enabled \
  --region "$AWS_REGION" \
  > evidence/mapping-enable-request.json
```

### Step 2 — Wait for Enabled State

```bash
for attempt in {1..20}; do

  STATE=$(aws lambda get-event-source-mapping \
    --uuid "$MAPPING_UUID" \
    --query State \
    --output text \
    --region "$AWS_REGION")

  echo "Attempt $attempt: $STATE"

  [[ "$STATE" == "Enabled" ]] && break

  [[ "$STATE" == "Failed" ]] && break

  sleep 3

done

test "$STATE" = "Enabled" || {
  echo "Mapping did not become Enabled."
  exit 1
}
```

### Step 3 — Save Remediation Evidence

```bash
aws lambda get-event-source-mapping \
  --uuid "$MAPPING_UUID" \
  --region "$AWS_REGION" \
  > evidence/mapping-restored.json
```

### Expected Configuration

```text
State = Enabled
```

### Remediation Result

Lambda can resume polling the SQS queue through the restored mapping.

Messages that accumulated during the outage can now be processed, provided they remain in the queue.

---

## 21. Verify Recovery — ORD-8002

### Step 1 — Search for Processing Evidence

```bash
FOUND=0

for attempt in {1..15}; do

  aws logs filter-log-events \
    --log-group-name "$LOG_GROUP" \
    --filter-pattern '"ORD-8002"' \
    --region "$AWS_REGION" \
    > evidence/recovery-lambda-logs.json

  COUNT=$(jq -r \
    '[.events[]?.message
      | select(contains("ORD-8002"))]
     | length' \
    evidence/recovery-lambda-logs.json)

  if [[ "$COUNT" -gt 0 ]]; then
    echo "SUCCESS: ORD-8002 processed."
    FOUND=1
    break
  fi

  echo "No processing log yet on attempt $attempt"

  sleep 4

done

test "$FOUND" -eq 1
```

### Step 2 — Inspect Processing Log

```bash
jq -r '
  .events[]?.message
  | select(contains("ORD-8002"))
' evidence/recovery-lambda-logs.json
```

Expected application log contents include:

```json
{
  "event": "ORDER_PROCESSED",
  "order_id": "ORD-8002"
}
```

The actual log also contains message and request identifiers.

### Step 3 — Verify Queue State

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names \
    ApproximateNumberOfMessages \
    ApproximateNumberOfMessagesNotVisible \
  --region "$AWS_REGION" \
  > evidence/recovery-queue-attributes.json
```

### Step 4 — Inspect

```bash
jq . evidence/recovery-queue-attributes.json
```

Expected eventually:

```text
Visible Messages ≈ 0

In-Flight Messages ≈ 0
```

### Recovery Finding

ORD-8002 is processed after the mapping is restored.

---

## 22. Final Verification — ORD-8003

### Objective

Verify that the integration continues to process newly submitted messages.

### Step 1 — Send ORD-8003

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-8003","status":"PENDING"}' \
  --region "$AWS_REGION" \
  > evidence/final-send.json
```

### Step 2 — Verify SendMessage

```bash
jq -e '.MessageId != null' \
  evidence/final-send.json
```

Expected:

```text
true
```

### Step 3 — Query Processing Logs

```bash
aws logs filter-log-events \
  --log-group-name "$LOG_GROUP" \
  --filter-pattern '"ORD-8003"' \
  --region "$AWS_REGION" \
  > evidence/final-lambda-logs.json
```

### Step 4 — Verify Processing

```bash
jq -e '
  [.events[]?.message
   | select(contains("ORD-8003"))]
  | length > 0
' evidence/final-lambda-logs.json
```

Expected after processing and log delivery:

```text
true
```

Repeat the log query if the event has not yet appeared.

### Before and After Comparison

| Test | Fault State | Recovered State |
|---|---|---|
| SQS Queue Exists | Yes | Yes |
| SendMessage | Successful | Successful |
| Lambda Active | Yes | Yes |
| Event Source Mapping | Disabled | Enabled |
| Lambda Processing | Stopped through mapping | Resumed |
| SQS Backlog | Accumulates | Drains |
| ORD-8002 | Not processed during fault | Processed |
| ORD-8003 | Not yet sent | Processed |

### Final Verification Result

The Lambda–SQS integration is functioning after remediation.

---

## 23. CloudWatch Logs Investigation

CloudWatch Logs provides application-level evidence of Lambda execution.

### Important Log Fields

The Lambda function writes:

```json
{
  "event": "ORDER_PROCESSED",
  "order_id": "ORD-8002",
  "message_id": "EXAMPLE_MESSAGE_ID",
  "aws_request_id": "EXAMPLE_REQUEST_ID"
}
```

### Investigation Commands

List log streams:

```bash
aws logs describe-log-streams \
  --log-group-name "$LOG_GROUP" \
  --order-by LastEventTime \
  --descending \
  --region "$AWS_REGION"
```

Filter logs for a specific order:

```bash
aws logs filter-log-events \
  --log-group-name "$LOG_GROUP" \
  --filter-pattern '"ORD-8002"' \
  --region "$AWS_REGION"
```

Filter logs for another order:

```bash
aws logs filter-log-events \
  --log-group-name "$LOG_GROUP" \
  --filter-pattern '"ORD-8003"' \
  --region "$AWS_REGION"
```

### Production Interpretation

If SQS shows pending messages but no recent Lambda application logs exist, investigate:

- Event source mapping state.
- Lambda execution permissions.
- Invocation activity.
- Function throttling.
- Consumer errors.
- CloudWatch Logs delivery delays.

### Important Limitation

Absence of a particular log entry is supporting evidence, not a complete explanation by itself.

Always correlate logs with the mapping state and SQS message counts.

---

## 24. CloudWatch Metrics Investigation

### Important Metrics

| AWS Service | Metric | Purpose |
|---|---|---|
| Lambda | Invocations | Measures invocation activity |
| Lambda | Errors | Measures function failures |
| Lambda | Throttles | Identifies throttling |
| SQS | ApproximateNumberOfMessagesVisible | Available backlog |
| SQS | ApproximateNumberOfMessagesNotVisible | In-flight messages |
| SQS | ApproximateAgeOfOldestMessage | Aging messages |

### Step 1 — Configure Monitoring Window

```bash
export START_TIME=$(date -u -d '30 minutes ago' \
  '+%Y-%m-%dT%H:%M:%SZ')

export END_TIME=$(date -u \
  '+%Y-%m-%dT%H:%M:%SZ')
```

### Step 2 — Query Lambda Invocations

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

### Step 3 — Query Lambda Errors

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

### Step 4 — Query SQS Backlog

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
  > evidence/sqs-backlog.json
```

### Step 5 — Inspect Metrics

```bash
jq . evidence/lambda-invocations.json

jq . evidence/lambda-errors.json

jq . evidence/sqs-backlog.json
```

### Expected Monitoring Pattern

During the simulated failure:

```text
SQS Backlog Increases
        |
        v
Lambda Invocations Stop
        |
        v
Processing Delayed
```

After remediation:

```text
Mapping Enabled
        |
        v
Lambda Invocations Resume
        |
        v
Messages Processed
        |
        v
Queue Backlog Decreases
```

### Important Note

CloudWatch metrics can be delayed.

The mapping state and processing logs are stronger immediate evidence for this short lab.

---

## 25. Additional Production Failure Scenarios

A disabled event source mapping is only one possible cause of SQS-to-Lambda failure.

### Scenario 01 — IAM Permission Failure

The execution role lacks permissions to poll or delete SQS messages.

Investigation:

```bash
aws iam list-attached-role-policies \
  --role-name "$ROLE_NAME"
```

Remediation:

Review and restore the permissions required for the intended queue.

### Scenario 02 — Lambda Application Error

Lambda receives the message but the handler throws an exception.

Symptoms:

- Lambda Errors increase.
- Messages become available again.
- Processing may repeat.

Remediation:

Inspect application logs, fix the handler, and validate retry behavior.

### Scenario 03 — Visibility Timeout Mismatch

The SQS visibility timeout is too short relative to processing duration.

Potential result:

- Premature message redelivery.
- Increased retry activity.
- Duplicate-processing risk.

Remediation:

Configure an appropriate visibility timeout and implement idempotency.

### Scenario 04 — Lambda Throttling

Lambda cannot execute all requested invocations due to concurrency limits.

Investigation:

Check the Lambda Throttles metric and relevant concurrency settings.

Remediation:

Investigate concurrency limits and adjust scaling or workload configuration as appropriate.

### Scenario 05 — KMS Permission Failure

The SQS queue uses customer-managed KMS encryption, but the Lambda execution role lacks necessary KMS permissions.

Remediation:

Review the key policy and role permissions, including `kms:Decrypt` when required.

### Scenario 06 — Partial Batch Failure

A Lambda invocation receives several records and fails because of one problematic message.

Without partial batch responses, successfully processed records in the failed batch can be retried.

Remediation:

Configure partial batch response handling using `ReportBatchItemFailures` and implement the supported handler response.

### Scenario 07 — Missing or Incorrect Event Source Mapping

A function exists, but no mapping connects it to the intended queue.

Remediation:

Verify mapping existence, queue ARN, and function ARN before creating or correcting the integration.

### Scenario Comparison

| Scenario | Main Diagnostic |
|---|---|
| Disabled Mapping | Mapping state |
| Missing Mapping | ListEventSourceMappings |
| IAM Failure | Execution role permissions |
| Lambda Error | CloudWatch Logs |
| Visibility Issue | Queue attributes |
| Throttling | Lambda Throttles |
| KMS Failure | Key policy and IAM |
| Batch Failure | Error handling configuration |

---

## 26. Production Troubleshooting Decision Tree

```text
SQS Messages Not Processed by Lambda
                  |
                  v
          Verify Account and Region
                  |
                  v
            Verify SQS Queue
                  |
                  v
           Verify Lambda Function
                  |
                  v
       Inspect Event Source Mapping
                  |
            +-----+-----+
            |           |
            v           v
         Disabled     Enabled
            |           |
            v           v
       Enable Mapping  Inspect Lambda Logs
            |           |
            |           v
            |       Lambda Errors?
            |        /       \
            |      Yes        No
            |       |          |
            |       v          v
            |   Fix Handler  Check IAM
            |                  |
            |                  v
            |              Check Throttles
            |                  |
            |                  v
            |              Check KMS
            |                  |
            +---------+--------+
                      |
                      v
               Verify Invocation
                      |
                      v
              Verify Queue Drains
                      |
                      v
                    Resolved
```

### Production Recommendation

Troubleshooting should confirm the state of the entire messaging integration, not only the Lambda function.

---

## 27. Cloud Security Engineering Considerations

### Least-Privilege IAM

Lambda execution roles should have only the permissions needed for their workloads.

Avoid unnecessarily broad access to unrelated SQS queues.

### Event Source Mapping Security

Restrict permissions to create, modify, enable, disable, or delete event source mappings.

### KMS Encryption

For encrypted queues using customer-managed keys, verify the necessary KMS permissions.

### Data Protection

Avoid logging sensitive message contents unnecessarily.

### Monitoring

Investigate unexpected mapping state changes and growing SQS backlogs.

### Idempotency

SQS-to-Lambda processing can retry messages.

Ensure repeated deliveries do not cause duplicate business effects.

### Dead-Letter Queues

Configure DLQs for repeatedly failing messages when appropriate.

### Audit Logging

Use relevant CloudTrail management events to investigate unexpected configuration changes.

### Security Principle

**An Active Lambda function does not guarantee a healthy event-driven application. The event source mapping, execution role, queue configuration, and consumer processing must all be validated.**

---

## 28. Prevention, Reliability, and Cost Management

### Infrastructure as Code

Manage Lambda functions, IAM roles, SQS queues, and event source mappings using Terraform or CloudFormation.

### Deployment Validation

After deployment, verify:

- Lambda function is Active.
- Event source mapping is Enabled.
- Execution role has required permissions.
- Test messages are successfully processed.
- Queue backlog decreases.

### Monitoring

Monitor:

- SQS message backlog.
- Age of oldest message.
- Lambda invocation activity.
- Lambda errors.
- Lambda throttling.

### Retry Handling

Configure visibility timeout and DLQ policies according to workload requirements.

### Cost Considerations

| Resource | Billing Consideration |
|---|---|
| SQS Standard Queue | Request usage |
| Lambda | Invocation and execution duration |
| CloudWatch Logs | Log ingestion and storage |
| CloudWatch Metrics | Applicable monitoring charges |
| IAM Role | No separate standard IAM charge |

### Lab Cost Controls

- Use one temporary SQS queue.
- Use one low-memory Lambda function.
- Send a small number of messages.
- Avoid uncontrolled invocation loops.
- Delete resources after testing.

---

## 29. Save Environment and Cleanup

### Step 1 — Save Resource Variables

```bash
cat > lab08-resources.env <<EOF
export AWS_REGION="$AWS_REGION"
export AWS_DEFAULT_REGION="$AWS_REGION"
export ACCOUNT_ID="$ACCOUNT_ID"
export QUEUE_NAME="$QUEUE_NAME"
export QUEUE_URL="$QUEUE_URL"
export QUEUE_ARN="$QUEUE_ARN"
export FUNCTION_NAME="$FUNCTION_NAME"
export ROLE_NAME="$ROLE_NAME"
export ROLE_ARN="$ROLE_ARN"
export MAPPING_UUID="$MAPPING_UUID"
export LOG_GROUP="$LOG_GROUP"
export PROJECT_TAG="$PROJECT_TAG"
EOF

chmod 600 lab08-resources.env
```

### Step 2 — Restore Environment Later

```bash
source lab08-resources.env
```

### Step 3 — Verify Ownership Tags

SQS:

```bash
aws sqs list-queue-tags \
  --queue-url "$QUEUE_URL" \
  --region "$AWS_REGION"
```

Lambda:

```bash
aws lambda list-tags \
  --resource \
    "arn:aws:lambda:${AWS_REGION}:${ACCOUNT_ID}:function:${FUNCTION_NAME}" \
  --region "$AWS_REGION"
```

IAM:

```bash
aws iam list-role-tags \
  --role-name "$ROLE_NAME"
```

Confirm each resource belongs to Lab 08.

### Step 4 — Delete Event Source Mapping

```bash
aws lambda delete-event-source-mapping \
  --uuid "$MAPPING_UUID" \
  --region "$AWS_REGION"
```

### Step 5 — Wait for Mapping Deletion

```bash
for attempt in {1..20}; do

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

  echo "Mapping deletion in progress."

  sleep 3

done
```

### Step 6 — Delete Lambda Function

```bash
aws lambda delete-function \
  --function-name "$FUNCTION_NAME" \
  --region "$AWS_REGION"
```

### Step 7 — Delete SQS Queue

```bash
aws sqs delete-queue \
  --queue-url "$QUEUE_URL" \
  --region "$AWS_REGION"
```

### Step 8 — Detach IAM Policy

```bash
aws iam detach-role-policy \
  --role-name "$ROLE_NAME" \
  --policy-arn \
    arn:aws:iam::aws:policy/service-role/AWSLambdaSQSQueueExecutionRole
```

### Step 9 — Delete IAM Role

```bash
aws iam delete-role \
  --role-name "$ROLE_NAME"
```

### Step 10 — Verify CloudWatch Log Group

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

If Lambda was never invoked, the log group may not exist.

### Step 11 — Verify Lambda Deletion

```bash
aws lambda get-function \
  --function-name "$FUNCTION_NAME" \
  --region "$AWS_REGION"
```

Expected:

```text
ResourceNotFoundException
```

### Step 12 — Verify Queue Deletion

```bash
aws sqs get-queue-url \
  --queue-name "$QUEUE_NAME" \
  --region "$AWS_REGION"
```

Expected after deletion propagates:

```text
QueueDoesNotExist
```

### Cleanup Summary

| Resource | Expected Final State |
|---|---|
| SQS Queue | Deleted |
| Lambda Function | Deleted |
| Event Source Mapping | Deleted |
| Lambda IAM Role | Deleted |
| Managed Policy Attachment | Removed from lab role |
| CloudWatch Log Group | Deleted |
| Existing Account Resources | Unchanged |
| Local Evidence | Retained |
| Source Code | Retained |

---

## 30. Incident Report, Interview Preparation, and Final Outcome

### Incident Report

| Field | Value |
|---|---|
| Incident ID | INC-SQS-008 |
| AWS Services | SQS, Lambda |
| Region | us-east-1 |
| Queue | sqs-lab08-orders |
| Lambda Function | sqs-lab08-order-processor |
| Fault | Disabled event source mapping |
| Baseline Order | ORD-8001 |
| Fault Order | ORD-8002 |
| Recovery Verification | ORD-8003 |
| Root Cause | Mapping configuration |
| Remediation | Re-enable mapping |
| Verification | CloudWatch Logs |
| Incident Status | Resolved upon successful verification |

### Simulated Incident Timeline

| Stage | Activity |
|---|---|
| Preparation | Created queue |
| IAM Setup | Created execution role |
| Lambda Deployment | Created Python consumer |
| Integration | Created event source mapping |
| Healthy Baseline | Processed ORD-8001 |
| Fault Injection | Disabled mapping |
| Incident Reproduction | Sent ORD-8002 |
| Investigation | Mapping Disabled |
| Root Cause | Configuration failure |
| Remediation | Re-enabled mapping |
| Recovery | ORD-8002 processed |
| Final Test | ORD-8003 processed |
| Monitoring | Reviewed CloudWatch |
| Closure | Deleted temporary resources |

The timeline represents the simulated lab sequence, not actual incident timestamps.

### Interview Questions and Answers

**Q1. What is a Lambda event source mapping?**

A configuration that connects a supported event source to a Lambda function and manages polling or event delivery.

**Q2. Who polls SQS for Lambda?**

The Lambda service polls SQS through the event source mapping.

**Q3. What happens when a mapping is disabled?**

Lambda stops polling and invoking the function through that mapping.

**Q4. Can Lambda be Active while a mapping is Disabled?**

Yes. They are separate states.

**Q5. How do you inspect mapping state?**

Use GetEventSourceMapping.

**Q6. What IAM permissions are required?**

Relevant permissions include sqs:ReceiveMessage, sqs:DeleteMessage, and sqs:GetQueueAttributes, plus logging permissions.

**Q7. What happens after successful Lambda processing?**

The Lambda service manages deletion of successfully processed SQS messages.

**Q8. What happens after processing failure?**

Messages may become available again after visibility timeout expiration.

**Q9. Why is visibility timeout important?**

It determines how long messages remain hidden during processing and influences retry behavior.

**Q10. Why might encrypted queues fail to trigger Lambda?**

The execution role may lack necessary KMS permissions.

**Q11. What are partial batch responses?**

A feature allowing Lambda to identify failed records in a batch so successful records do not necessarily need to be retried.

**Q12. What causes Lambda throttling?**

Concurrency constraints or limits can prevent immediate execution of requested invocations.

**Q13. Why might SQS backlog increase with no Lambda errors?**

The mapping may be disabled, missing, or unable to poll messages.

**Q14. Why should Lambda SQS consumers be idempotent?**

Because repeated message delivery is possible.

**Q15. Which metrics help diagnose this incident?**

Lambda Invocations, Errors, Throttles, SQS visible-message counts, and message age.

**Q16. How can event source mappings be protected?**

Restrict modification permissions and monitor configuration changes.

**Q17. Why is CloudWatch Logs useful?**

It provides application-level evidence of invocation and processing behavior.

**Q18. Is a healthy Lambda function enough to prove the integration is working?**

No. The mapping, permissions, and queue state must also be verified.

**Q19. How can you prevent this issue after deployment?**

Use infrastructure as code, verify mapping states, and run end-to-end message-processing tests.

**Q20. How would you explain this lab in an interview?**

I created a production-style Amazon SQS and AWS Lambda integration using AWS CLI, Python, IAM, and CloudWatch.

I deployed a Python Lambda consumer and configured an event source mapping to poll an SQS Standard queue.

After confirming healthy processing, I intentionally disabled the event source mapping.

The producer continued sending messages successfully, but Lambda stopped processing them.

I investigated the queue attributes, Lambda configuration, event source mapping state, execution role permissions, and CloudWatch Logs.

I identified the disabled mapping as the root cause.

Next, I re-enabled the mapping and verified that Lambda processed the accumulated message.

I also submitted another order to confirm that normal processing continued after remediation.

Finally, I reviewed monitoring, IAM security, retry behavior, and cleaned up the temporary AWS resources.

This lab demonstrated practical Lambda–SQS integration troubleshooting, event source mapping investigation, and production incident remediation.

### Lessons Learned

This lab demonstrates that a healthy Lambda function does not guarantee a healthy SQS integration.

We created a source queue, IAM role, Lambda function, and event source mapping.

We verified healthy order processing before intentionally disabling the mapping.

After disabling the mapping, the queue continued accepting messages, but Lambda no longer processed them.

We investigated the mapping state and confirmed that the queue and Lambda function remained operational.

The primary root cause was the disabled event source mapping.

We restored the configuration and verified processing through CloudWatch Logs.

Finally, we reviewed other production failure scenarios, security considerations, monitoring, and cleanup.

### Skills Demonstrated

- Amazon SQS.
- AWS Lambda.
- Event source mappings.
- AWS CLI v2.
- WSL2 Ubuntu.
- Linux Bash.
- Python.
- Lambda execution roles.
- IAM trust policies.
- AWS managed IAM policies.
- SQS polling permissions.
- CloudWatch Logs.
- CloudWatch metrics.
- Lambda Invocations.
- Lambda Errors.
- SQS message backlog.
- Visibility timeout.
- Message retries.
- Event source mapping states.
- Root cause analysis.
- Production remediation.
- Resource cleanup.

### Final Outcome

| Item | Expected Result |
|---|---|
| Incident ID | INC-SQS-008 |
| Scenario | Lambda–SQS Event Source Failure |
| AWS Region | us-east-1 |
| SQS Queue | sqs-lab08-orders |
| Lambda Function | sqs-lab08-order-processor |
| Runtime | Python 3.12 |
| Initial Mapping | Enabled |
| Baseline ORD-8001 | Processed |
| Fault Injection | Mapping Disabled |
| Fault ORD-8002 | Not processed during fault |
| Root Cause | Disabled mapping |
| Remediation | Mapping Enabled |
| Recovery ORD-8002 | Processed |
| Final ORD-8003 | Processed |
| CloudWatch | Investigated |
| Security | Reviewed |
| Cleanup | All lab resources deleted |
| Incident Status | Resolved upon successful verification |

**Key Takeaway:** Amazon SQS and AWS Lambda can remain individually healthy while their integration is broken. Always verify the event source mapping, IAM execution role, queue state, and actual processing behavior.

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
│   ├── simulate-failures.sh
│   └── verify-redrive.sh
│
├── 07-fifo-message-deduplication/
│   ├── README.md
│   └── receive-and-delete.sh
│
├── 08-lambda-sqs-event-source-failure/
│   ├── README.md
│   ├── lambda_function.py
│   ├── trust-policy.json
│   ├── .gitignore
│   ├── lambda_function.zip
│   ├── lab08-resources.env
│   │
│   └── evidence/
│       ├── queue-baseline.json
│       ├── lambda-role.json
│       ├── lambda-baseline.json
│       ├── mapping-created.json
│       ├── mapping-healthy.json
│       ├── baseline-send.json
│       ├── baseline-logs.json
│       ├── mapping-disable-request.json
│       ├── mapping-disabled.json
│       ├── fault-send.json
│       ├── fault-queue-attributes.json
│       ├── fault-mapping-state.json
│       ├── fault-lambda-logs.json
│       ├── mapping-enable-request.json
│       ├── mapping-restored.json
│       ├── recovery-lambda-logs.json
│       ├── recovery-queue-attributes.json
│       ├── final-send.json
│       ├── final-lambda-logs.json
│       ├── lambda-invocations.json
│       ├── lambda-errors.json
│       └── sqs-backlog.json
│
├── 09-poison-message-investigation/
└── 10-queue-backlog-processing-delay/
```

### Recommended Public GitHub Structure

```text
08-lambda-sqs-event-source-failure/
├── README.md
├── lambda_function.py
├── trust-policy.json
└── .gitignore
```

### Recommended `.gitignore`

```gitignore
# Evidence
evidence/

# Local configuration
lab08-resources.env

# Lambda package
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

Local evidence and environment files are excluded from the public repository.

---

## Official AWS Documentation

- [Using AWS Lambda with Amazon SQS](https://docs.aws.amazon.com/lambda/latest/dg/with-sqs.html)
- [Creating and Configuring an SQS Event Source Mapping](https://docs.aws.amazon.com/lambda/latest/dg/services-sqs-configure.html)
- [Troubleshooting Lambda Event Source Mappings](https://docs.aws.amazon.com/lambda/latest/dg/troubleshooting-event-source-mapping.html)
- [Lambda SQS Error Handling](https://docs.aws.amazon.com/lambda/latest/dg/services-sqs-errorhandling.html)
- [AWSLambdaSQSQueueExecutionRole Managed Policy](https://docs.aws.amazon.com/aws-managed-policy/latest/reference/AWSLambdaSQSQueueExecutionRole.html)
- [AWS CLI — CreateEventSourceMapping](https://docs.aws.amazon.com/cli/latest/reference/lambda/create-event-source-mapping.html)
- [AWS CLI — UpdateEventSourceMapping](https://docs.aws.amazon.com/cli/latest/reference/lambda/update-event-source-mapping.html)
- [AWS CLI — GetEventSourceMapping](https://docs.aws.amazon.com/cli/latest/reference/lambda/get-event-source-mapping.html)
- [AWS CLI — DeleteEventSourceMapping](https://docs.aws.amazon.com/cli/latest/reference/lambda/delete-event-source-mapping.html)
- [AWS CLI — CreateFunction](https://docs.aws.amazon.com/cli/latest/reference/lambda/create-function.html)
- [Amazon SQS CloudWatch Metrics](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-available-cloudwatch-metrics.html)
- [AWS Lambda Pricing](https://aws.amazon.com/lambda/pricing/)
- [Amazon SQS Pricing](https://aws.amazon.com/sqs/pricing/)