import boto3, json, csv, io, datetime, os

s3 = boto3.client('s3')
BUCKET = os.environ['BUCKET']

def handler(event, context):
    prefix = 'processed/'
    resp = s3.list_objects_v2(Bucket=BUCKET, Prefix=prefix)

    total_requests = 0
    error_requests = 0

    for obj in resp.get('Contents', []):
        data = s3.get_object(Bucket=BUCKET, Key=obj['Key'])
        summary = json.loads(data['Body'].read())
        total_requests += summary.get("total_requests", 0)
        error_requests += summary.get("error_requests", 0)

    report = {
        "date": str(datetime.date.today()),
        "total_requests": total_requests,
        "error_requests": error_requests
    }

    csv_buffer = io.StringIO()
    writer = csv.DictWriter(csv_buffer, fieldnames=report.keys())
    writer.writeheader()
    writer.writerow(report)

    report_key = f"reports/daily-report-{datetime.date.today()}.csv"
    s3.put_object(Bucket=BUCKET, Key=report_key, Body=csv_buffer.getvalue())
    print(f"Generated daily report {report_key}")
