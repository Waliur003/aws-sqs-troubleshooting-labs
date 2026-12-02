# Lab 02 — Amazon SQS SendMessage AccessDenied

**Production-Style AWS Cloud Engineering & Cloud Security Engineering Troubleshooting**

## Overview

This lab demonstrates how to investigate and resolve an Amazon SQS `AccessDenied` error when an application attempts to send messages to an existing queue.

Amazon Simple Queue Service (SQS) is a fully managed messaging service used in cloud-native applications to decouple producers and consumers.

SQS is commonly used for:

- Microservices communication.
- Asynchronous order processing.
- Background jobs.
- Serverless applications.
- Event-driven architectures.
- Workload buffering.
- Distributed systems.
- Fault-tolerant processing.

Although SQS manages messaging infrastructure, applications may fail to send messages because of incorrect AWS Identity and Access Management (IAM) permissions or SQS queue resource policies.

In this lab, we create an SQS Standard queue named `sqs-lab02-orders`.

We first establish a healthy baseline by successfully publishing messages.

We then configure a queue resource policy that requires secure transport.

Next, we deliberately introduce an explicit Deny statement targeting `sqs:SendMessage` requests from principals in our AWS account.

After the policy is applied, SendMessage fails with `AccessDenied`, even though the queue exists and the same identity previously had permission to send messages.

We investigate the AWS identity, queue ARN, queue policy, policy conditions, and error evidence using AWS CLI.

After identifying the explicit Deny, we remove the faulty statement while preserving the secure transport restriction.

Finally, we verify that SendMessage works again, complete the message lifecycle using ReceiveMessage and DeleteMessage, review CloudWatch metrics, and clean up the temporary AWS resources.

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
Verify Queue URL and ARN
          |
          v
Send Healthy Baseline Message
          |
          v
Create Secure Transport Policy
          |
          v
Verify SendMessage Still Works
          |
          v
Inject Explicit SendMessage Deny
          |
          v
Apply Faulty Queue Policy
          |
          v
Attempt SendMessage
          |
          v
AccessDenied
          |
          v
Capture Failure Evidence
          |
          v
Investigate AWS Identity
          |
          v
Inspect SQS Queue Policy
          |
          v
Identify Applicable Deny
          |
          v
Root Cause Analysis
          |
          v
Restore Original Queue Policy
          |
          v
Verify Deny Removed
          |
          v
Send Recovery Test Message
          |
          v
ReceiveMessage
          |
          v
DeleteMessage
          |
          v
Review CloudWatch Metrics
          |
          v
Delete Temporary SQS Queue
```

---

## 01. Incident Metadata

| Item | Configuration |
|---|---|
| Incident ID | INC-SQS-002 |
| Lab Name | SendMessage AccessDenied |
| Difficulty | Intermediate |
| Primary Service | Amazon SQS |
| Security Service | AWS IAM |
| Supporting Services | STS, CloudWatch |
| AWS Region | `us-east-1` |
| Operating System | WSL2 Ubuntu |
| Tools | AWS CLI v2, Bash, jq |
| Queue Name | `sqs-lab02-orders` |
| Queue Type | Standard |
| Visibility Timeout | 30 seconds |
| Receive Wait Time | 10 seconds |
| Fault Injection | Explicit queue-policy Deny |
| Denied Action | `sqs:SendMessage` |
| Error | `AccessDenied` |
| Root Cause | Queue resource policy |
| Remediation | Remove faulty Deny statement |
| Security Baseline | HTTPS-only policy restriction |
| Verification | SendMessage, ReceiveMessage, DeleteMessage |
| Project Tag | SQS-Troubleshooting-Lab02 |
| Cleanup | Delete temporary queue |

### Learning Objectives

- Understand IAM identity-based policies.
- Understand SQS resource-based policies.
- Understand explicit versus implicit Deny.
- Understand AWS policy evaluation.
- Investigate SQS AccessDenied errors.
- Verify an AWS identity using STS.
- Verify SQS queue URLs and ARNs.
- Create SQS queue policies.
- Apply policies using SetQueueAttributes.
- Reproduce an authorization failure.
- Investigate policy statements and conditions.
- Identify the exact action being denied.
- Understand secure transport enforcement.
- Safely remediate a resource-policy error.
- Verify successful message publishing.
- Receive and delete test messages.
- Investigate relevant CloudWatch metrics.
- Apply least-privilege security principles.
- Perform production incident root cause analysis.
- Clean up temporary AWS resources.

---

## 02. Production Incident Scenario

### Incident Description

An e-commerce application uses Amazon SQS for asynchronous order processing.

Whenever a customer submits an order, the producer sends a message to an SQS queue.

The order-processing application receives the message and performs the required background operations.

The expected architecture is:

```text
Customer Order
      |
      v
Order Application
      |
      v
SendMessage
      |
      v
Amazon SQS
      |
      v
Order Consumer
      |
      v
