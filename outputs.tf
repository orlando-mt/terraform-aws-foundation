# =============================================================================
#  What the application repositories need in order to reach this account.
#
#  These two ARNs go into each application repo as the secrets
#  AWS_PLAN_ROLE_ARN and AWS_APPLY_ROLE_ARN.
# =============================================================================

output "account_id" {
  description = "The account this foundation was applied to"
  value       = local.account_id
}

output "region" {
  description = "Deployment region"
  value       = var.region
}

output "github_oidc_provider_arn" {
  description = "OIDC provider for GitHub Actions. One per account."
  value       = aws_iam_openid_connect_provider.github.arn
}

output "terraform_plan_role_arn" {
  description = "Set as AWS_PLAN_ROLE_ARN in each trusted repository"
  value       = module.iam.role_arns["plan"]
}

output "terraform_apply_role_arn" {
  description = "Set as AWS_APPLY_ROLE_ARN in each trusted repository"
  value       = module.iam.role_arns["apply"]
}

output "state_bucket_name" {
  description = "The backend bucket. Created by the bootstrap script, not by Terraform."
  value       = var.state_bucket_name
}

output "trusted_subjects" {
  description = <<-DESC
    Every OIDC subject that may assume each role. Worth reading in a plan
    diff: this is the list that decides who can change the account.
  DESC
  value = {
    plan  = local.plan_subjects
    apply = local.apply_subjects
  }
}
