locals {
  // aws:username leaves out the path of the user. The second form covers it.
  own_user_arns = ["arn:aws:iam::*:user/$${aws:username}", "arn:aws:iam::*:user/*/$${aws:username}"]

  own_user_setup_actions = [
    "iam:ChangePassword",
    "iam:EnableMFADevice",
    "iam:GetMFADevice",
    "iam:GetUser",
    "iam:ListMFADevices",
    "iam:ResyncMFADevice",
  ]

  assume_role_exempt = var.covers_access_keys && length(var.mfa_protected_role_arns) > 0

  // An access key sends no aws:MultiFactorAuthPresent: Bool skips it,
  // BoolIfExists matches it. Calls that a service makes for a user send false
  // even after a sign-in with MFA, so aws:ViaAWSService exempts them.
  no_mfa = merge(
    { Bool = merge({ "aws:ViaAWSService" = "false" }, var.covers_access_keys ? {} : { "aws:MultiFactorAuthPresent" = "false" }) },
    var.covers_access_keys ? { BoolIfExists = { "aws:MultiFactorAuthPresent" = "false" } } : {},
  )
}

resource "aws_iam_group" "this" {
  name = var.group_name
}

resource "aws_iam_group_membership" "this" {
  #checkov:skip=CKV2_AWS_14:The members are IAM users that the caller names
  #checkov:skip=CKV2_AWS_21:The members are IAM users that the caller names
  count = var.exclusive_membership ? 1 : 0

  name  = var.group_name
  group = aws_iam_group.this.name
  users = var.user_names

  // Members need the policy to set up MFA.
  depends_on = [aws_iam_group_policy.this]
}

resource "aws_iam_user_group_membership" "this" {
  for_each = var.exclusive_membership ? toset([]) : toset(var.user_names)

  user   = each.value
  groups = [aws_iam_group.this.name]

  // Members need the policy to set up MFA.
  depends_on = [aws_iam_group_policy.this]
}

resource "aws_iam_group_policy" "this" {
  name  = "require-mfa"
  group = aws_iam_group.this.name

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
          Sid      = "CreateMfaDevice"
          Effect   = "Allow"
          Action   = ["iam:CreateVirtualMFADevice"]
          Resource = ["arn:aws:iam::*:mfa/*"]
        },
        {
          Sid      = "SetUpOwnUser"
          Effect   = "Allow"
          Action   = local.own_user_setup_actions
          Resource = local.own_user_arns
        },
        {
          Sid       = "RemoveOwnMfaDeviceWithMfa"
          Effect    = "Allow"
          Action    = ["iam:DeactivateMFADevice"]
          Resource  = local.own_user_arns
          Condition = { Bool = { "aws:MultiFactorAuthPresent" = "true" } }
        },
        {
          Sid    = "DenyAllButMfaSetupWithoutMfa"
          Effect = "Deny"
          NotAction = concat(
            local.own_user_setup_actions,
            ["iam:CreateVirtualMFADevice", "iam:GetAccountPasswordPolicy", "iam:ListVirtualMFADevices", "sts:GetSessionToken"],
            local.assume_role_exempt ? ["sts:AssumeRole"] : [],
          )
          Resource  = ["*"]
          Condition = local.no_mfa
        },
        {
          // AdministratorAccess allows the setup actions on every user.
          Sid         = "DenySetupOfOtherUsersWithoutMfa"
          Effect      = "Deny"
          Action      = local.own_user_setup_actions
          NotResource = local.own_user_arns
          Condition   = local.no_mfa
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
        for arns in [var.mfa_protected_role_arns] : {
          Sid         = "DenyRolesThatDoNotCheckMfa"
          Effect      = "Deny"
          Action      = ["sts:AssumeRole"]
          NotResource = arns
          Condition   = local.no_mfa
        } if local.assume_role_exempt
      ],
    )
  })
}