Process Order
```

The messaging system initially works correctly.

However, after a security policy update, the application begins reporting authorization failures.

The application receives an error similar to:

```text
An error occurred (AccessDenied) when
calling the SendMessage operation
```

The development team verifies that:

- AWS credentials are valid.
- The SQS queue exists.
- The queue URL is correct.
- The AWS Region is correct.
- The application previously sent messages successfully.
- The queue is still available for discovery.

Despite these healthy conditions, the producer cannot send messages.

The Cloud Security Engineer investigates the queue resource policy.

The investigation identifies a new policy statement:

```json
{
  "Sid": "Lab02DenySendMessage",
  "Effect": "Deny",
  "Principal": "*",
  "Action": "sqs:SendMessage"
}
```

The actual statement is additionally scoped to the lab queue ARN and principals belonging to the AWS account.

The explicit Deny prevents SendMessage operations.

The engineer removes the incorrect statement while preserving the HTTPS-only security restriction.

Message publishing is restored.

### Business Impact

An SQS authorization failure can interrupt:

- Customer order processing.
- Background jobs.
- Event-driven workflows.
- Microservices communication.
- Notification processing.
- Inventory synchronization.
- Payment processing pipelines.

A producer may continue generating application requests while being unable to publish the messages required by downstream services.

### Incident Objective

Identify the exact authorization restriction causing SendMessage to fail and restore access without granting unnecessary permissions.

---

## 03. AWS Architecture

### Healthy Architecture

```text
             Order Application
                     |
                     v
              AWS IAM Identity
                     |
                     v
              SendMessage Request
                     |
                     v
              Policy Evaluation
                     |
                     v
                Authorized
                     |
                     v
             Amazon SQS Queue
                     |
                     v
              Message Available
                     |
                     v
               Consumer
```

### Broken Architecture

```text
              Order Application
                      |
                      v
               SendMessage
                      |
                      v
              IAM Evaluation
                      |
            +---------+---------+
            |                   |
            v                   v
       Identity Policy      Queue Policy
            |                   |
            v                   v
          Allow             Explicit DENY
            |                   |
            +---------+---------+
                      |
                      v
                 AccessDenied
                      |
                      X
                 Message Not Sent
```

### Recovered Architecture

```text
              Order Application
                      |
                      v
                SendMessage
                      |
                      v
              Policy Evaluation
                      |
                      v
         Faulty Deny Statement Removed
                      |
                      v
          Secure Transport Still Required
                      |
                      v
              Authorized Request
                      |
                      v
                Amazon SQS
                      |
                      v
                ReceiveMessage
                      |
                      v
                 DeleteMessage
```

### AWS Components

| Component | Purpose |
|---|---|
| Amazon SQS | Stores messages asynchronously |
| SQS Queue Policy | Controls resource-based queue access |
| AWS IAM | Manages identity permissions |
| AWS STS | Identifies AWS caller |
| SetQueueAttributes | Applies a queue resource policy |
| GetQueueAttributes | Retrieves policy and queue configuration |
| SendMessage | Publishes a message |
| ReceiveMessage | Retrieves a message |
| DeleteMessage | Deletes a processed message |
| CloudWatch | Monitors queue activity |
| AWS CLI | Investigates and remediates the incident |
| Bash | Automates the workflow |
| jq | Generates and inspects JSON policies |

---

## 04. Understanding SQS Authorization

Amazon SQS supports AWS IAM identity-based policies and resource-based queue policies.

Both can influence whether an application is authorized to use a queue.

### IAM Identity Policy

An identity-based policy is attached to an IAM user, role, or group.

Example:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": "sqs:SendMessage",
      "Resource": "arn:aws:sqs:us-east-1:123456789012:sqs-lab02-orders"
    }
  ]
}
```

This example grants SendMessage permission on one queue, subject to other applicable policy controls.

The account number is illustrative.

### SQS Resource Policy

An SQS resource policy is attached directly to the queue.

It can permit or deny actions on that queue.

Example:

```json
{
  "Effect": "Deny",
  "Principal": "*",
  "Action": "sqs:SendMessage",
  "Resource": "arn:aws:sqs:us-east-1:123456789012:sqs-lab02-orders"
}
```

### Important Principle

An applicable explicit Deny overrides an Allow.

This is central to the incident investigated in this lab.

---

## 05. Explicit Deny vs. Implicit Deny

### Implicit Deny

AWS permissions are denied by default unless an applicable policy grants access.

If a caller does not have an applicable Allow, the request is denied.

### Explicit Deny

An explicit Deny is a policy statement that actively prohibits a specific request.

An applicable explicit Deny overrides an Allow.

### Comparison

| Feature | Implicit Deny | Explicit Deny |
|---|---|---|
| Cause | No applicable permission granting access | Applicable Deny statement |
| Result | AccessDenied | AccessDenied |
| Can a separate Allow resolve it? | Sometimes | No, while Deny still applies |
| Typical Remediation | Grant appropriate least-privilege access | Remove or correct the Deny |

### Policy Evaluation

```text
SendMessage Request
         |
         v
Evaluate Applicable Policies
         |
         v
Explicit Deny Present?
         |
    +----+----+
    |         |
   Yes        No
    |         |
    v         v
  DENY     Check Applicable Allow
                  |
             +----+----+
             |         |
            Yes        No
             |         |
             v         v
          Potential   DENY
          ALLOW
```

Other controls, such as service control policies and permissions boundaries, can still restrict access.

---

## 06. Additional Authorization Controls

SQS authorization failures can involve more than one policy type.

| Control | Purpose |
|---|---|
| IAM Identity Policy | Grants or denies identity permissions |
| SQS Queue Policy | Controls access to a specific queue |
| Permissions Boundary | Limits an identity's maximum permissions |
| Session Policy | Restricts permissions in a role session |
| Service Control Policy | Applies AWS Organizations permission guardrails |
| VPC Endpoint Policy | Controls requests through an endpoint |
| KMS Key Policy | Controls relevant encryption-key operations |

### Production Investigation

When SendMessage returns AccessDenied, investigate:

1. The current caller.
2. The queue ARN.
3. Applicable IAM permissions.
4. The queue resource policy.
5. Explicit Deny statements.
6. Organization-level restrictions, if applicable.
7. KMS permissions for SSE-KMS queues.

