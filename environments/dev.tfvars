# =============================================================================
#  Development account.
#
#  Public on purpose: there are no secrets here. The only sensitive thing this
#  repo produces is the trust policy, and it is sensitive because of what it
#  ALLOWS, not because of what it reveals.
# =============================================================================

region      = "us-east-1"
environment = "dev"

github_org = "orlando-mt"

# The security boundary. Every repository here can change this AWS account.
trusted_repositories = [
  "wallet-infra",
]

# GitHub environments whose deployments may apply. Empty in dev: a merge to
# main is enough, there is nothing here worth a second pair of eyes.
trusted_environments = []

# Created by scripts/bootstrap-state-bucket.sh, not by Terraform.
state_bucket_name = "kordanix-tfstate-dev"
