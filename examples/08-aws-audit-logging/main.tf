provider "aws" {
  region = var.region
}

terraform {
  required_version = ">= 1.11.0"

  backend "s3" {
    bucket       = "pipetail-examples-terraform-state"
    key          = "08-aws-audit-logging"
    region       = "eu-west-1"
    use_lockfile = true
    encrypt      = true
  }

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.57.1, < 7.0.0"
    }
  }
}

data "aws_partition" "current" {}

data "aws_caller_identity" "current" {}

data "aws_iam_role" "github_actions" {
  name = "github_actions_terraform"
}

locals {
  arn_suffix = "${var.region}:${data.aws_caller_identity.current.account_id}"

  // The cloudtrail module derives these names from name_prefix. If they drift
  // from what the module creates, the key policy stops granting the trail and
  // its log group, and creating either one fails on the key policy.
  trail_arn     = "arn:${data.aws_partition.current.partition}:cloudtrail:${local.arn_suffix}:trail/${var.name_prefix}-global-events"
  log_group_arn = "arn:${data.aws_partition.current.partition}:logs:${local.arn_suffix}:log-group:${var.name_prefix}-cloudtrail-logs"
}

resource "aws_kms_key" "main" {
  #checkov:skip=CKV_AWS_109:Only the deployment role can change permissions on this key
  #checkov:skip=CKV_AWS_111:Write access in a KMS key policy applies only to its own key
  #checkov:skip=CKV_AWS_356:KMS interprets the wildcard as this key in a key policy
  description             = "Shared KMS key"
  deletion_window_in_days = 10
  key_usage               = "ENCRYPT_DECRYPT"
  enable_key_rotation     = true
  is_enabled              = true

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "Allow key administration"
        Effect = "Allow"
        Principal = {
          AWS = [data.aws_iam_role.github_actions.arn]
        }
        Action = [
          "kms:Describe*",
          "kms:Enable*",
          "kms:List*",
          "kms:Put*",
          "kms:Update*",
          "kms:Revoke*",
          "kms:Disable*",
          "kms:Get*",
          "kms:Delete*",
          "kms:TagResource",
          "kms:UntagResource",
          "kms:ScheduleKeyDeletion",
          "kms:CancelKeyDeletion",
          "kms:RotateKeyOnDemand",
        ]
        Resource = "*"
      },
      {
        Sid    = "Allow cloudwatch log group encryption"
        Effect = "Allow"
        Principal = {
          Service = "logs.${var.region}.amazonaws.com"
        }
        Action = [
          "kms:Encrypt",
          "kms:Decrypt",
          "kms:ReEncrypt*",
          "kms:GenerateDataKey*",
          "kms:Describe*"
        ]
        Resource = "*"
        Condition = {
          ArnLike = {
            "kms:EncryptionContext:aws:logs:arn" = [local.log_group_arn]
          }
        }
      },
      {
        Sid    = "Allow cloudtrail data key generation 1"
        Effect = "Allow"
        Principal = {
          Service = "cloudtrail.amazonaws.com"
        }
        Action   = "kms:GenerateDataKey*"
        Resource = "*"
        Condition = {
          StringEquals = {
            "aws:SourceArn"                            = local.trail_arn
            "kms:EncryptionContext:aws:cloudtrail:arn" = local.trail_arn
          }
        }
      },
      {
        Sid    = "Allow cloudtrail key description"
        Effect = "Allow"
        Principal = {
          Service = "cloudtrail.amazonaws.com"
        }
        Action   = "kms:DescribeKey"
        Resource = "*"
        Condition = {
          StringEquals = {
            "aws:SourceArn" = [local.trail_arn]
          }
        }
      },
    ]
  })

  lifecycle {
    prevent_destroy = true
  }
}

module "cloudtrail" {
  source = "../../modules/cloudtrail"

  name_prefix = var.name_prefix
  kms_key_arn = aws_kms_key.main.arn
}