### Lab Scope

This lab focuses on an explicit Deny in the queue resource policy.

No IAM user or role policy modifications are required.

---

## 07. Prerequisites and Safety

### Required Tools

- WSL2 Ubuntu.
- AWS CLI v2.
- Bash.
- jq.
- AWS credentials.
- Permissions to create and manage the dedicated SQS queue.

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

cloudwatch:GetMetricStatistics
```

These are relevant actions, not a complete deployable IAM policy.

### Safety Rules

- Use a dedicated lab queue.
- Do not modify production queue policies.
- Verify the AWS account and Region.
- Do not change existing IAM identity permissions.
- Restrict the fault to the Lab 02 queue.
- Preserve secure transport enforcement.
- Verify remediation before cleanup.
- Delete only resources owned by the lab.

### Resource Tag

```text
Project = SQS-Troubleshooting-Lab02
```

---

## 08. Prepare WSL2 Ubuntu

### Step 1 — Create Lab Folder

```bash
cd ~/aws-sqs-troubleshooting-labs

mkdir -p 02-sendmessage-access-denied

cd 02-sendmessage-access-denied
```

### Step 2 — Verify AWS CLI

```bash
aws --version
```

### Step 3 — Verify jq

```bash
jq --version
```

Install if necessary:

```bash
sudo apt update
sudo apt install -y jq
```

### Step 4 — Verify Authentication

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

export QUEUE_NAME="sqs-lab02-orders"

export PROJECT_TAG="SQS-Troubleshooting-Lab02"

export QUEUE_ARN="arn:aws:sqs:${AWS_REGION}:${ACCOUNT_ID}:${QUEUE_NAME}"
```

### Step 6 — Verify Environment

```bash
echo "$ACCOUNT_ID"
echo "$AWS_REGION"
echo "$QUEUE_NAME"
echo "$QUEUE_ARN"
```

### Step 7 — Create Evidence Folder

```bash
mkdir -p evidence
```

### Step 8 — Create `.gitignore`

```bash
cat > .gitignore <<'EOF'
evidence/
lab02-resources.env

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

## 09. Verify AWS Identity and Existing Resources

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

### Step 3 — Check Queue

```bash
aws sqs get-queue-url \
  --queue-name "$QUEUE_NAME" \
  --region "$AWS_REGION"
```

Expected for a new lab:

```text
QueueDoesNotExist
```

### Step 4 — List Matching Queues

```bash
aws sqs list-queues \
  --queue-name-prefix "$QUEUE_NAME" \
  --region "$AWS_REGION"
```

If the queue already exists, confirm ownership before making changes.

---

## 10. Create the SQS Queue

### Step 1 — Create Queue

```bash
aws sqs create-queue \
  --queue-name "$QUEUE_NAME" \
  --attributes \
    VisibilityTimeout=30,ReceiveMessageWaitTimeSeconds=10 \
  --tags "Project=$PROJECT_TAG" \
  --region "$AWS_REGION"
```

### Step 2 — Capture Queue URL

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
https://sqs.us-east-1.amazonaws.com/ACCOUNT_ID/sqs-lab02-orders
```

### Step 4 — Inspect Queue

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names All \
  --region "$AWS_REGION"
```

### Step 5 — Verify Ownership

```bash
aws sqs list-queue-tags \
  --queue-url "$QUEUE_URL" \
  --region "$AWS_REGION"
```

### Step 6 — Save Evidence

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names All \
  --region "$AWS_REGION" \
  > evidence/healthy-queue-attributes.json
```

---

## 11. Establish a Healthy Messaging Baseline

### Step 1 — Send Initial Message

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-2001","status":"PENDING"}' \
  --region "$AWS_REGION"
```

Expected: successful response with MessageId and MD5OfMessageBody.

### Step 2 — Save Baseline Evidence

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-2002","status":"PENDING"}' \
  --region "$AWS_REGION" \
  > evidence/healthy-send-message.json
```

### Step 3 — Verify

```bash
jq -e '.MessageId != null' \
  evidence/healthy-send-message.json
```

Expected:

```text
true
```

### Baseline Findings

| Component | Expected |
|---|---|
| Queue | Exists |
| Queue URL | Valid |
| Caller Authentication | Successful |
| SendMessage | Successful |
| Message ID | Generated |
| Authorization | Sufficient before fault |

Do not inject the planned fault if the initial SendMessage fails.

---

## 12. Create the Secure Baseline Queue Policy

We will first configure a queue policy that denies insecure transport.

This is separate from the temporary SendMessage failure we will introduce later.

### Step 1 — Create `baseline-policy.json`

```bash
jq -n \
  --arg arn "$QUEUE_ARN" \
  '{
    Version: "2012-10-17",
    Statement: [
      {
        Sid: "DenyInsecureTransport",
        Effect: "Deny",
        Principal: "*",
        Action: "sqs:*",
        Resource: $arn,
        Condition: {
          Bool: {
            "aws:SecureTransport": "false"
          }
        }
      }
    ]
  }' > baseline-policy.json
```

### Step 2 — Inspect Policy

```bash
jq . baseline-policy.json
```

### Step 3 — Create Attribute Document

The SQS Policy attribute must contain a serialized JSON policy string.

```bash
jq -n \
  --arg policy "$(jq -c . baseline-policy.json)" \
  '{Policy: $policy}' \
  > baseline-attributes.json
```

### Step 4 — Apply Baseline Policy

```bash
aws sqs set-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attributes file://baseline-attributes.json \
  --region "$AWS_REGION"
```

