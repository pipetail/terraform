mock_provider "aws" {
  override_resource {
    target = aws_iam_role.admin
    values = { arn = "arn:aws:iam::123456789012:role/admin" }
  }

  override_resource {
    target = aws_iam_role.power_user
    values = { arn = "arn:aws:iam::123456789012:role/power-user" }
  }

  override_resource {
    target = aws_iam_role.break_glass
    values = { arn = "arn:aws:iam::123456789012:role/break-glass" }
  }
}

run "creates_nothing_by_default" {
  command = plan

  assert {
    condition = alltrue([
      length(aws_iam_role.admin) == 0,
      length(aws_iam_role.power_user) == 0,
      length(aws_iam_role.break_glass) == 0,
      length(aws_iam_group.mfa_required) == 0,
      length(aws_cloudwatch_metric_alarm.break_glass) == 0,
    ])
    error_message = "Without users the module must create no role, group or alarm."
  }
}

run "every_role_requires_mfa_and_names_its_users" {
  command = apply

  variables {
    admin_user_arns           = ["arn:aws:iam::123456789012:user/alice"]
    power_user_arns           = ["arn:aws:iam::123456789012:user/bob"]
    break_glass_user_arns     = ["arn:aws:iam::123456789012:user/alice", "arn:aws:iam::123456789012:user/carol"]
    cloudtrail_log_group_name = "example-cloudtrail-logs"
    alarm_topic_arns          = ["arn:aws:sns:eu-west-1:123456789012:example-alarms"]
  }

  assert {
    condition = alltrue([
      for policy in [aws_iam_role.admin[0].assume_role_policy, aws_iam_role.power_user[0].assume_role_policy, aws_iam_role.break_glass[0].assume_role_policy] :
      [for s in jsondecode(policy).Statement : s.Condition] == [{ Bool = { "aws:MultiFactorAuthPresent" = "true" } }]
    ])
    error_message = "Every trust policy must hold one statement, and it must require MFA. BoolIfExists would let in an access key without MFA."
  }

  assert {
    condition = [
      jsondecode(aws_iam_role.admin[0].assume_role_policy).Statement[0].Principal.AWS,
      jsondecode(aws_iam_role.power_user[0].assume_role_policy).Statement[0].Principal.AWS,
      jsondecode(aws_iam_role.break_glass[0].assume_role_policy).Statement[0].Principal.AWS,
      ] == [
      ["arn:aws:iam::123456789012:user/alice"],
      ["arn:aws:iam::123456789012:user/bob"],
      ["arn:aws:iam::123456789012:user/alice", "arn:aws:iam::123456789012:user/carol"],
    ]
    error_message = "Each role must trust its own users only."
  }

  assert {
    condition     = aws_iam_role_policy_attachment.admin[0].policy_arn == "arn:aws:iam::aws:policy/AdministratorAccess" && !contains(keys(aws_iam_role_policy_attachment.power_user), "arn:aws:iam::aws:policy/AdministratorAccess")
    error_message = "Only the admin and break-glass roles may get full access."
  }

  assert {
    condition     = aws_iam_role.admin[0].max_session_duration == 3600 && aws_iam_role.break_glass[0].max_session_duration == 3600
    error_message = "Sessions must last one hour by default."
  }
}

