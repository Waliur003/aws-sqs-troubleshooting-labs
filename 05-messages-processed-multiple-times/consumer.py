import argparse
import json
from datetime import datetime, timezone
from decimal import Decimal

import boto3
from botocore.exceptions import ClientError


def serialize(value):
    if isinstance(value, Decimal):
        return int(value) if value % 1 == 0 else float(value)
    raise TypeError(f"Unsupported type: {type(value)}")


def main():
    parser = argparse.ArgumentParser()

    parser.add_argument("--queue-url", required=True)
    parser.add_argument("--table", required=True)
    parser.add_argument("--region", default="us-east-1")
    parser.add_argument("--mode", choices=["unsafe", "safe"], required=True)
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

        # Deliberately unsafe: every delivery applies the operation.
        response = dynamodb.update_item(
            TableName=args.table,
            Key={"pk": {"S": "COUNTER#UNSAFE"}},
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

        # Atomic transaction:
        # 1. Create unique completed-order marker.
        # 2. Increment the business-operation counter.
        # Both succeed together, or neither is committed.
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

            # A transaction failure is not automatically a duplicate.
            # Confirm that the completed-order marker exists.
            existing = dynamodb.get_item(
                TableName=args.table,
                Key={
                    "pk": {
                        "S": f"ORDER#{order_id}"
                    }
                },
                ConsistentRead=True,
            ).get("Item")

            if not existing or existing.get("status", {}).get("S") != "COMPLETED":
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

    # Only acknowledge after successful processing
    # or after confirming the operation was already completed.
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