### Step 5 — Verify Applied Policy

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names Policy \
  --query Attributes.Policy \
  --output text \
  --region "$AWS_REGION" \
  | jq .
```

### Step 6 — Verify Sending Still Works

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-2003","status":"BASELINE_POLICY_OK"}' \
  --region "$AWS_REGION"
```

Expected: successful SendMessage over HTTPS.

### Security Finding

The queue has a secure-transport restriction without blocking legitimate HTTPS messaging.

---

## 13. Fault Injection — Explicit SendMessage Deny

### Production Fault

A security policy update introduces a Deny statement for the `sqs:SendMessage` action.

### Step 1 — Create `deny-policy.json`

```bash
jq \
  --arg arn "$QUEUE_ARN" \
  --arg account "$ACCOUNT_ID" \
  '.Statement += [
    {
      Sid: "Lab02DenySendMessage",
      Effect: "Deny",
      Principal: "*",
      Action: "sqs:SendMessage",
      Resource: $arn,
      Condition: {
        StringEquals: {
          "aws:PrincipalAccount": $account
        }
      }
    }
  ]' baseline-policy.json > deny-policy.json
```

### Step 2 — Inspect Policy

```bash
jq . deny-policy.json
```

### Step 3 — Inspect Fault Statement

```bash
jq '
  .Statement[]
  | select(.Sid == "Lab02DenySendMessage")
' deny-policy.json
```

Expected relevant fields:

```json
{
  "Sid": "Lab02DenySendMessage",
  "Effect": "Deny",
  "Principal": "*",
  "Action": "sqs:SendMessage"
}
```

The actual statement also includes the queue ARN and an account condition.

### Step 4 — Create Attributes Document

```bash
jq -n \
  --arg policy "$(jq -c . deny-policy.json)" \
  '{Policy: $policy}' \
  > deny-attributes.json
```

### Step 5 — Apply Faulty Policy

```bash
aws sqs set-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attributes file://deny-attributes.json \
  --region "$AWS_REGION"
```

### Step 6 — Verify Applied Statement

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names Policy \
  --query Attributes.Policy \
  --output text \
  --region "$AWS_REGION" \
  | jq '.Statement'
```

Expected: the policy includes `Lab02DenySendMessage`.

### Fault Scope

The Deny statement applies to:

```text
Action:
sqs:SendMessage

Resource:
arn:aws:sqs:us-east-1:ACCOUNT_ID:sqs-lab02-orders

Principal Account:
Current AWS Account
```

This lab does not modify account-wide IAM identity policies.

### Propagation

SQS attribute changes may take up to approximately 60 seconds to propagate.

If the first test still succeeds immediately after the policy update, confirm the policy was applied and repeat the test after propagation.

---

## 14. Reproduce SendMessage AccessDenied

### Step 1 — Attempt SendMessage

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-2004","status":"EXPECTED_FAILURE"}' \
  --region "$AWS_REGION"
```

Expected:

```text
An error occurred (AccessDenied) when calling
the SendMessage operation
```

### Step 2 — Save Failure Evidence

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-2005","status":"EXPECTED_FAILURE"}' \
  --region "$AWS_REGION" \
  > evidence/access-denied-output.json \
  2> evidence/access-denied-error.log

echo "Exit code: $?"
```

Expected: a nonzero exit code.

### Step 3 — Inspect Error

```bash
cat evidence/access-denied-error.log
```

### Step 4 — Verify Queue Still Exists

```bash
aws sqs get-queue-url \
  --queue-name "$QUEUE_NAME" \
  --region "$AWS_REGION"
```

Expected: valid queue URL.

### Step 5 — Verify Attributes Remain Accessible

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names QueueArn Policy \
  --region "$AWS_REGION"
```

### Fault Findings

| Check | Expected |
|---|---|
| AWS Authentication | Working |
| Queue Existence | Confirmed |
| Queue URL | Correct |
| GetQueueUrl | Successful |
| GetQueueAttributes | Successful |
| SendMessage | AccessDenied |
| Explicit Deny | Present |
| Root Cause | Queue resource policy |

### Important Finding

The error is not caused by a missing queue.

The request is rejected during authorization evaluation.

---

## 15. Investigate the AWS Identity

### Step 1 — Identify the Caller

```bash
aws sts get-caller-identity \
  --output json
```

Inspect:

```text
Account
Arn
UserId
```

### Step 2 — Verify AWS Account

```bash
echo "$ACCOUNT_ID"
```

### Step 3 — Verify Queue ARN

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names QueueArn \
  --region "$AWS_REGION"
```

### Step 4 — Compare Resource Identifiers

```bash
echo "Expected Queue ARN:"
echo "$QUEUE_ARN"
```

### Investigation Questions

- Is the request coming from the intended AWS identity?
- Is the principal in the expected AWS account?
- Is the queue in the correct Region?
- Is the request targeting the correct queue ARN?
- Is an applicable Deny present?

---

## 16. Investigate the Queue Resource Policy

### Step 1 — Retrieve Queue Policy

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names Policy \
  --region "$AWS_REGION" \
  > evidence/denied-queue-attributes.json
```

### Step 2 — Extract Policy JSON

```bash
jq -r '.Attributes.Policy' \
  evidence/denied-queue-attributes.json \
  | jq . \
  > evidence/applied-deny-policy.json
```

### Step 3 — Display Deny Statements

```bash
jq '
  .Statement[]
  | select(.Effect == "Deny")
' evidence/applied-deny-policy.json
```

Expected:

```text
DenyInsecureTransport

Lab02DenySendMessage
```

### Step 4 — Inspect Faulty Statement

