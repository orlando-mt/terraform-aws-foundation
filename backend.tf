# Partial configuration: the bucket differs per account, so it is passed with
# -backend-config=backend/<env>.backend.hcl.
#
# The bucket itself is created by scripts/bootstrap-state-bucket.sh before this
# ever runs.
terraform {
  backend "s3" {}
}
