mock_provider "aws" {}

variables {
  user_names = ["alice", "bob"]
}

run "covers_console_sessions_by_default" {
  command = apply

  assert {
    condition = alltrue([
      for s in jsondecode(aws_iam_group_policy.this.policy).Statement :
      s.Condition == { Bool = { "aws:MultiFactorAuthPresent" = "false", "aws:ViaAWSService" = "false" } }
      if contains(["DenyAllButMfaSetupWithoutMfa", "DenySetupOfOtherUsersWithoutMfa"], s.Sid)
    ])
    error_message = "The default must refuse only console sessions without MFA. An access key and a call by an AWS service must pass."
  }

  assert {
    condition     = length([for s in jsondecode(aws_iam_group_policy.this.policy).Statement : s if s.Sid == "DenyAllButMfaSetupWithoutMfa" && s.Effect == "Deny" && s.Resource == ["*"]]) == 1
    error_message = "Without MFA everything but the setup must be denied on every resource."
  }

  assert {
    condition = length(setintersection(
      ["iam:DeactivateMFADevice", "iam:DeleteVirtualMFADevice", "sts:AssumeRole"],
      one([for s in jsondecode(aws_iam_group_policy.this.policy).Statement : s.NotAction if s.Sid == "DenyAllButMfaSetupWithoutMfa"]),
    )) == 0
    error_message = "Removing a device and assuming a role must need MFA."
  }
}

run "a_member_can_set_up_the_own_user" {
  command = apply

  assert {
    condition = one([for s in jsondecode(aws_iam_group_policy.this.policy).Statement : s if s.Sid == "SetUpOwnUser"]) == {
      Sid      = "SetUpOwnUser"
      Effect   = "Allow"
      Action   = ["iam:ChangePassword", "iam:EnableMFADevice", "iam:GetMFADevice", "iam:GetUser", "iam:ListMFADevices", "iam:ResyncMFADevice"]
      Resource = ["arn:aws:iam::*:user/$${aws:username}", "arn:aws:iam::*:user/*/$${aws:username}"]
    }
    error_message = "A member without other rights must be able to set up MFA for the own user, with or without a path, and for nobody else."
  }

  assert {
    condition = length(setsubtract(
      ["iam:ChangePassword", "iam:CreateVirtualMFADevice", "iam:EnableMFADevice", "iam:ListMFADevices"],
      one([for s in jsondecode(aws_iam_group_policy.this.policy).Statement : s.NotAction if s.Sid == "DenyAllButMfaSetupWithoutMfa"]),
    )) == 0
    error_message = "The deny must spare the setup, or a new member can never sign in."
  }
}

run "an_admin_without_mfa_cannot_set_up_another_user" {
  command = apply

  assert {
    condition = one([for s in jsondecode(aws_iam_group_policy.this.policy).Statement : s.NotResource if s.Sid == "DenySetupOfOtherUsersWithoutMfa"]) == [
      "arn:aws:iam::*:user/$${aws:username}",
      "arn:aws:iam::*:user/*/$${aws:username}",
    ]
    error_message = "The deny must spare the own user only."
  }

  assert {
    condition = setsubtract(
      one([for s in jsondecode(aws_iam_group_policy.this.policy).Statement : s.NotAction if s.Sid == "DenyAllButMfaSetupWithoutMfa"]),
      flatten([for s in jsondecode(aws_iam_group_policy.this.policy).Statement : s.Action if s.Effect == "Deny" && can(s.NotResource)]),
    ) == toset(["iam:CreateVirtualMFADevice", "iam:GetAccountPasswordPolicy", "iam:ListVirtualMFADevices", "sts:GetSessionToken"])
    error_message = "Every setup action that takes a user must be denied on other users. AdministratorAccess would otherwise let a member without MFA enable a device for somebody else."
  }
}

run "an_access_key_cannot_change_mfa_devices" {
  command = apply

  assert {
    condition = one([for s in jsondecode(aws_iam_group_policy.this.policy).Statement : s if s.Sid == "DenyMfaSetupWithAccessKey"]) == {
      Sid       = "DenyMfaSetupWithAccessKey"
      Effect    = "Deny"
      Action    = ["iam:CreateVirtualMFADevice", "iam:EnableMFADevice"]
      Resource  = ["*"]
      Condition = { Null = { "aws:MultiFactorAuthPresent" = "true" } }
    }
    error_message = "A leaked access key must not be able to add an MFA device."
  }

  assert {
    condition = [
      for s in jsondecode(aws_iam_group_policy.this.policy).Statement : s.Condition
      if s.Effect == "Allow" && contains(s.Action, "iam:DeactivateMFADevice")
    ] == [{ Bool = { "aws:MultiFactorAuthPresent" = "true" } }]
    error_message = "The group may allow the removal of a device only with MFA."
  }
}

run "covers_access_keys_when_asked" {
  command = apply

  variables {
    covers_access_keys      = true
    mfa_protected_role_arns = ["arn:aws:iam::123456789012:role/admin"]
  }

  assert {
    condition = length([
      for s in jsondecode(aws_iam_group_policy.this.policy).Statement : s
      if can(s.Condition.BoolIfExists) && s.Condition == { Bool = { "aws:ViaAWSService" = "false" }, BoolIfExists = { "aws:MultiFactorAuthPresent" = "false" } }
    ]) == 3
    error_message = "All three denies must use BoolIfExists, which also matches an access key."
  }

  assert {
    condition     = one([for s in jsondecode(aws_iam_group_policy.this.policy).Statement : s.NotResource if s.Sid == "DenyRolesThatDoNotCheckMfa"]) == ["arn:aws:iam::123456789012:role/admin"]
    error_message = "Only roles whose trust policy checks MFA may be assumed with an access key."
  }

  assert {
    condition     = contains(one([for s in jsondecode(aws_iam_group_policy.this.policy).Statement : s.NotAction if s.Sid == "DenyAllButMfaSetupWithoutMfa"]), "sts:AssumeRole")
    error_message = "A CLI profile with mfa_serial must still reach the named roles."
  }

  assert {
    condition     = length(aws_iam_group_policy.this.policy) <= 5120
    error_message = "IAM rejects more than 5120 characters of inline policy on a group."
  }
}

run "exempts_no_role_without_mfa_protected_roles" {
  command = apply

  variables {
    covers_access_keys = true
  }

  assert {
    condition     = !strcontains(aws_iam_group_policy.this.policy, "sts:AssumeRole")
    error_message = "Without a role that checks MFA, assuming any role with an access key must stay denied."
  }
}

run "membership_is_exclusive_by_default" {
  command = apply

  assert {
    condition     = aws_iam_group_membership.this[0].users == toset(["alice", "bob"]) && length(aws_iam_user_group_membership.this) == 0
    error_message = "By default the group must hold exactly the named users."
  }
}

run "membership_can_leave_other_members_alone" {
  command = apply

  variables {
    exclusive_membership = false
  }

  assert {
    condition     = length(aws_iam_group_membership.this) == 0 && toset(keys(aws_iam_user_group_membership.this)) == toset(["alice", "bob"])
    error_message = "A non-exclusive membership must add the named users and never own the whole list."
  }

  assert {
    condition     = alltrue([for membership in aws_iam_user_group_membership.this : membership.groups == toset(["mfa-required"])])
    error_message = "Each user must join the group of this module only."
  }
}