```bash
jq '
  .Statement[]
  | select(.Sid == "Lab02DenySendMessage")
' evidence/applied-deny-policy.json
```

### Step 5 — Verify Account Condition

```bash
jq -e \
  --arg account "$ACCOUNT_ID" \
  '.Statement[]
   | select(.Sid == "Lab02DenySendMessage")
   | .Condition.StringEquals["aws:PrincipalAccount"] == $account' \
  evidence/applied-deny-policy.json
```

Expected:

```text
true
```

### Investigation Conclusion

The caller belongs to the account specified in the Deny condition.

The request targets the resource and action specified in the policy.

The explicit Deny therefore applies to SendMessage.

---

## 17. Troubleshooting Decision Tree

```text
SendMessage AccessDenied
          |
          v
Verify AWS Credentials
          |
          v
Verify Queue URL
          |
          v
Verify Queue ARN
          |
          v
Inspect Caller Identity
          |
          v
Inspect Queue Policy
          |
          v
Explicit Deny Present?
      +---+---+
      |       |
     Yes      No
      |       |
      v       v
Check Action  Inspect IAM Identity
and Resource  Policies
      |       |
      v       v
Correct Deny  Check Other Controls
      |       |
      +---+---+
          |
          v
Retest SendMessage
          |
          v
Verify Recovery
```

### Additional Production Investigation

If no explicit Deny exists in the queue resource policy, investigate:

- Missing identity-based Allow.
- Permissions boundaries.
- Session policies.
- Service control policies.
- VPC endpoint policies.
- Cross-account access requirements.
- KMS key authorization.

Do not grant broad permissions without identifying the actual cause.

---

## 18. Root Cause Analysis

### Primary Root Cause

An explicit Deny statement in the SQS queue policy prevents the application's AWS identity from sending messages.

### Five Whys

**Why 1 — Why did SendMessage fail?**

AWS denied the operation.

**Why 2 — Why was the operation denied?**

An applicable queue policy explicitly denied `sqs:SendMessage`.

**Why 3 — Why did the Deny override the existing permission?**

AWS authorization gives an applicable explicit Deny precedence over an Allow.

**Why 4 — Why was the policy issue not detected earlier?**

The simulated policy update was not followed by an automated message-delivery test.

**Why 5 — How can the issue be prevented?**

Validate queue policies, review security changes, and test critical application permissions after deployment.

### Root Cause Diagram

```text
Application Sends Message
           |
           v
AWS Evaluates Policies
           |
           v
Queue Resource Policy
           |
           v
Lab02DenySendMessage
           |
           v
Effect = Deny
           |
           v
SendMessage Rejected
           |
           v
AccessDenied
```

### Root Cause Summary

| Field | Finding |
|---|---|
| Queue Health | Available |
| IAM Credentials | Valid |
| Queue URL | Correct |
| Failed Operation | SendMessage |
| Fault Location | Queue Policy |
| Policy Statement | Lab02DenySendMessage |
| Effect | Deny |
| Remediation | Remove faulty statement |

---

## 19. Remediation — Restore the Baseline Policy

### Remediation Objective

Remove the faulty SendMessage Deny while preserving the secure-transport restriction.

### Step 1 — Inspect Baseline Policy

```bash
jq . baseline-policy.json
```

Expected: `DenyInsecureTransport` only.

### Step 2 — Restore Baseline Attributes

```bash
aws sqs set-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attributes file://baseline-attributes.json \
  --region "$AWS_REGION"
```

### Step 3 — Inspect Applied Policy

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names Policy \
  --query Attributes.Policy \
  --output text \
  --region "$AWS_REGION" \
  | jq '.Statement'
```

Expected after propagation:

```text
DenyInsecureTransport
```

The temporary `Lab02DenySendMessage` statement should be absent.

### Step 4 — Save Remediation Evidence

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names Policy \
  --region "$AWS_REGION" \
  > evidence/remediated-queue-policy.json
```

### Step 5 — Validate Fault Removal

```bash
jq -er '.Attributes.Policy' \
  evidence/remediated-queue-policy.json \
  | jq -e '
      [.Statement[]
       | select(.Sid == "Lab02DenySendMessage")]
      | length == 0
    '
```

Expected:

```text
true
```

### Security Finding

The remediation removes the incorrect Deny without removing the unrelated secure-transport control.

---

## 20. Verify SendMessage Recovery

### Step 1 — Send Recovery Message

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-2006","status":"RECOVERED"}' \
  --region "$AWS_REGION"
```

Expected: successful SendMessage.

### Step 2 — Save Recovery Evidence

```bash
aws sqs send-message \
  --queue-url "$QUEUE_URL" \
  --message-body '{"order_id":"ORD-2007","status":"RECOVERED"}' \
  --region "$AWS_REGION" \
  > evidence/recovered-send-message.json
```

### Step 3 — Validate Message ID

```bash
jq -e '.MessageId != null' \
  evidence/recovered-send-message.json
```

Expected:

```text
true
```

### Before and After

| Component | Broken | Recovered |
|---|---|---|
| Queue Exists | Yes | Yes |
| Queue URL | Valid | Valid |
| Secure Transport Policy | Enabled | Enabled |
| Explicit SendMessage Deny | Present | Removed |
| SendMessage | AccessDenied | Successful |
| Message ID | Not returned | Returned |

### Recovery Conclusion

The original authorization issue is resolved when the same caller successfully sends a message after the faulty policy statement is removed.

---

## 21. Verify ReceiveMessage

### Step 1 — Receive Messages

```bash
aws sqs receive-message \
  --queue-url "$QUEUE_URL" \
  --max-number-of-messages 10 \
  --wait-time-seconds 10 \
  --visibility-timeout 30 \
  --region "$AWS_REGION" \
  > evidence/received-messages.json
