bucket = "kordanix-tfstate-prod"
key    = "foundation.tfstate"
region = "us-east-1"

# Native S3 locking, Terraform >= 1.11. No DynamoDB table to create, which
# matters here: it would be a second thing to bootstrap by hand.
use_lockfile = true
encrypt      = true
