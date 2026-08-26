# =============================================================================
#  Account foundation: the OIDC trust between GitHub and this AWS account, and
#  the two roles the application pipelines assume.
#
#  The state bucket is NOT here. It cannot be: the backend has to exist before
#  `terraform init` can run. It is created by scripts/bootstrap-state-bucket.sh
#  and Terraform never learns it exists -- which also means no `destroy` in
#  this repo can take out the backend every other repository depends on.
# =============================================================================

data "aws_caller_identity" "current" {}

# -----------------------------------------------------------------------------
#  The OIDC provider. One per account.
# -----------------------------------------------------------------------------

resource "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"

  # The audience GitHub puts in the token when a workflow requests one for AWS.
  client_id_list = ["sts.amazonaws.com"]

  # No thumbprint_list on purpose. Since July 2024 IAM trusts the root CA
  # anchoring the IdP's certificate and retrieves the thumbprint itself, so a
  # hardcoded one is inert -- and a hardcoded thumbprint that nobody refreshes
  # is a well known way to wake up to a broken pipeline. It is still required
  # for self-signed or unusual CAs, which GitHub is not.
  #
  # Requires a reasonably recent AWS provider; see provider.tf.

  tags = local.common_tags
}

# -----------------------------------------------------------------------------
#  The two roles. Split because they need very different power.
# -----------------------------------------------------------------------------

module "iam" {
  source = "git::https://github.com/orlando-mt/terraform-aws-iam.git?ref=v1.0.0"

  roles = {
    plan = {
      name               = "${local.name}-terraform-plan"
      description        = "Read-only role assumed by pull request pipelines"
      assume_role_policy = local.plan_assume_role_policy
      # A plan is minutes, not an hour. A short session limits how long a
      # leaked token is worth anything.
      max_session_duration = 3600
    }

    apply = {
      name                 = "${local.name}-terraform-apply"
      description          = "Role assumed by pipelines merging to main"
      assume_role_policy   = local.apply_assume_role_policy
      max_session_duration = 3600
    }
  }

  custom_policies = {
    # A plan reads the world, but it also WRITES to the state bucket: with
    # native S3 locking it puts and deletes a .tflock file, and it refreshes
    # state. Read-only AWS access is not enough on its own.
    state_access = {
      name        = "${local.name}-terraform-state-access"
      description = "Read and lock the Terraform state bucket"
      policy      = local.state_access_policy
    }

    apply_extra = {
      name        = "${local.name}-terraform-apply-extra"
      description = "What PowerUserAccess does not cover: IAM and account settings"
      policy      = local.apply_extra_policy
    }
  }

  custom_policy_attachments = {
    plan_state  = { role_key = "plan", policy_key = "state_access" }
    apply_state = { role_key = "apply", policy_key = "state_access" }
    apply_iam   = { role_key = "apply", policy_key = "apply_extra" }
  }

  policy_attachments = {
    # A plan needs to read every service it might touch. ReadOnlyAccess is
    # broad, but it is broad in the one direction that cannot change anything.
    plan_readonly = {
      role_key   = "plan"
      policy_arn = "${local.aws_managed}/ReadOnlyAccess"
    }
    apply_poweruser = {
      role_key   = "apply"
      policy_arn = "${local.aws_managed}/PowerUserAccess"
    }
  }

  common_tags = local.common_tags
}
