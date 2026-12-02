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