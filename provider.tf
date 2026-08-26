terraform {
  # 1.11 for native S3 state locking: `use_lockfile` replaces the DynamoDB
  # table the old backend needed.
  required_version = ">= 1.11.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # 5.40 made thumbprint_list optional on aws_iam_openid_connect_provider,
      # which is what lets this repo omit it entirely.
      version = ">= 5.40"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = local.common_tags
  }
}
