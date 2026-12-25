locals {
  repository_subject_names = concat(
    [var.repository_name],
    [for ids in var.repository_ids[*] : join("/", [
      "${split("/", var.repository_name)[0]}@${ids.owner_id}",
      "${split("/", var.repository_name)[1]}@${ids.repository_id}",
    ])],
  )

  default_branch_subjects = [for name in local.repository_subject_names : "repo:${name}:ref:refs/heads/${var.default_branch}"]

  // Defaults to the default branch only. Anything wider — PR runs, other
  // branches, environments — has to be named by the caller, so widening the
  // trust is a visible diff rather than a silent property of the module.
  allowed_subjects = coalesce(
    var.allowed_subjects,
    local.default_branch_subjects,
  )

  plan_allowed_subjects = coalesce(
    var.plan_allowed_subjects,
    concat(
      [for name in local.repository_subject_names : "repo:${name}:pull_request"],
      local.default_branch_subjects,
    ),
  )

  plan_gated_subjects = [
    for subject in local.plan_allowed_subjects : subject
    if var.plan_pull_request_actor_ids != null && can(regex(":pull_request(:|$)", subject))
  ]

  plan_trusts = [
    for trust in [
      {
        subjects = [for subject in local.plan_allowed_subjects : subject if !contains(local.plan_gated_subjects, subject)]
        claims   = {}
      },
      {
        subjects = local.plan_gated_subjects
        claims   = { "token.actions.githubusercontent.com:actor_id" = var.plan_pull_request_actor_ids }
      },
    ] : trust if length(trust.subjects) > 0
  ]

  oidc_provider_arn = var.create_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : data.aws_iam_openid_connect_provider.github[0].arn

  plan_state_object_arns = coalesce(
    var.plan_state_object_arns,
    [for arn in var.terraform_state_bucket_arns : "${arn}/*"],
  )

  plan_lock_object_arns = [for arn in local.plan_state_object_arns : "${arn}.tflock"]

  plan_readable_object_arns = concat(
    local.plan_state_object_arns,
    local.plan_lock_object_arns,
    var.plan_object_arns,
  )

  // An action that a resource refresh calls would fail every plan here.
  plan_runtime_data_actions = [
    "codebuild:BatchGetBuildBatches",
    "codebuild:BatchGetBuilds",
    "dynamodb:BatchGetItem",
    "dynamodb:GetRecords",
    "dynamodb:PartiQLSelect",
    "dynamodb:Query",
    "dynamodb:Scan",
    "dynamodb:SearchVectors",
    "ec2:GetConsoleOutput",
    "ec2:GetConsoleScreenshot",
    "ecs:DescribeTasks",
    "kinesis:GetRecords",
    "kinesis:SubscribeToShard",
    "logs:FilterLogEvents",
    "logs:GetLogEvents",
    "logs:GetLogRecord",
    "logs:GetQueryResults",
    "logs:StartLiveTail",
    "logs:StartQuery",
    "rds:DownloadCompleteDBLogFile",
    "rds:DownloadDBLogFilePortion",
    // A receive also hides the message from the queue's own consumer.
    "sqs:ReceiveMessage",
    "ssm:DescribeAutomationExecutions",
    "ssm:DescribeAutomationStepExecutions",
    "ssm:GetAutomationExecution",
    "ssm:GetCommandInvocation",
    "ssm:ListCommandInvocations",
    "states:DescribeExecution",
    "states:GetActivityTask",
    "states:GetExecutionHistory",
  ]

  plan_deny_statements = [
    for statement in [
      merge(
        {
          Sid    = "NoOtherSecretValues"
          Effect = "Deny"
          Action = ["secretsmanager:GetSecretValue"]
        },
        length(var.plan_secret_arns) == 0 ? { Resource = ["*"] } : { NotResource = var.plan_secret_arns },
      ),
      {
        // SSM decrypts a SecureString with the caller's kms:Decrypt and passes
        // the parameter ARN as encryption context.
        Sid      = "NoOtherParameterValues"
        Effect   = "Deny"
        Action   = ["kms:Decrypt"]
        Resource = ["*"]
        Condition = merge(
          { StringLike = { "kms:ViaService" = "ssm.*.amazonaws.com" } },
          length(var.plan_ssm_parameter_arns) == 0 ? {} : {
            StringNotLike = { "kms:EncryptionContext:PARAMETER_ARN" = var.plan_ssm_parameter_arns }
          },
        )
      },
      {
        // GetParameter without decryption returns the ciphertext, which a
        // direct Decrypt would open past the statement above.
        Sid       = "NoDirectDecrypt"
        Effect    = "Deny"
        Action    = ["kms:Decrypt"]
        Resource  = ["*"]
        Condition = { Null = { "kms:ViaService" = "true" } }
      },
      merge(
        {
          Sid    = "NoOtherObjects"
          Effect = "Deny"
          Action = ["s3:GetObject"]
        },
        length(local.plan_readable_object_arns) == 0 ? { Resource = ["*"] } : { NotResource = local.plan_readable_object_arns },
      ),
      {
        // An old state version can hold a secret that has since left the state.
        Sid      = "NoObjectVersions"
        Effect   = "Deny"
        Action   = ["s3:GetObjectVersion"]
        Resource = ["*"]
      },
      merge(
        {
          Sid    = "NoOtherTableItems"
          Effect = "Deny"
          Action = ["dynamodb:GetItem"]
        },
        length(var.terraform_lock_table_arns) == 0 ? { Resource = ["*"] } : { NotResource = var.terraform_lock_table_arns },
      ),
      {
        Sid      = "NoRuntimeData"
        Effect   = "Deny"
        Action   = concat(local.plan_runtime_data_actions, var.plan_denied_actions)
        Resource = ["*"]
      },
    ] : statement if var.plan_deny_data_reads
  ]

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
        Resource = local.plan_state_object_arns
      },
      {
        // The S3 backend's native lock (use_lockfile) writes and deletes a
        // <key>.tflock object next to the state; the state itself stays read-only.
        Sid      = "StateLockFile"
        Effect   = "Allow"
        Action   = ["s3:PutObject", "s3:DeleteObject"]
        Resource = local.plan_lock_object_arns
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
    local.plan_deny_statements,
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
  name                 = var.role_name
  max_session_duration = 3600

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

  name                 = var.plan_role_name
  max_session_duration = 3600

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      for trust in local.plan_trusts : {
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
                "token.actions.githubusercontent.com:sub" = trust.subjects
              },
              trust.claims,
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
