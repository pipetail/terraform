mock_provider "aws" {}
mock_provider "tls" {}

variables {
  repository_name = "example-org/example-repo"
}

run "trusts_only_the_master_branch_by_default" {
  command = apply

  assert {
    condition     = jsondecode(aws_iam_role.github_actions.assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == ["repo:example-org/example-repo:ref:refs/heads/master"]
    error_message = "Without allowed_subjects the role must trust only the master branch of the repository."
  }

  assert {
    condition     = keys(jsondecode(aws_iam_role.github_actions.assume_role_policy).Statement[0].Condition) == ["StringEquals"]
    error_message = "The trust policy must match subjects with StringEquals only. StringLike lets any branch, tag or PR assume the role."
  }

  assert {
    condition     = jsondecode(aws_iam_role.github_actions.assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:aud"] == "sts.amazonaws.com"
    error_message = "The trust policy must require the sts.amazonaws.com audience."
  }
}

run "allowed_subjects_replace_the_default" {
  command = apply

  variables {
    allowed_subjects = [
      "repo:example-org/example-repo:pull_request",
      "repo:example-org/example-repo:environment:prod",
    ]
  }

  assert {
    condition = jsondecode(aws_iam_role.github_actions.assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == [
      "repo:example-org/example-repo:pull_request",
      "repo:example-org/example-repo:environment:prod",
    ]
    error_message = "allowed_subjects must replace the master-branch default exactly, not extend it."
  }
}

run "attaches_each_managed_policy" {
  command = apply

  variables {
    managed_policy_arns = [
      "arn:aws:iam::aws:policy/ReadOnlyAccess",
      "arn:aws:iam::aws:policy/job-function/ViewOnlyAccess",
    ]
  }

  assert {
    condition     = length(aws_iam_role_policy_attachment.github_actions) == 2
    error_message = "Each managed policy ARN must get its own attachment."
  }

  assert {
    condition     = aws_iam_role_policy_attachment.github_actions["arn:aws:iam::aws:policy/ReadOnlyAccess"].role == var.role_name
    error_message = "Policy attachments must target the created role."
  }
}

run "keeps_the_pinned_github_thumbprints" {
  command = apply

  assert {
    condition = alltrue([
      contains(aws_iam_openid_connect_provider.github[0].thumbprint_list, "6938fd4d98bab03faadb97b34396831e3780aea1"),
      contains(aws_iam_openid_connect_provider.github[0].thumbprint_list, "1c58a3a8518e8759bf075b76b750d4f2df264fcd"),
    ])
    error_message = "The two GitHub OIDC thumbprints must stay pinned even when the live certificate chain returns nothing."
  }
}

run "creates_no_plan_role_by_default" {
  command = apply

  assert {
    condition     = length(aws_iam_role.plan) == 0 && output.plan_role_arn == null
    error_message = "Without enable_plan_role the module must create no plan role, so existing callers see no change."
  }
}

run "admin_role_trusts_the_named_default_branch_only" {
  command = apply

  variables {
    default_branch   = "main"
    enable_plan_role = true
  }

  assert {
    condition     = jsondecode(aws_iam_role.github_actions.assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == ["repo:example-org/example-repo:ref:refs/heads/main"]
    error_message = "The admin role must trust only the default branch, also when the plan role exists."
  }
}

run "plan_role_trusts_pull_requests_and_the_default_branch" {
  command = apply

  variables {
    enable_plan_role = true
  }

  assert {
    condition = jsondecode(aws_iam_role.plan[0].assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == [
      "repo:example-org/example-repo:pull_request",
      "repo:example-org/example-repo:ref:refs/heads/master",
    ]
    error_message = "The plan role must trust pull requests and the default branch."
  }

  assert {
    condition     = keys(jsondecode(aws_iam_role.plan[0].assume_role_policy).Statement[0].Condition) == ["StringEquals"]
    error_message = "The plan role trust must match subjects with StringEquals only."
  }

  assert {
    condition     = jsondecode(aws_iam_role.plan[0].assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:aud"] == "sts.amazonaws.com"
    error_message = "The plan role trust must require the sts.amazonaws.com audience."
  }

  assert {
    condition     = aws_iam_role_policy_attachment.plan_read_only[0].policy_arn == "arn:aws:iam::aws:policy/ReadOnlyAccess"
    error_message = "The plan role must get ReadOnlyAccess."
  }

  assert {
    condition     = length(aws_iam_role_policy.plan) == 0
    error_message = "Without state or secret inputs the plan role must get no inline policy."
  }

  assert {
    condition     = output.plan_role_arn == aws_iam_role.plan[0].arn
    error_message = "plan_role_arn must output the plan role's ARN."
  }
}

run "null_workflow_refs_keep_both_trust_conditions" {
  command = apply

  variables {
    enable_plan_role       = true
    job_workflow_refs      = null
    plan_job_workflow_refs = null
  }

  assert {
    condition = alltrue([
      for policy in [aws_iam_role.github_actions.assume_role_policy, aws_iam_role.plan[0].assume_role_policy] :
      keys(jsondecode(policy).Statement[0].Condition) == ["StringEquals"] &&
      keys(jsondecode(policy).Statement[0].Condition.StringEquals) == ["token.actions.githubusercontent.com:aud", "token.actions.githubusercontent.com:sub"]
    ])
    error_message = "With null workflow refs both roles must check only audience and subject with StringEquals."
  }
}

run "restricts_each_role_to_its_own_workflows" {
  command = apply

  variables {
    enable_plan_role = true
    job_workflow_refs = [
      "example-org/example-repo/.github/workflows/apply.yml@refs/heads/master",
      "example-org/example-repo/.github/workflows/release.yml@refs/heads/master",
    ]
    plan_job_workflow_refs = ["example-org/example-repo/.github/workflows/plan.yml@refs/pull/*/merge"]
  }

  assert {
    condition = jsondecode(aws_iam_role.github_actions.assume_role_policy).Statement[0].Condition == {
      StringEquals = {
        "token.actions.githubusercontent.com:aud"              = "sts.amazonaws.com"
        "token.actions.githubusercontent.com:sub"              = ["repo:example-org/example-repo:ref:refs/heads/master"]
        "token.actions.githubusercontent.com:job_workflow_ref" = [for ref in var.job_workflow_refs : ref]
      }
    }
    error_message = "The apply role must match the workflow refs, audience and subject exactly."
  }

  assert {
    condition = jsondecode(aws_iam_role.plan[0].assume_role_policy).Statement[0].Condition == {
      StringEquals = {
        "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
        "token.actions.githubusercontent.com:sub" = ["repo:example-org/example-repo:pull_request", "repo:example-org/example-repo:ref:refs/heads/master"]
      }
      StringLike = {
        "token.actions.githubusercontent.com:job_workflow_ref" = [for ref in var.plan_job_workflow_refs : ref]
      }
    }
    error_message = "Only the plan workflow refs may use StringLike. Audience and subjects must still match exactly."
  }
}

run "rejects_empty_workflow_lists" {
  command = plan

  variables {
    job_workflow_refs      = []
    plan_job_workflow_refs = []
  }

  expect_failures = [var.job_workflow_refs, var.plan_job_workflow_refs]
}

run "rejects_workflow_paths_without_refs" {
  command = plan

  variables {
    job_workflow_refs      = ["example-org/example-repo/.github/workflows/apply.yml"]
    plan_job_workflow_refs = ["example-org/example-repo/.github/workflows/plan.yml"]
  }

  expect_failures = [var.job_workflow_refs, var.plan_job_workflow_refs]
}

run "rejects_wildcards_in_apply_refs" {
  command = plan

  variables {
    job_workflow_refs = [
      "example-org/example-repo/.github/workflows/apply.yml@refs/heads/main",
      "example-org/example-repo/.github/workflows/apply.yml@refs/heads/*",
    ]
  }

  expect_failures = [var.job_workflow_refs]
}

run "rejects_apply_question_mark_and_plan_leading_star" {
  command = plan

  variables {
    job_workflow_refs      = ["example-org/example-repo/.github/workflows/apply.yml@refs/heads/v?"]
    plan_job_workflow_refs = ["*/.github/workflows/plan.yml@refs/pull/*/merge"]
  }

  expect_failures = [var.job_workflow_refs, var.plan_job_workflow_refs]
}

run "plan_role_reads_state_and_named_secrets_only" {
  command = apply

  variables {
    enable_plan_role            = true
    terraform_state_bucket_arns = ["arn:aws:s3:::example-terraform-state"]
    terraform_lock_table_arns   = ["arn:aws:dynamodb:eu-west-1:123456789012:table/example-terraform-lock"]
    plan_secret_arns            = ["arn:aws:secretsmanager:eu-west-1:123456789012:secret:example-AbCdEf"]
    plan_kms_key_arns           = ["arn:aws:kms:eu-west-1:123456789012:key/00000000-0000-0000-0000-000000000000"]
  }

  assert {
    condition = {
      for s in jsondecode(aws_iam_role_policy.plan[0].policy).Statement : s.Sid => s.Resource
      } == {
      StateBucketList = ["arn:aws:s3:::example-terraform-state"]
      StateRead       = ["arn:aws:s3:::example-terraform-state/*"]
      StateLockFile   = ["arn:aws:s3:::example-terraform-state/*.tflock"]
      StateLockTable  = ["arn:aws:dynamodb:eu-west-1:123456789012:table/example-terraform-lock"]
      StateLockWrite  = ["arn:aws:dynamodb:eu-west-1:123456789012:table/example-terraform-lock"]
      PlanSecrets     = ["arn:aws:secretsmanager:eu-west-1:123456789012:secret:example-AbCdEf"]
      PlanKms         = ["arn:aws:kms:eu-west-1:123456789012:key/00000000-0000-0000-0000-000000000000"]
    }
    error_message = "The plan policy must scope each grant to the state bucket, lock table, named secrets and keys."
  }

  assert {
    condition = !contains(flatten([
      for s in jsondecode(aws_iam_role_policy.plan[0].policy).Statement : s.Action if s.Sid != "StateLockFile"
    ]), "s3:PutObject")
    error_message = "The plan role may write only lock files, never the state."
  }
}

run "reuses_an_existing_provider" {
  command = apply

  variables {
    create_oidc_provider = false
    enable_plan_role     = true
  }

  override_data {
    target = data.aws_iam_openid_connect_provider.github[0]
    values = {
      arn = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
    }
  }

  assert {
    condition     = length(aws_iam_openid_connect_provider.github) == 0
    error_message = "With create_oidc_provider = false the module must not create a provider."
  }

  assert {
    condition = alltrue([
      jsondecode(aws_iam_role.github_actions.assume_role_policy).Statement[0].Principal.Federated == "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com",
      jsondecode(aws_iam_role.plan[0].assume_role_policy).Statement[0].Principal.Federated == "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com",
      output.oidc_provider_arn == "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com",
    ])
    error_message = "Both roles must trust the existing provider."
  }
}

run "plan_role_cannot_write_state_digests" {
  command = apply

  variables {
    enable_plan_role          = true
    terraform_lock_table_arns = ["arn:aws:dynamodb:eu-west-1:123456789012:table/example-terraform-lock"]
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_iam_role_policy.plan[0].policy).Statement :
      try(s.Condition["ForAllValues:StringNotLike"]["dynamodb:LeadingKeys"], []) == ["*-md5"]
      if length(setintersection(s.Action, ["dynamodb:PutItem", "dynamodb:DeleteItem"])) > 0
    ])
    error_message = "Every statement that lets the plan role write the lock table must exclude the *-md5 state digest items."
  }

  assert {
    condition = anytrue([
      for s in jsondecode(aws_iam_role_policy.plan[0].policy).Statement :
      contains(s.Action, "dynamodb:PutItem")
    ])
    error_message = "The plan role must still be able to take a lock in the lock table."
  }
}

run "plan_role_keeps_its_data_reads_by_default" {
  command = apply

  variables {
    enable_plan_role            = true
    terraform_state_bucket_arns = ["arn:aws:s3:::example-terraform-state"]
  }

  assert {
    condition     = alltrue([for s in jsondecode(aws_iam_role_policy.plan[0].policy).Statement : s.Effect == "Allow"])
    error_message = "Without plan_deny_data_reads the plan policy must hold no deny, so existing plans keep working."
  }
}

run "plan_role_is_denied_stored_data" {
  command = apply

  variables {
    enable_plan_role     = true
    plan_deny_data_reads = true
    plan_denied_actions  = ["lambda:GetFunction"]
  }

  assert {
    condition = {
      for s in jsondecode(aws_iam_role_policy.plan[0].policy).Statement : s.Sid => s.Resource if s.Effect == "Deny"
      } == {
      NoOtherSecretValues    = ["*"]
      NoOtherParameterValues = ["*"]
      NoDirectDecrypt        = ["*"]
      NoOtherObjects         = ["*"]
      NoObjectVersions       = ["*"]
      NoOtherTableItems      = ["*"]
      NoRuntimeData          = ["*"]
    }
    error_message = "Without named exceptions every deny must cover all resources."
  }

  assert {
    condition = length(setsubtract(
      ["rds:DownloadDBLogFilePortion", "rds:DownloadCompleteDBLogFile", "sqs:ReceiveMessage", "logs:GetLogEvents", "dynamodb:Scan", "dynamodb:SearchVectors", "ssm:GetCommandInvocation", "ssm:GetAutomationExecution", "ssm:DescribeAutomationExecutions", "ssm:DescribeAutomationStepExecutions", "lambda:GetFunction"],
      one([for s in jsondecode(aws_iam_role_policy.plan[0].policy).Statement : s.Action if s.Sid == "NoRuntimeData"]),
    )) == 0
    error_message = "Database logs, queued messages, log events, table scans, vector searches, command and automation output and plan_denied_actions must be denied."
  }

  assert {
    condition     = !strcontains(aws_iam_role_policy.plan[0].policy, "dynamodb:ReadDataForReplication")
    error_message = "DescribeTable needs dynamodb:ReadDataForReplication on a global table, so a deny would break its plan."
  }

  assert {
    condition = {
      for s in jsondecode(aws_iam_role_policy.plan[0].policy).Statement : s.Sid => s.Condition if contains(s.Action, "kms:Decrypt")
      } == {
      NoOtherParameterValues = { StringLike = { "kms:ViaService" = "ssm.*.amazonaws.com" } }
      NoDirectDecrypt        = { Null = { "kms:ViaService" = "true" } }
    }
    error_message = "The decrypt denies must cover SSM and direct calls only. A deny through S3 or Secrets Manager would block the state and the named secrets."
  }
}

run "plan_role_reads_only_the_named_data" {
  command = apply

  variables {
    enable_plan_role            = true
    plan_deny_data_reads        = true
    terraform_state_bucket_arns = ["arn:aws:s3:::example-terraform-state"]
    terraform_lock_table_arns   = ["arn:aws:dynamodb:eu-west-1:123456789012:table/example-terraform-lock"]
    plan_state_object_arns      = ["arn:aws:s3:::example-terraform-state/infrastructure"]
    plan_object_arns            = ["arn:aws:s3:::example-config/app.json"]
    plan_secret_arns            = ["arn:aws:secretsmanager:eu-west-1:123456789012:secret:example-AbCdEf"]
    plan_ssm_parameter_arns     = ["arn:aws:ssm:eu-west-1:123456789012:parameter/example"]
  }

  assert {
    condition = {
      for s in jsondecode(aws_iam_role_policy.plan[0].policy).Statement : s.Sid => s.NotResource if can(s.NotResource)
      } == {
      NoOtherSecretValues = ["arn:aws:secretsmanager:eu-west-1:123456789012:secret:example-AbCdEf"]
      NoOtherObjects = [
        "arn:aws:s3:::example-terraform-state/infrastructure",
        "arn:aws:s3:::example-terraform-state/infrastructure.tflock",
        "arn:aws:s3:::example-config/app.json",
      ]
      NoOtherTableItems = ["arn:aws:dynamodb:eu-west-1:123456789012:table/example-terraform-lock"]
    }
    error_message = "The denies must spare exactly the named state, lock, object, secret and table, or the plan fails."
  }

  assert {
    condition = one([
      for s in jsondecode(aws_iam_role_policy.plan[0].policy).Statement : s.Condition.StringNotLike if s.Sid == "NoOtherParameterValues"
    ]) == { "kms:EncryptionContext:PARAMETER_ARN" = ["arn:aws:ssm:eu-west-1:123456789012:parameter/example"] }
    error_message = "The named SecureString parameters must stay readable."
  }

  assert {
    condition = {
      for s in jsondecode(aws_iam_role_policy.plan[0].policy).Statement : s.Sid => s.Resource if contains(["StateRead", "StateLockFile"], s.Sid)
      } == {
      StateRead     = ["arn:aws:s3:::example-terraform-state/infrastructure"]
      StateLockFile = ["arn:aws:s3:::example-terraform-state/infrastructure.tflock"]
    }
    error_message = "plan_state_object_arns must also narrow the state read and the lock write."
  }
}

run "rejects_an_empty_state_object_list" {
  command = plan

  variables {
    plan_state_object_arns = []
  }

  expect_failures = [var.plan_state_object_arns]
}

run "trusts_both_subject_forms_with_repository_ids" {
  command = apply

  variables {
    enable_plan_role = true
    repository_ids   = { owner_id = "123456", repository_id = "456789" }
  }

  assert {
    condition = jsondecode(aws_iam_role.github_actions.assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == [
      "repo:example-org/example-repo:ref:refs/heads/master",
      "repo:example-org@123456/example-repo@456789:ref:refs/heads/master",
    ]
    error_message = "The apply role must trust the default branch in the name form and in the id form, both exactly."
  }

  assert {
    condition = jsondecode(aws_iam_role.plan[0].assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == [
      "repo:example-org/example-repo:pull_request",
      "repo:example-org@123456/example-repo@456789:pull_request",
      "repo:example-org/example-repo:ref:refs/heads/master",
      "repo:example-org@123456/example-repo@456789:ref:refs/heads/master",
    ]
    error_message = "The plan role must trust pull requests and the default branch in both forms."
  }
}

run "rejects_repository_ids_that_are_not_numbers" {
  command = plan

  variables {
    repository_ids = { owner_id = "example-org", repository_id = "*" }
  }

  expect_failures = [var.repository_ids]
}

run "apply_role_takes_only_the_named_workflows" {
  command = apply

  variables {
    enable_plan_role = true
    workflow_names   = ["terraform-apply"]
  }

  assert {
    condition = jsondecode(aws_iam_role.github_actions.assume_role_policy).Statement[0].Condition == {
      StringEquals = {
        "token.actions.githubusercontent.com:aud"      = "sts.amazonaws.com"
        "token.actions.githubusercontent.com:sub"      = ["repo:example-org/example-repo:ref:refs/heads/master"]
        "token.actions.githubusercontent.com:workflow" = ["terraform-apply"]
      }
    }
    error_message = "The apply role must check the workflow name besides audience and subject."
  }

  assert {
    condition     = !strcontains(aws_iam_role.plan[0].assume_role_policy, ":workflow")
    error_message = "workflow_names must not limit the plan role."
  }
}

run "rejects_wildcards_in_workflow_names" {
  command = plan

  variables {
    workflow_names = ["terraform-*"]
  }

  expect_failures = [var.workflow_names]
}

run "plan_role_takes_pull_requests_of_named_actors_only" {
  command = apply

  variables {
    enable_plan_role            = true
    plan_pull_request_actor_ids = ["1001", "1002"]
  }

  assert {
    condition = [for s in jsondecode(aws_iam_role.plan[0].assume_role_policy).Statement : s.Condition.StringEquals] == [
      {
        "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
        "token.actions.githubusercontent.com:sub" = ["repo:example-org/example-repo:ref:refs/heads/master"]
      },
      {
        "token.actions.githubusercontent.com:aud"      = "sts.amazonaws.com"
        "token.actions.githubusercontent.com:sub"      = ["repo:example-org/example-repo:pull_request"]
        "token.actions.githubusercontent.com:actor_id" = ["1001", "1002"]
      },
    ]
    error_message = "Pull requests must need a named actor. The default branch must stay open to every actor, or scheduled plans fail."
  }
}

run "rejects_an_empty_actor_list" {
  command = plan

  variables {
    plan_pull_request_actor_ids = []
  }

  expect_failures = [var.plan_pull_request_actor_ids]
}

run "sessions_last_one_hour_at_most" {
  command = apply

  variables {
    enable_plan_role = true
  }

  assert {
    condition     = aws_iam_role.github_actions.max_session_duration == 3600 && aws_iam_role.plan[0].max_session_duration == 3600
    error_message = "A stolen CI session must not outlive one hour."
  }
}
