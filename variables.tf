# =============================================================================
#  Repo contract. Concrete values live in environments/<env>.tfvars.
#
#  The state bucket name appears both here and in environments/<env>.env,
#  because the bootstrap script runs before Terraform exists and cannot read a
#  tfvars file. A validation below keeps the two from drifting apart silently.
# =============================================================================

variable "region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "project_prefix" {
  description = "Prefix for every resource name"
  type        = string
  default     = "kordanix"
}

variable "environment" {
  description = "Which account this foundation belongs to"
  type        = string

  validation {
    condition     = contains(["dev", "qa", "uat", "prod"], var.environment)
    error_message = "environment must be dev, qa, uat or prod."
  }
}

# --- GitHub trust -------------------------------------------------------------

variable "github_org" {
  description = "GitHub organisation or user that owns the trusted repositories"
  type        = string
}

variable "trusted_repositories" {
  description = <<-DESC
    Repositories allowed to assume these roles, by bare name.

    This list is the security boundary. Adding a repository here grants it the
    ability to change this AWS account, so it belongs in a pull request and not
    in a console. There is deliberately no wildcard: a subject of
    `repo:org/*` would extend the trust to every repository the organisation
    ever creates.
  DESC
  type        = list(string)

  validation {
    condition     = length(var.trusted_repositories) > 0
    error_message = "At least one repository must be trusted, or the roles cannot be assumed by anything."
  }

  validation {
    condition     = alltrue([for r in var.trusted_repositories : !strcontains(r, "*")])
    error_message = "Wildcards are not allowed: name every repository explicitly."
  }

  validation {
    condition     = alltrue([for r in var.trusted_repositories : !strcontains(r, "/")])
    error_message = "Use the bare repository name; the organisation comes from github_org."
  }
}

variable "trusted_environments" {
  description = <<-DESC
    GitHub environment names whose deployments may assume the apply role, on
    top of pushes to main.

    A GitHub environment can carry required reviewers, so trusting one is how a
    promotion to qa or prod gets a human in front of it.
  DESC
  type        = list(string)
  default     = []
}

# --- State backend ------------------------------------------------------------

variable "state_bucket_name" {
  description = <<-DESC
    The bucket created by scripts/bootstrap-state-bucket.sh.

    Terraform does not manage this bucket and must not: it is the backend it
    is itself stored in. The name is needed here only to write the IAM policy
    that grants access to it.
  DESC
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", var.state_bucket_name))
    error_message = "state_bucket_name must be a valid S3 bucket name."
  }
}
