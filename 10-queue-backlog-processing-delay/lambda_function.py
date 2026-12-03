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

        # Simulate an external database or API call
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