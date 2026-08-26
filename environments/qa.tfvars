# =============================================================================
#  QA account.
#
#  Public on purpose: there are no secrets here. The only sensitive thing this
#  repo produces is the trust policy, and it is sensitive because of what it
#  ALLOWS, not because of what it reveals.
# =============================================================================

region      = "us-east-1"
environment = "qa"

github_org = "orlando-mt"

# The security boundary. Every repository here can change this AWS account.
trusted_repositories = [
  "wallet-infra",
]

# Promotion to qa goes through a GitHub environment, so its deployments have
# to be trusted on top of pushes to main.
trusted_environments = ["aws-qa"]

# Created by scripts/bootstrap-state-bucket.sh, not by Terraform.
state_bucket_name = "kordanix-tfstate-qa"