run "power_user_stays_below_admin" {
  command = apply

  variables {
    power_user_arns                = ["arn:aws:iam::123456789012:user/bob"]
    power_user_assumable_role_arns = ["arn:aws:iam::123456789012:role/deploy"]
    terraform_state_bucket_arns    = ["arn:aws:s3:::example-terraform-state"]
  }

  assert {
    condition     = alltrue([for s in jsondecode(aws_iam_role_policy.power_user[0].policy).Statement : s.Effect == "Deny"])
    error_message = "The inline policy may only take rights away."
  }

  assert {
    condition = { for s in jsondecode(aws_iam_role_policy.power_user[0].policy).Statement : s.Sid => try(s.Resource, s.NotResource) } == {
      DenySecretValues          = ["*"]
      DenyTerraformState        = ["arn:aws:s3:::example-terraform-state", "arn:aws:s3:::example-terraform-state/*"]
      DenyNewAccessPoints       = ["*"]
      DenyGrantingClusterAccess = ["*"]
      DenyOtherRoles            = ["arn:aws:iam::123456789012:role/deploy"]
    }
    error_message = "Secrets, state, cluster grants and all but the named roles must be denied."
  }

  assert {
    condition     = one([for s in jsondecode(aws_iam_role_policy.power_user[0].policy).Statement : can(s.NotResource) if s.Sid == "DenyOtherRoles"])
    error_message = "The named role must be the exception of the deny, not its target."
  }
}

run "power_user_may_read_secrets_when_asked" {
  command = apply

  variables {
    power_user_arns          = ["arn:aws:iam::123456789012:user/bob"]
    power_user_reads_secrets = true
  }

  assert {
    condition     = [for s in jsondecode(aws_iam_role_policy.power_user[0].policy).Statement : s.Sid] == ["DenyGrantingClusterAccess", "DenyOtherRoles"]
    error_message = "power_user_reads_secrets must lift only the deny on secret values, and no state bucket means no state deny."
  }
}

run "break_glass_use_raises_an_alarm" {
  command = apply

  variables {
    break_glass_user_arns     = ["arn:aws:iam::123456789012:user/alice"]
    cloudtrail_log_group_name = "example-cloudtrail-logs"
    alarm_topic_arns          = ["arn:aws:sns:eu-west-1:123456789012:example-alarms"]
  }

  assert {
    condition     = aws_cloudwatch_log_metric_filter.break_glass[0].log_group_name == "example-cloudtrail-logs" && aws_cloudwatch_log_metric_filter.break_glass[0].pattern == "{ ($.requestParameters.roleArn = \"${aws_iam_role.break_glass[0].arn}\") || ($.userIdentity.sessionContext.sessionIssuer.arn = \"${aws_iam_role.break_glass[0].arn}\") }"
    error_message = "The filter must match a call that assumes the role and any call made with it."
  }

  assert {
    condition = alltrue([
      aws_cloudwatch_metric_alarm.break_glass[0].metric_name == aws_cloudwatch_log_metric_filter.break_glass[0].metric_transformation[0].name,
      aws_cloudwatch_metric_alarm.break_glass[0].namespace == aws_cloudwatch_log_metric_filter.break_glass[0].metric_transformation[0].namespace,
      aws_cloudwatch_metric_alarm.break_glass[0].threshold == 1,
      aws_cloudwatch_metric_alarm.break_glass[0].alarm_actions == toset(["arn:aws:sns:eu-west-1:123456789012:example-alarms"]),
    ])
    error_message = "One use must be enough to reach the topics."
  }
}

run "refuses_break_glass_without_an_alarm" {
  command = plan

  variables {
    break_glass_user_arns = ["arn:aws:iam::123456789012:user/alice"]
  }

  expect_failures = [aws_iam_role.break_glass]
}

