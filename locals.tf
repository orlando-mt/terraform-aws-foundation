locals {
  account_id  = data.aws_caller_identity.current.account_id
  aws_managed = "arn:aws:iam::aws:policy"

  name = "${var.project_prefix}-${var.environment}"

  common_tags = {
    Project     = var.project_prefix
    Environment = var.environment
    ManagedBy   = "terraform"
    Repo        = "terraform-aws-foundation"
    Platform    = "foundation"
  }

  oidc_provider = "token.actions.githubusercontent.com"

  # --------------------------------------------------------------- trust ----
  # This is the security boundary of the whole setup. Everything else in this
  # repo is plumbing; a mistake here hands an AWS role to a stranger.
  #
  # Two conditions, and both are load bearing:
  #
  #   aud  must be sts.amazonaws.com. Without it a token minted for any other
  #        audience -- another cloud, another service -- would be accepted.
  #
  #   sub  must be an exact list, never a wildcard over the org. The subject
  #        encodes repo, and within the repo the ref or the context. A trust
  #        policy of `repo:org/*` lets ANY repository in the org assume the
  #        role, including one somebody adds next year without thinking about
  #        this file.
  #
  # StringEquals over an explicit list, not StringLike: a wildcard here is the
  # single most common way this is got wrong.

  # A plan runs on pull requests, so it trusts the `pull_request` context.
  #
  # That is safe only because it is paired with a read-only role. GitHub gives
  # a fork's pull request a read-only token that cannot request an OIDC
  # identity, so a fork cannot reach this role at all -- but the pairing is
  # what makes the design robust rather than the token behaviour alone.
  plan_subjects = flatten([
    for repo in var.trusted_repositories : [
      "repo:${var.github_org}/${repo}:pull_request",
      "repo:${var.github_org}/${repo}:ref:refs/heads/main",
    ]
  ])

  # An apply only ever runs from main, or from a protected environment. Never
  # from a pull request: that is the whole point of the split.
  apply_subjects = flatten([
    for repo in var.trusted_repositories : concat(
      ["repo:${var.github_org}/${repo}:ref:refs/heads/main"],
      [for env in var.trusted_environments : "repo:${var.github_org}/${repo}:environment:${env}"],
    )
  ])

  plan_assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = aws_iam_openid_connect_provider.github.arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "${local.oidc_provider}:aud" = "sts.amazonaws.com"
          "${local.oidc_provider}:sub" = local.plan_subjects
        }
      }
    }]
  })

  apply_assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = aws_iam_openid_connect_provider.github.arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "${local.oidc_provider}:aud" = "sts.amazonaws.com"
          "${local.oidc_provider}:sub" = local.apply_subjects
        }
      }
    }]
  })

  # ------------------------------------------------------------ policies ----
  # State access. Both roles get this, including plan: with native S3 locking
  # (Terraform >= 1.11, no DynamoDB) a plan writes and deletes a .tflock
  # object, so a genuinely read-only role cannot even plan.
  state_access_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ListTheStateBucket"
        Effect   = "Allow"
        Action   = ["s3:ListBucket", "s3:GetBucketVersioning"]
        Resource = "arn:aws:s3:::${var.state_bucket_name}"
      },
      {
        Sid    = "ReadWriteStateAndLocks"
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:PutObject",
          "s3:DeleteObject",
        ]
        Resource = "arn:aws:s3:::${var.state_bucket_name}/*"
      },
    ]
  })

  # PowerUserAccess covers almost everything but deliberately excludes IAM,
  # and every application repo here creates IAM roles: IRSA, node roles,
  # service roles. So the gap has to be filled explicitly.
  #
  # This is the broadest thing in the repo. In a regulated environment it
  # would be scoped by path or by permissions boundary; that is a real piece
  # of work and it is not done here.
  apply_extra_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "ManageIam"
        Effect = "Allow"
        Action = [
          "iam:*Role*",
          "iam:*Policy*",
          "iam:*InstanceProfile*",
          "iam:*OpenIDConnectProvider*",
          "iam:TagRole",
          "iam:UntagRole",
          "iam:PassRole",
        ]
        Resource = "*"
      },
      {
        # Left out of PowerUserAccess, and needed by anything that encrypts.
        Sid      = "ManageKmsAndSecrets"
        Effect   = "Allow"
        Action   = ["kms:*", "secretsmanager:*"]
        Resource = "*"
      },
    ]
  })
}
