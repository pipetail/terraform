locals {
  trust_policies = {
    for name, arns in {
      admin       = var.admin_user_arns
      power_user  = var.power_user_arns
      break_glass = var.break_glass_user_arns
      } : name => jsonencode({
        Version = "2012-10-17"
        Statement = [
          {
            Effect    = "Allow"
            Action    = "sts:AssumeRole"
            Principal = { AWS = arns }
            Condition = {
              Bool = { "aws:MultiFactorAuthPresent" = "true" }
            }
          }
        ]
    })
  }

  power_user_denies = [
    for statement in [
      {
        enabled  = !var.power_user_reads_secrets
        Sid      = "DenySecretValues"
        Action   = ["secretsmanager:BatchGetSecretValue", "secretsmanager:GetSecretValue", "secretsmanager:PutResourcePolicy"]
        Resource = ["*"]
      },
      {
        enabled  = length(var.terraform_state_bucket_arns) > 0
        Sid      = "DenyTerraformState"
        Action   = ["s3:*"]
        Resource = flatten([for arn in var.terraform_state_bucket_arns : [arn, "${arn}/*"]])
      },
      {
        // An access point reaches the state bucket under an ARN of its own.
        enabled  = length(var.terraform_state_bucket_arns) > 0
        Sid      = "DenyNewAccessPoints"
        Action   = ["s3:CreateAccessPoint", "s3:CreateAccessPointForObjectLambda", "s3:CreateMultiRegionAccessPoint"]
        Resource = ["*"]
      },
      {
        enabled  = true
        Sid      = "DenyGrantingClusterAccess"
        Action   = ["eks:AssociateAccessPolicy", "eks:AssociateIdentityProviderConfig", "eks:CreateAccessEntry", "eks:UpdateAccessEntry"]
        Resource = ["*"]
      },
    ] : { Sid = statement.Sid, Effect = "Deny", Action = statement.Action, Resource = statement.Resource } if statement.enabled
  ]

  mfa_group_enabled = length(var.mfa_user_names) > 0

  mfa_protected_role_arns = concat(
    aws_iam_role.admin[*].arn,
    aws_iam_role.power_user[*].arn,
    aws_iam_role.break_glass[*].arn,
    var.mfa_protected_role_arns,
  )

  mfa_assume_role_exempt = var.mfa_covers_access_keys && length(local.mfa_protected_role_arns) > 0

  // An access key sends no aws:MultiFactorAuthPresent: Bool skips it,
  // BoolIfExists matches it. Calls that a service makes for a user send false
  // even after a sign-in with MFA, so aws:ViaAWSService exempts them.
  no_mfa = merge(
    { Bool = merge({ "aws:ViaAWSService" = "false" }, var.mfa_covers_access_keys ? {} : { "aws:MultiFactorAuthPresent" = "false" }) },
    var.mfa_covers_access_keys ? { BoolIfExists = { "aws:MultiFactorAuthPresent" = "false" } } : {},
  )
}

resource "aws_iam_role" "admin" {
  count = length(var.admin_user_arns) > 0 ? 1 : 0

  name                 = var.admin_role_name
  max_session_duration = var.max_session_duration
  assume_role_policy   = local.trust_policies.admin
}

resource "aws_iam_role_policy_attachment" "admin" {
  #checkov:skip=CKV_AWS_274:The purpose of this role is full access, for named users with MFA
  count = length(var.admin_user_arns) > 0 ? 1 : 0

  role       = aws_iam_role.admin[0].name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"
}

resource "aws_iam_role" "power_user" {
  count = length(var.power_user_arns) > 0 ? 1 : 0

  name                 = var.power_user_role_name
  max_session_duration = var.max_session_duration
  assume_role_policy   = local.trust_policies.power_user
}

resource "aws_iam_role_policy_attachment" "power_user" {
  for_each = length(var.power_user_arns) > 0 ? toset(var.power_user_policy_arns) : toset([])

  role       = aws_iam_role.power_user[0].name
  policy_arn = each.value
}

resource "aws_iam_role_policy" "power_user" {
  count = length(var.power_user_arns) > 0 ? 1 : 0

  name = "stay-below-admin"
  role = aws_iam_role.power_user[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(local.power_user_denies, [
      merge(
        {
          Sid    = "DenyOtherRoles"
          Effect = "Deny"
          Action = ["sts:AssumeRole"]
        },
        length(var.power_user_assumable_role_arns) == 0 ? { Resource = ["*"] } : { NotResource = var.power_user_assumable_role_arns },
      )
    ])
  })
}

resource "aws_iam_role" "break_glass" {
  count = length(var.break_glass_user_arns) > 0 ? 1 : 0

  name                 = var.break_glass_role_name
  max_session_duration = 3600
  assume_role_policy   = local.trust_policies.break_glass

  lifecycle {
    precondition {
      condition     = var.cloudtrail_log_group_name != null && length(var.alarm_topic_arns) > 0
      error_message = "A break-glass role needs cloudtrail_log_group_name and alarm_topic_arns, or nobody learns of its use."
    }
  }
}

