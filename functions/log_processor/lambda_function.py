import boto3, gzip, json, re, os

s3 = boto3.client('s3')

def handler(event, context):
    for record in event['Records']:
        bucket = record['s3']['bucket']['name']
        key = record['s3']['object']['key']

        if not key.endswith(".log") and not key.endswith(".txt"):
            continue

        obj = s3.get_object(Bucket=bucket, Key=key)
        content = obj['Body'].read().decode('utf-8').splitlines()

        total = len(content)
        errors = sum(1 for line in content if " 5" in line or " 4" in line)

        summary = {
            "file": key,
            "total_requests": total,
            "error_requests": errors
        }

        output_key = key.replace("logs/", "processed/summary-") + ".json"
        s3.put_object(
            Bucket=bucket,
            Key=output_key,
            Body=json.dumps(summary).encode('utf-8')
        )
        print(f"Processed log {key}: {summary}")
