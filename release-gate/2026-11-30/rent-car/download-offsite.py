# Downloads every off-site object under a prefix into a local folder, rebuilding the backup folder layout,
# exactly as the owner would before an isolated restore. Credentials come from an env file (never printed)
# or the local stand-in. Usage: python download-offsite.py <endpoint|ENVFILE> <bucket> <prefix> <dest> [key] [secret]
import os, sys, boto3
src, bucket, prefix, dest = sys.argv[1:5]
if os.path.isfile(src):
    env = dict(l.rstrip('\n').split('=', 1) for l in open(src) if '=' in l and not l.startswith('#'))
    endpoint, key, secret, region = env['OFFSITE_S3_ENDPOINT'], env['OFFSITE_S3_ACCESS_KEY_ID'], env['OFFSITE_S3_SECRET_ACCESS_KEY'], env.get('OFFSITE_S3_REGION', 'auto')
    bucket = env.get('OFFSITE_S3_BUCKET', bucket)
else:
    endpoint, key, secret, region = src, sys.argv[5], sys.argv[6], 'us-east-1'
s3 = boto3.client('s3', endpoint_url=endpoint, aws_access_key_id=key, aws_secret_access_key=secret, region_name=region)
n = 0
for page in s3.get_paginator('list_objects_v2').paginate(Bucket=bucket, Prefix=prefix):
    for o in page.get('Contents', []):
        rel = o['Key'][len(prefix):]
        if not rel or rel.endswith('/'): continue
        path = os.path.join(dest, rel); os.makedirs(os.path.dirname(path), exist_ok=True)
        s3.download_file(bucket, o['Key'], path); n += 1
print(n)