resource "aws_iam_role_policy_attachment" "break_glass" {
  #checkov:skip=CKV_AWS_274:The purpose of this role is full access in an emergency, and an alarm reports each use
  count = length(var.break_glass_user_arns) > 0 ? 1 : 0

  role       = aws_iam_role.break_glass[0].name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"

  // No full access before the alarm exists.
  depends_on = [aws_cloudwatch_metric_alarm.break_glass]
}

resource "aws_cloudwatch_log_metric_filter" "break_glass" {
  count = length(var.break_glass_user_arns) > 0 ? 1 : 0

  name           = "${var.break_glass_role_name}-used"
  log_group_name = var.cloudtrail_log_group_name
  pattern        = "{ ($.requestParameters.roleArn = \"${aws_iam_role.break_glass[0].arn}\") || ($.userIdentity.sessionContext.sessionIssuer.arn = \"${aws_iam_role.break_glass[0].arn}\") }"

  metric_transformation {
    name      = "${var.break_glass_role_name}-used"
    namespace = "IAMHumanAccess"
    value     = "1"
  }
}

resource "aws_cloudwatch_metric_alarm" "break_glass" {
  count = length(var.break_glass_user_arns) > 0 ? 1 : 0

  alarm_name          = "${var.break_glass_role_name}-used"
  alarm_description   = "The role ${var.break_glass_role_name} is in use. Ask its users who took it and why. CloudTrail shows the user under AssumeRole."
  namespace           = aws_cloudwatch_log_metric_filter.break_glass[0].metric_transformation[0].namespace
  metric_name         = aws_cloudwatch_log_metric_filter.break_glass[0].metric_transformation[0].name
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = var.alarm_topic_arns
}

resource "aws_iam_group" "mfa_required" {
  count = local.mfa_group_enabled ? 1 : 0

  name = var.mfa_group_name
}

resource "aws_iam_group_membership" "mfa_required" {
  #checkov:skip=CKV2_AWS_14:The members are IAM users that the caller names
  #checkov:skip=CKV2_AWS_21:The members are IAM users that the caller names
  count = local.mfa_group_enabled ? 1 : 0

  name  = var.mfa_group_name
  group = aws_iam_group.mfa_required[0].name
  users = var.mfa_user_names

  // Members need the policy to set up MFA.
  depends_on = [aws_iam_group_policy.mfa_required]
}

resource "aws_iam_group_policy" "mfa_required" {
  count = local.mfa_group_enabled ? 1 : 0

  name  = "require-mfa"
  group = aws_iam_group.mfa_required[0].name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Sid      = "ViewAccountMfaAndPasswordRules"
          Effect   = "Allow"
          Action   = ["iam:GetAccountPasswordPolicy", "iam:ListVirtualMFADevices"]
          Resource = ["*"]
        },
        {
          Sid      = "ChangeOwnPassword"
          Effect   = "Allow"
          Action   = ["iam:ChangePassword", "iam:GetUser"]
          Resource = ["arn:aws:iam::*:user/$${aws:username}"]
        },
        {
          Sid      = "CreateMfaDevice"
          Effect   = "Allow"
          Action   = ["iam:CreateVirtualMFADevice"]
          Resource = ["arn:aws:iam::*:mfa/*"]
        },
        {
          Sid      = "ManageOwnMfaDevice"
          Effect   = "Allow"
          Action   = ["iam:DeactivateMFADevice", "iam:EnableMFADevice", "iam:GetMFADevice", "iam:ListMFADevices", "iam:ResyncMFADevice"]
          Resource = ["arn:aws:iam::*:user/$${aws:username}"]
        },
        {
          Sid    = "DenyAllButMfaSetupWithoutMfa"
          Effect = "Deny"
          NotAction = concat(
            [
              // An expired password is changed at sign-in, before MFA.
              "iam:ChangePassword",
              "iam:CreateVirtualMFADevice",
              "iam:EnableMFADevice",
              "iam:GetAccountPasswordPolicy",
              "iam:GetMFADevice",
              "iam:GetUser",
              "iam:ListMFADevices",
              "iam:ListVirtualMFADevices",
              "iam:ResyncMFADevice",
              "sts:GetSessionToken",
            ],
            local.mfa_assume_role_exempt ? ["sts:AssumeRole"] : [],
          )
          Resource  = ["*"]
          Condition = local.no_mfa
        },
        {
          Sid       = "DenyMfaSetupWithAccessKey"
          Effect    = "Deny"
          Action    = ["iam:CreateVirtualMFADevice", "iam:EnableMFADevice"]
          Resource  = ["*"]
          Condition = { Null = { "aws:MultiFactorAuthPresent" = "true" } }
        },
      ],
      [
        for arns in [local.mfa_protected_role_arns] : {
          Sid         = "DenyRolesThatDoNotCheckMfa"
          Effect      = "Deny"
          Action      = ["sts:AssumeRole"]
          NotResource = arns
          Condition   = local.no_mfa
        } if local.mfa_assume_role_exempt
      ],
    )
  })
}