run "group_covers_console_sessions_by_default" {
  command = apply

  variables {
    mfa_user_names = ["alice", "bob"]
  }

  assert {
    condition = one([for s in jsondecode(aws_iam_group_policy.mfa_required[0].policy).Statement : s.Condition if s.Sid == "DenyAllButMfaSetupWithoutMfa"]) == {
      Bool = { "aws:MultiFactorAuthPresent" = "false", "aws:ViaAWSService" = "false" }
    }
    error_message = "The default must refuse only console sessions without MFA. An access key and a call by an AWS service must pass."
  }

  assert {
    condition = length(setsubtract(
      ["iam:CreateVirtualMFADevice", "iam:EnableMFADevice", "iam:ListMFADevices", "iam:GetUser", "iam:ChangePassword"],
      one([for s in jsondecode(aws_iam_group_policy.mfa_required[0].policy).Statement : s.NotAction if s.Sid == "DenyAllButMfaSetupWithoutMfa"]),
    )) == 0
    error_message = "A member without a device must be able to set one up, or nobody new can sign in."
  }

  assert {
    condition = length(setintersection(
      ["iam:DeactivateMFADevice", "iam:DeleteVirtualMFADevice", "sts:AssumeRole"],
      one([for s in jsondecode(aws_iam_group_policy.mfa_required[0].policy).Statement : s.NotAction if s.Sid == "DenyAllButMfaSetupWithoutMfa"]),
    )) == 0
    error_message = "Removing a device and assuming a role must need MFA."
  }

  assert {
    condition = one([for s in jsondecode(aws_iam_group_policy.mfa_required[0].policy).Statement : s if s.Sid == "DenyMfaSetupWithAccessKey"]) == {
      Sid       = "DenyMfaSetupWithAccessKey"
      Effect    = "Deny"
      Action    = ["iam:CreateVirtualMFADevice", "iam:EnableMFADevice"]
      Resource  = ["*"]
      Condition = { Null = { "aws:MultiFactorAuthPresent" = "true" } }
    }
    error_message = "A leaked access key must not be able to add an MFA device."
  }

  assert {
    condition     = aws_iam_group_membership.mfa_required[0].users == toset(["alice", "bob"])
    error_message = "The group must hold exactly the named users."
  }

  assert {
    condition     = strcontains(aws_iam_group_policy.mfa_required[0].policy, "user/$${aws:username}")
    error_message = "Members may manage only their own user."
  }
}

run "group_covers_access_keys_when_asked" {
  command = apply

  variables {
    admin_user_arns         = ["arn:aws:iam::123456789012:user/alice"]
    mfa_user_names          = ["alice"]
    mfa_covers_access_keys  = true
    mfa_protected_role_arns = ["arn:aws:iam::210987654321:role/admin"]
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_iam_group_policy.mfa_required[0].policy).Statement :
      s.Condition == { Bool = { "aws:ViaAWSService" = "false" }, BoolIfExists = { "aws:MultiFactorAuthPresent" = "false" } }
      if contains(["DenyAllButMfaSetupWithoutMfa", "DenyRolesThatDoNotCheckMfa"], s.Sid)
    ])
    error_message = "BoolIfExists is what makes the deny match an access key."
  }

  assert {
    condition     = one([for s in jsondecode(aws_iam_group_policy.mfa_required[0].policy).Statement : s.NotResource if s.Sid == "DenyRolesThatDoNotCheckMfa"]) == [aws_iam_role.admin[0].arn, "arn:aws:iam::210987654321:role/admin"]
    error_message = "Only roles whose trust policy checks MFA may be assumed with an access key."
  }

  assert {
    condition     = contains(one([for s in jsondecode(aws_iam_group_policy.mfa_required[0].policy).Statement : s.NotAction if s.Sid == "DenyAllButMfaSetupWithoutMfa"]), "sts:AssumeRole")
    error_message = "A CLI profile with mfa_serial must still reach the roles."
  }
}

run "group_exempts_no_role_without_mfa_protected_roles" {
  command = apply

  variables {
    mfa_user_names         = ["alice"]
    mfa_covers_access_keys = true
  }

  assert {
    condition     = !strcontains(aws_iam_group_policy.mfa_required[0].policy, "sts:AssumeRole")
    error_message = "Without a role that checks MFA, assuming any role with an access key must stay denied."
  }
}

run "refuses_principals_that_are_not_single_users" {
  command = plan

  variables {
    admin_user_arns       = ["arn:aws:iam::123456789012:root"]
    power_user_arns       = ["arn:aws:iam::123456789012:role/ci"]
    break_glass_user_arns = ["arn:aws:iam::123456789012:user/*"]
  }

  expect_failures = [var.admin_user_arns, var.power_user_arns, var.break_glass_user_arns]
}