```

### Step 2 — Inspect Results

```bash
jq '{
  count: (.Messages // [] | length),
  messages: [
    .Messages[]? |
    {
      MessageId,
      Body
    }
  ]
}' evidence/received-messages.json
```

### Step 3 — Confirm Messages Exist

```bash
jq -e '
  (.Messages // [] | length) > 0
' evidence/received-messages.json
```

Expected:

```text
true
```

### Important Concept

ReceiveMessage does not automatically delete messages.

A received message normally becomes temporarily invisible while its visibility timeout is active.

---

## 22. Verify DeleteMessage

### Step 1 — Extract Receipt Handle

```bash
export RECEIPT_HANDLE=$(jq -r \
  '.Messages[0].ReceiptHandle // empty' \
  evidence/received-messages.json)
```

### Step 2 — Verify Receipt Handle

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

### Important Lesson

The receipt handle identifies a particular receive operation.

Use the current receipt handle to delete the message.

If visibility has expired and the message has been received again, use the latest valid receipt handle.

### Lifecycle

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
Process Message
     |
     v
DeleteMessage
     |
     v
Message Removed
```

---

## 23. CloudWatch Investigation

Amazon SQS publishes operational metrics to CloudWatch.

### Relevant Metrics

| Metric | Meaning |
|---|---|
| NumberOfMessagesSent | Successful message sends |
| NumberOfMessagesReceived | Messages returned by receive requests |
| NumberOfMessagesDeleted | Delete operations |
| ApproximateNumberOfMessagesVisible | Available messages |
| ApproximateNumberOfMessagesNotVisible | In-flight messages |
| NumberOfEmptyReceives | Empty receive requests |

### Step 1 — Configure Monitoring Window

```bash
export START_TIME=$(date -u -d '30 minutes ago' \
  '+%Y-%m-%dT%H:%M:%SZ')

export END_TIME=$(date -u \
  '+%Y-%m-%dT%H:%M:%SZ')
```

### Step 2 — Check Sent Messages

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

### Step 3 — Save Metrics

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

NumberOfMessagesSent measures successful sends.

It does not directly count SendMessage authorization failures.

For AccessDenied investigations, use application error logs, AWS error responses, and policy inspection.

CloudWatch datapoints may also take time to become available.

---

## 24. Cloud Security Engineering Considerations

### IAM Least Privilege

Producers should receive only the permissions necessary to publish to their intended queue.

Example action:

```text
sqs:SendMessage
```

Consumers should receive the permissions necessary for their message-processing responsibilities.

### Resource-Based Policies

Queue policies should grant or deny access based on specific business and security requirements.

### Explicit Deny

An incorrectly scoped Deny can interrupt legitimate applications.

Review new Deny statements carefully.

### Secure Transport

Require secure transport for queue requests.

The baseline policy in this lab denies requests when `aws:SecureTransport` is false.

### Cross-Account Authorization

Cross-account message publishing may require permissions from both the caller's identity policy and the queue resource policy.

### KMS Encryption

For SSE-KMS queues, relevant KMS permissions and key policies can affect message publishing.

### Change Management

Treat queue policy modifications as security-sensitive infrastructure changes.

Use peer review and automated tests where practical.

### Monitoring

Investigate unexpected spikes in authorization errors.

### Security Principle

**AccessDenied troubleshooting should identify and correct the specific authorization issue rather than weaken security controls through excessive permissions.**

---

## 25. Production Remediation Checklist

| Check | Expected |
|---|---|
| AWS Identity | Verified |
| AWS Region | us-east-1 |
| Queue URL | Correct |
| Queue ARN | Correct |
| Baseline Messaging | Worked |
| Deny Fault | Reproduced |
| AccessDenied | Observed |
| Queue Policy | Inspected |
| Root Cause | Explicit Deny |
| Faulty Statement | Removed |
| HTTPS-Only Restriction | Preserved |
| SendMessage | Restored |
| ReceiveMessage | Successful |
| DeleteMessage | Successful |

### Remediation Best Practices

- Verify the exact policy causing the failure.
- Change only the necessary statement.
- Avoid adding `sqs:*` permissions.
- Preserve existing security protections.
- Verify message delivery after remediation.
- Document the root cause.
- Monitor for recurrence.

---

## 26. Cost Management

### Potential Charges

| Component | Cost Consideration |
|---|---|
| SQS Standard Queue | API request usage |
| SendMessage | Request usage |
| ReceiveMessage | Request usage |
| DeleteMessage | Request usage |
| CloudWatch | Applicable monitoring charges |
| IAM | No separate standard IAM role charge |
| AWS CLI | No separate CLI fee |

### Cost-Safety Practices

- Use one temporary queue.
- Send a small number of test messages.
- Avoid uncontrolled retry loops.
- Avoid excessive empty polling.
- Delete the queue after completion.
- Avoid unnecessary additional AWS resources.

### Important Observation

Retrying an AccessDenied request repeatedly will not resolve an applicable explicit Deny.

Correct the policy instead.

---

## 27. Save Environment and Cleanup

### Step 1 — Save Resource Variables

```bash
cat > lab02-resources.env <<EOF
export AWS_REGION="$AWS_REGION"
export AWS_DEFAULT_REGION="$AWS_REGION"
export ACCOUNT_ID="$ACCOUNT_ID"
export QUEUE_NAME="$QUEUE_NAME"
export QUEUE_ARN="$QUEUE_ARN"
export QUEUE_URL="$QUEUE_URL"
export PROJECT_TAG="$PROJECT_TAG"
EOF

chmod 600 lab02-resources.env
```

### Step 2 — Restore Environment

```bash
source lab02-resources.env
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
Project = SQS-Troubleshooting-Lab02
```

### Step 5 — Confirm Fault Removed

```bash
aws sqs get-queue-attributes \
  --queue-url "$QUEUE_URL" \
  --attribute-names Policy \
  --query Attributes.Policy \
  --output text \
  --region "$AWS_REGION" \
  | jq '.Statement[].Sid'
```

Expected:

```text
"DenyInsecureTransport"
```

### Step 6 — Delete Temporary Queue

After confirming the queue is the Lab 02 resource:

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

Queue deletion may take up to 60 seconds to complete.

### Cleanup Summary

| Resource | Expected Final State |
|---|---|
| SQS Queue | Deleted |
| Test Messages | Deleted with queue |
| Queue Resource Policy | Deleted with queue |
| Existing IAM Identity Policies | Unchanged |
| IAM Roles Created | None |
| Lambda Functions Created | None |
| Local JSON Policies | Retained |
| Local Evidence | Retained |

---

## 28. Incident Report and Interview Preparation

### Incident Report

| Field | Value |
|---|---|
| Incident ID | INC-SQS-002 |
| AWS Service | Amazon SQS |
| Environment | AWS Lab |
| Region | us-east-1 |
| Severity | Simulated production authorization failure |
| Queue | sqs-lab02-orders |
| Failed Operation | SendMessage |
| Error | AccessDenied |
| Root Cause | Explicit Deny in queue policy |
| Remediation | Restore baseline policy |
| Verification | SendMessage, ReceiveMessage, DeleteMessage |
| Status | Resolved upon successful verification |

### Simulated Incident Timeline

| Stage | Activity |
|---|---|
| Baseline | Successful message publishing |
| Security Change | Baseline HTTPS policy applied |
| Fault Injection | Explicit SendMessage Deny added |
| Detection | SendMessage returned AccessDenied |
| Investigation | AWS identity and queue policy inspected |
| Root Cause | Applicable explicit Deny identified |
| Remediation | Faulty statement removed |
| Recovery | Message publishing restored |
| Verification | Message received and deleted |
| Closure | Temporary queue deleted |

### Interview Questions

**Q1. What causes SQS SendMessage AccessDenied?**

Missing permissions, explicit Deny statements, or other applicable access controls.

**Q2. What is the difference between IAM identity policies and queue policies?**

Identity policies attach to IAM identities. Queue policies attach to the SQS resource.

**Q3. What is an implicit Deny?**

Access is denied because no applicable permission grants the request.

**Q4. What is an explicit Deny?**

An applicable policy statement directly denies the operation.

**Q5. Does explicit Deny override Allow?**

Yes.

**Q6. Can a valid queue URL still return AccessDenied?**

Yes. Resource existence does not guarantee authorization.

**Q7. How do you retrieve a queue policy?**

Use GetQueueAttributes with the Policy attribute.

**Q8. How do you modify a queue policy?**

Use SetQueueAttributes.

**Q9. What is `aws:PrincipalAccount`?**

A global condition key used to identify the AWS account associated with a request principal.

**Q10. What is `aws:SecureTransport`?**

A global condition key indicating whether a request uses secure transport.

**Q11. Can a permissions boundary cause AccessDenied?**

Yes, depending on the policy evaluation context.

**Q12. Can an AWS Organizations SCP restrict SendMessage?**

Yes.

**Q13. Why might an SSE-KMS queue reject SendMessage?**

The caller may lack the necessary KMS authorization.

**Q14. How do you troubleshoot a cross-account SQS authorization issue?**

Review the caller's identity policy, queue resource policy, and other applicable restrictions.

**Q15. Why shouldn't you grant `sqs:*` to solve AccessDenied?**

It can provide unnecessary permissions and increase security risk.

**Q16. Why are post-deployment messaging tests important?**

They help detect policy changes that unintentionally block legitimate applications.

**Q17. Why might a queue policy change not immediately affect requests?**

SQS attribute changes can take time to propagate.

**Q18. Does ReceiveMessage automatically delete a message?**

No.

**Q19. How do you confirm authorization recovery?**

Repeat the original SendMessage operation using the same identity and queue.

**Q20. How would you explain this lab in an interview?**

I created an Amazon SQS Standard queue and verified that my AWS identity could successfully send messages.

I configured a baseline queue policy that denied insecure transport.

Next, I intentionally added an explicit Deny statement targeting `sqs:SendMessage` for principals in my AWS account.

The queue remained available, but sending messages returned AccessDenied.

I investigated the AWS identity, queue ARN, queue resource policy, and policy conditions using AWS CLI.

The root cause was an explicit Deny in the queue resource policy.

I restored the original policy, preserving the HTTPS-only restriction, and confirmed that SendMessage worked again.

I then received and deleted a test message, reviewed CloudWatch metrics, and cleaned up the temporary queue.

This lab demonstrated AWS IAM policy evaluation, SQS authorization troubleshooting, safe policy remediation, and production incident investigation.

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
│   ├── README.md
│   ├── .gitignore
│   ├── baseline-policy.json
│   ├── baseline-attributes.json
│   ├── deny-policy.json
│   ├── deny-attributes.json
│   ├── lab02-resources.env
│   │
│   └── evidence/
│       ├── healthy-queue-attributes.json
│       ├── healthy-send-message.json
│       ├── access-denied-output.json
│       ├── access-denied-error.log
│       ├── denied-queue-attributes.json
│       ├── applied-deny-policy.json
│       ├── remediated-queue-policy.json
│       ├── recovered-send-message.json
│       ├── received-messages.json
│       └── messages-sent-metrics.json
│
├── 03-messages-not-being-received/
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
02-sendmessage-access-denied/
├── README.md
├── .gitignore
├── baseline-policy.json
├── baseline-attributes.json
├── deny-policy.json
└── deny-attributes.json
```

### File Descriptions

| File | Purpose |
|---|---|
| README.md | Production troubleshooting documentation |
| .gitignore | Excludes evidence and local variables |
| baseline-policy.json | Secure-transport restriction |
| baseline-attributes.json | Baseline SQS Policy attribute |
| deny-policy.json | Fault-injection queue policy |
| deny-attributes.json | Faulty SQS Policy attribute |
| lab02-resources.env | Local resource variables |
| healthy-send-message.json | Successful baseline evidence |
| access-denied-error.log | Authorization failure evidence |
| applied-deny-policy.json | Faulty policy evidence |
| remediated-queue-policy.json | Restored configuration evidence |
| recovered-send-message.json | Successful remediation evidence |
| received-messages.json | Consumer verification |
| messages-sent-metrics.json | CloudWatch evidence |

### Recommended Root `.gitignore`

```gitignore
# SQS Lab 02
02-sendmessage-access-denied/evidence/
02-sendmessage-access-denied/lab02-resources.env

# Local environments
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

The policy files are intended for GitHub publication after review. Do not commit sensitive credentials or unreviewed account-specific evidence.

---

## 30. Lessons Learned and Final Outcome

### Lessons Learned

This lab demonstrates how SQS applications can encounter authorization failures even when the queue exists and AWS credentials are valid.

We created an SQS Standard queue and verified successful baseline message publishing.

We configured a secure transport policy and confirmed that legitimate HTTPS requests continued working.

Next, we deliberately added an explicit Deny targeting SendMessage.

The producer then encountered AccessDenied.

We investigated the AWS identity and queue resource policy using AWS CLI.

The investigation identified the `Lab02DenySendMessage` policy statement as the root cause.

We removed the faulty statement while preserving the secure transport policy.

After remediation, we successfully sent new messages.

We also verified ReceiveMessage and DeleteMessage, reviewed CloudWatch metrics, and cleaned up the temporary AWS resources.

The exercise demonstrated that authorization troubleshooting requires understanding the interaction between identity-based permissions, resource-based policies, and explicit Deny statements.

### Skills Demonstrated

- Amazon SQS.
- AWS IAM.
- IAM identity policies.
- SQS resource policies.
- AWS policy evaluation.
- Explicit Deny.
- Implicit Deny.
- AccessDenied troubleshooting.
- AWS STS.
- AWS CLI v2.
- Linux Bash.
- jq.
- JSON policy generation.
- SetQueueAttributes.
- GetQueueAttributes.
- SendMessage.
- ReceiveMessage.
- DeleteMessage.
- Secure transport enforcement.
- Least-privilege permissions.
- CloudWatch SQS metrics.
- Root cause analysis.
- Production incident remediation.
- AWS resource cleanup.

### Final Outcome

| Item | Expected Result |
|---|---|
| Incident ID | INC-SQS-002 |
| Scenario | SendMessage AccessDenied |
| AWS Region | us-east-1 |
| SQS Queue | sqs-lab02-orders |
| Queue Type | Standard |
| Baseline SendMessage | Successful |
| Security Baseline | Deny insecure transport |
| Fault | Explicit SendMessage Deny |
| Error | AccessDenied |
| Root Cause | SQS queue resource policy |
| Faulty Policy Statement | Lab02DenySendMessage |
| Remediation | Restore original baseline policy |
| Secure Transport Restriction | Preserved |
| SendMessage After Recovery | Successful |
| ReceiveMessage | Successful |
| DeleteMessage | Successful |
| CloudWatch | Investigated |
| Cleanup | Queue deleted |
| Incident Status | Resolved upon successful verification |

**Key Takeaway:** AWS authorization problems should be investigated systematically. A valid identity and existing queue do not guarantee access when an explicit Deny applies. The correct remediation is to identify and correct the specific policy restriction without unnecessarily expanding permissions.

---

## Official AWS Documentation

- [Amazon SQS Developer Guide](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/welcome.html)
- [Troubleshoot SQS AccessDenied](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/troubleshooting-access-denied.html)
- [AWS IAM Policy Evaluation Logic](https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_policies_evaluation-logic.html)
- [SQS Queue Policy Examples](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-creating-custom-policies-access-policy-examples.html)
- [SQS Identity-Based Policies](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-using-identity-based-policies.html)
- [AWS CLI — SetQueueAttributes](https://docs.aws.amazon.com/cli/latest/reference/sqs/set-queue-attributes.html)
- [AWS CLI — GetQueueAttributes](https://docs.aws.amazon.com/cli/latest/reference/sqs/get-queue-attributes.html)
- [AWS CLI — SendMessage](https://docs.aws.amazon.com/cli/latest/reference/sqs/send-message.html)
- [AWS CLI — ReceiveMessage](https://docs.aws.amazon.com/cli/latest/reference/sqs/receive-message.html)
- [AWS CLI — DeleteMessage](https://docs.aws.amazon.com/cli/latest/reference/sqs/delete-message.html)
- [Amazon SQS CloudWatch Metrics](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-available-cloudwatch-metrics.html)
- [Amazon SQS Pricing](https://aws.amazon.com/sqs/pricing/)