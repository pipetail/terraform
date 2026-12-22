locals {
  default_branch_subject = "repo:${var.repository_name}:ref:refs/heads/${var.default_branch}"

  // Defaults to the default branch only. Anything wider — PR runs, other
  // branches, environments — has to be named by the caller, so widening the
  // trust is a visible diff rather than a silent property of the module.
  allowed_subjects = coalesce(
    var.allowed_subjects,
    [local.default_branch_subject],
  )

  plan_allowed_subjects = coalesce(
    var.plan_allowed_subjects,
    [
      "repo:${var.repository_name}:pull_request",
      local.default_branch_subject,
    ],
  )

  oidc_provider_arn = var.create_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : data.aws_iam_openid_connect_provider.github[0].arn

  plan_state_statements = concat(
    length(var.terraform_state_bucket_arns) == 0 ? [] : [
      {
        Sid      = "StateBucketList"
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = var.terraform_state_bucket_arns
      },
      {
        Sid      = "StateRead"
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = [for arn in var.terraform_state_bucket_arns : "${arn}/*"]
      },
      {
        // The S3 backend's native lock (use_lockfile) writes and deletes a
        // <key>.tflock object next to the state; the state itself stays read-only.
        Sid      = "StateLockFile"
        Effect   = "Allow"
        Action   = ["s3:PutObject", "s3:DeleteObject"]
        Resource = [for arn in var.terraform_state_bucket_arns : "${arn}/*.tflock"]
      },
    ],
    length(var.terraform_lock_table_arns) == 0 ? [] : [
      {
        Sid      = "StateLockTable"
        Effect   = "Allow"
        Action   = ["dynamodb:DescribeTable", "dynamodb:GetItem"]
        Resource = var.terraform_lock_table_arns
      },
    ],
    length(var.terraform_lock_table_arns) == 0 ? [] : [
      {
        // The S3 backend keeps state digests (<bucket>/<key>-md5) in the same
        // table: a plan may write lock items only, never a digest.
        Sid      = "StateLockWrite"
        Effect   = "Allow"
        Action   = ["dynamodb:PutItem", "dynamodb:DeleteItem"]
        Resource = var.terraform_lock_table_arns
        Condition = {
          "ForAllValues:StringNotLike" = {
            "dynamodb:LeadingKeys" = ["*-md5"]
          }
        }
      },
    ],
    length(var.plan_secret_arns) == 0 ? [] : [
      {
        Sid      = "PlanSecrets"
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = var.plan_secret_arns
      },
    ],
    length(var.plan_kms_key_arns) == 0 ? [] : [
      {
        Sid      = "PlanKms"
        Effect   = "Allow"
        Action   = ["kms:Decrypt", "kms:GenerateDataKey"]
        Resource = var.plan_kms_key_arns
      },
    ],
  )
}

// https://github.com/aws-actions/configure-aws-credentials
resource "aws_iam_openid_connect_provider" "github" {
  count = var.create_oidc_provider ? 1 : 0

  client_id_list = [
    "sts.amazonaws.com",
  ]

  thumbprint_list = distinct(
    concat(
      [
        "6938fd4d98bab03faadb97b34396831e3780aea1",
        "1c58a3a8518e8759bf075b76b750d4f2df264fcd",
      ],
      [for certificate in data.tls_certificate.token[0].certificates : certificate.sha1_fingerprint if certificate.is_ca]
    )
  )

  url = "https://token.actions.githubusercontent.com"

  lifecycle {
    create_before_destroy = false
  }
}

data "tls_certificate" "token" {
  count = var.create_oidc_provider ? 1 : 0

  url = "https://token.actions.githubusercontent.com/.well-known/openid-configuration"
}

// An account holds one provider per URL: a second instance of this module in
// the same account looks up the provider the first one created.
data "aws_iam_openid_connect_provider" "github" {
  count = var.create_oidc_provider ? 0 : 1

  url = "https://token.actions.githubusercontent.com"
}

resource "aws_iam_role" "github_actions" {
  name = var.role_name

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = local.oidc_provider_arn
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          // StringEquals, not StringLike: a pattern here is what lets any branch,
          // tag or PR of the repo mint credentials for this role. Subjects must be
          // enumerated exactly.
          StringEquals = merge(
            {
              "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
              "token.actions.githubusercontent.com:sub" = local.allowed_subjects
            },
            var.job_workflow_refs == null ? {} : {
              "token.actions.githubusercontent.com:job_workflow_ref" = var.job_workflow_refs
            },
            var.workflow_names == null ? {} : {
              "token.actions.githubusercontent.com:workflow" = var.workflow_names
            },
          )
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "github_actions" {
  for_each = toset(var.managed_policy_arns)

  role       = aws_iam_role.github_actions.name
  policy_arn = each.value
}

// Read-only role for `terraform plan` on pull requests, so the admin role
// above never has to trust a PR run.
resource "aws_iam_role" "plan" {
  count = var.enable_plan_role ? 1 : 0

  name = var.plan_role_name

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = local.oidc_provider_arn
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = merge(
          {
            StringEquals = merge(
              {
                "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
                "token.actions.githubusercontent.com:sub" = local.plan_allowed_subjects
              },
              var.plan_workflow_names == null ? {} : {
                "token.actions.githubusercontent.com:workflow" = var.plan_workflow_names
              },
            )
          },
          var.plan_job_workflow_refs == null ? {} : {
            StringLike = {
              "token.actions.githubusercontent.com:job_workflow_ref" = var.plan_job_workflow_refs
            }
          },
        )
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "plan_read_only" {
  count = var.enable_plan_role ? 1 : 0

  role       = aws_iam_role.plan[0].name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

resource "aws_iam_role_policy" "plan" {
  count = var.enable_plan_role && length(local.plan_state_statements) > 0 ? 1 : 0

  name = "terraform-plan"
  role = aws_iam_role.plan[0].name

  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = local.plan_state_statements
  })
}
