#!/usr/bin/env bash
#
# Create the Terraform state bucket for one environment.
#
# This is the one resource that cannot be managed by the Terraform that uses
# it: the backend has to exist before `terraform init` can run. So it is
# created here, imperatively, and Terraform never learns it exists -- which
# also means no `terraform destroy` can ever take out the backend that every
# other repository depends on.
#
# Idempotent by design: it is safe to run on every pipeline execution. The
# bucket is only created when missing, and the settings are re-applied every
# time, so a bucket whose versioning was turned off by hand is repaired on the
# next run rather than silently drifting.
#
# Usage:
#   scripts/bootstrap-state-bucket.sh dev
#   BUCKET=my-bucket REGION=eu-west-1 scripts/bootstrap-state-bucket.sh dev
#
set -euo pipefail

ENVIRONMENT="${1:-}"
if [[ -z "$ENVIRONMENT" ]]; then
  echo "usage: $0 <dev|qa|prod>" >&2
  exit 2
fi

# An explicit environment variable beats the file. Remembered before sourcing,
# because `source` would otherwise overwrite it and the override would be
# silently ignored.
bucket_override="${BUCKET:-}"
region_override="${REGION:-}"

ENV_FILE="environments/${ENVIRONMENT}.env"
if [[ -f "$ENV_FILE" ]]; then
  # shellcheck source=/dev/null
  source "$ENV_FILE"
fi

BUCKET="${bucket_override:-${BUCKET:-}}"
REGION="${region_override:-${REGION:-us-east-1}}"

if [[ -z "$BUCKET" ]]; then
  echo "error: BUCKET is not set. Define it in $ENV_FILE or in the environment." >&2
  exit 2
fi

log() { printf '  %s\n' "$*"; }

echo "Bootstrapping state bucket for '${ENVIRONMENT}'"
log "bucket: ${BUCKET}"
log "region: ${REGION}"

# --------------------------------------------------------------------------
#  1. Create, only if missing.
# --------------------------------------------------------------------------
# `head-bucket` is the cheapest existence check, but its failure modes differ
# and the difference matters: 404 means "create it", 403 means the bucket
# exists and belongs to somebody else -- almost always a name collision, since
# the S3 namespace is global. Creating on a 403 would fail confusingly.
#
# One call, capturing both the exit code and the message: calling twice would
# be a second round trip and a chance for the two answers to disagree.
set +e
head_output=$(aws s3api head-bucket --bucket "$BUCKET" 2>&1)
head_rc=$?
set -e

if [[ $head_rc -eq 0 ]]; then
  log "exists already, skipping creation"
elif grep -qE '\(403\)|Forbidden' <<<"$head_output"; then
  echo "error: '${BUCKET}' exists but is not yours (403). S3 bucket names are" >&2
  echo "       global; pick another name in ${ENV_FILE}." >&2
  exit 1
else
  log "does not exist, creating"
  # us-east-1 is the one region that rejects a LocationConstraint. Everywhere
  # else requires it.
  if [[ "$REGION" == "us-east-1" ]]; then
    aws s3api create-bucket --bucket "$BUCKET" --region "$REGION" >/dev/null
  else
    aws s3api create-bucket --bucket "$BUCKET" --region "$REGION" \
      --create-bucket-configuration "LocationConstraint=${REGION}" >/dev/null
  fi
  aws s3api wait bucket-exists --bucket "$BUCKET"
  log "created"
fi

# --------------------------------------------------------------------------
#  2. Apply the settings every run. All of these are idempotent PUTs.
# --------------------------------------------------------------------------
# Re-applying rather than only-on-create is deliberate: it makes the script a
# repair tool as well as a creation tool.

log "versioning: enabling"
# Not optional. Terraform state is the record of what exists; without object
# versions, a corrupt write or a bad apply is unrecoverable.
aws s3api put-bucket-versioning \
  --bucket "$BUCKET" \
  --versioning-configuration Status=Enabled

log "public access: blocking all four"
aws s3api put-public-access-block \
  --bucket "$BUCKET" \
  --public-access-block-configuration \
  "BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true"

log "encryption: SSE-S3 with bucket keys"
# SSE-S3 rather than a customer managed key: a CMK would be a second thing to
# bootstrap by hand, and the bucket is already closed off by IAM. If you want
# a CMK, create it alongside the bucket and switch this to aws:kms.
aws s3api put-bucket-encryption \
  --bucket "$BUCKET" \
  --server-side-encryption-configuration '{
    "Rules": [{
      "ApplyServerSideEncryptionByDefault": { "SSEAlgorithm": "AES256" },
      "BucketKeyEnabled": true
    }]
  }'

log "ownership: bucket owner enforced, ACLs disabled"
aws s3api put-bucket-ownership-controls \
  --bucket "$BUCKET" \
  --ownership-controls 'Rules=[{ObjectOwnership=BucketOwnerEnforced}]'

log "tls: denying any request that is not over HTTPS"
# A bucket policy rather than a setting: S3 has no switch for this.
aws s3api put-bucket-policy \
  --bucket "$BUCKET" \
  --policy "$(cat <<JSON
{
  "Version": "2012-10-17",
  "Statement": [{
    "Sid": "DenyInsecureTransport",
    "Effect": "Deny",
    "Principal": "*",
    "Action": "s3:*",
    "Resource": [
      "arn:aws:s3:::${BUCKET}",
      "arn:aws:s3:::${BUCKET}/*"
    ],
    "Condition": { "Bool": { "aws:SecureTransport": "false" } }
  }]
}
JSON
)"

log "lifecycle: expiring noncurrent state versions after 90 days"
# State is written on every apply, so versions accumulate forever. 90 days is
# far longer than any realistic rollback window.
aws s3api put-bucket-lifecycle-configuration \
  --bucket "$BUCKET" \
  --lifecycle-configuration '{
    "Rules": [{
      "ID": "expire-noncurrent-state-versions",
      "Status": "Enabled",
      "Filter": {},
      "NoncurrentVersionExpiration": { "NoncurrentDays": 90 },
      "AbortIncompleteMultipartUpload": { "DaysAfterInitiation": 7 }
    }]
  }'

echo "Done. ${BUCKET} is ready to hold foundation.tfstate and every"
echo "application's state."
