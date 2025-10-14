import boto3, gzip, json, base64, os, io, re
from datetime import datetime

s3 = boto3.client('s3')
BUCKET = os.environ.get('BUCKET')

def handler(event, context):
    cw_data = event['awslogs']['data']
    compressed_payload = base64.b64decode(cw_data)
    uncompressed = gzip.decompress(compressed_payload)
    log_events = json.loads(uncompressed)

    total_requests = 0
    error_requests = 0

    for log_event in log_events['logEvents']:
        message = log_event.get('message', '')
        total_requests += 1
        if re.search(r'\s(4\d{2}|5\d{2})\s', message):
            error_requests += 1

    summary = {
        "timestamp": str(datetime.utcnow()),
        "logGroup": log_events.get('logGroup'),
        "logStream": log_events.get('logStream'),
        "total_requests": total_requests,
        "error_requests": error_requests
    }

    output_key = f"processed/summary-{datetime.utcnow().strftime('%Y%m%dT%H%M%S')}.json"
    s3.put_object(
        Bucket=BUCKET,
        Key=output_key,
        Body=json.dumps(summary).encode('utf-8')
    )

    print(f"Processed logs from {log_events.get('logStream')} — {summary}")
