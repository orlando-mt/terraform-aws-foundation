# =============================================================================
#  Production account.
#
#  Public on purpose: there are no secrets here. The only sensitive thing this
#  repo produces is the trust policy, and it is sensitive because of what it
#  ALLOWS, not because of what it reveals.
# =============================================================================

region      = "us-east-1"
environment = "prod"

github_org = "orlando-mt"

# The security boundary. Every repository here can change this AWS account.
trusted_repositories = [
  "wallet-infra",
]

# Production applies only through a GitHub environment, which is where the
# required reviewer lives. A push to main is not sufficient authority here.
trusted_environments = ["aws-prod"]

# Created by scripts/bootstrap-state-bucket.sh, not by Terraform.
state_bucket_name = "kordanix-tfstate-prod"
