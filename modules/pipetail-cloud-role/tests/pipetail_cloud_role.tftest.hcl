mock_provider "aws" {}

variables {
  external_id           = "example-external-id-0123456789"
  portal_aws_account_id = "123456789012"
}

run "trust_policy_requires_the_external_id" {
  command = apply

  assert {
    condition     = length(jsondecode(aws_iam_role.pipetail_cloud.assume_role_policy).Statement) == 1
    error_message = "The trust policy must hold exactly one statement, so no second statement can grant assume without the external ID."
  }

  assert {
    condition     = jsondecode(aws_iam_role.pipetail_cloud.assume_role_policy).Statement[0].Principal.AWS == "arn:aws:iam::123456789012:root"
    error_message = "Only the portal account may be trusted."
  }

  assert {
    condition     = jsondecode(aws_iam_role.pipetail_cloud.assume_role_policy).Statement[0].Action == "sts:AssumeRole"
    error_message = "The trust policy must grant sts:AssumeRole only."
  }

  assert {
    condition     = jsondecode(aws_iam_role.pipetail_cloud.assume_role_policy).Statement[0].Condition.StringEquals["sts:ExternalId"] == "example-external-id-0123456789"
    error_message = "The trust policy must require the external ID with StringEquals."
  }
}

run "trust_accepts_only_the_api_and_scanner_by_default" {
  command = plan

  assert {
    condition = jsondecode(aws_iam_role.pipetail_cloud.assume_role_policy).Statement[0].Condition.ArnEquals["aws:PrincipalArn"] == [
      "arn:aws:iam::123456789012:role/pipetail-cloud-api",
      "arn:aws:iam::123456789012:role/pipetail-cloud-scanner",
    ]
    error_message = "Only the API and scanner role ARNs may match by default."
  }

  assert {
    condition = !contains(
      flatten([jsondecode(aws_iam_role.pipetail_cloud.assume_role_policy).Statement[0].Condition.ArnEquals["aws:PrincipalArn"]]),
      "arn:aws:iam::123456789012:role/example-other",
    )
    error_message = "A third role in the portal account must not match the trust condition."
  }
}

run "trust_follows_the_configured_worker" {
  command = plan

  variables {
    portal_role_names = ["example-worker"]
  }

  assert {
    condition = jsondecode(aws_iam_role.pipetail_cloud.assume_role_policy).Statement == [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { AWS = "arn:aws:iam::123456789012:root" }
      Condition = {
        ArnEquals    = { "aws:PrincipalArn" = ["arn:aws:iam::123456789012:role/example-worker"] }
        StringEquals = { "sts:ExternalId" = var.external_id }
      }
    }]
    error_message = "The configured worker and external ID must be required together."
  }
}

run "rejects_a_worker_wildcard" {
  command = plan

  variables {
    portal_role_names = ["example-worker", "example-*"]
  }

  expect_failures = [var.portal_role_names]
}

run "rejects_an_empty_portal_role_list" {
  command = plan

  variables {
    portal_role_names = []
  }

  expect_failures = [var.portal_role_names]
}

run "scan_policy_grants_only_read_actions" {
  command = apply

  assert {
    condition     = alltrue([for s in jsondecode(aws_iam_role_policy.scan_read.policy).Statement : s.Effect == "Allow" || s.Effect == "Deny"])
    error_message = "The scan policy must contain only Allow or Deny statements."
  }

  assert {
    condition = alltrue(flatten([
      for s in jsondecode(aws_iam_role_policy.scan_read.policy).Statement : [
        for a in flatten([s.Action]) : !strcontains(a, "*")
      ] if s.Effect == "Allow"
    ]))
    error_message = "The scan policy must name each action; a wildcard can grant write actions."
  }

  assert {
    condition = alltrue(flatten([
      for s in jsondecode(aws_iam_role_policy.scan_read.policy).Statement : [
        for a in flatten([s.Action]) : !can(regex("^(Put|Create|Delete|Update|Attach|Detach|Modify|Set|Tag|Untag)", split(":", a)[1]))
      ] if s.Effect == "Allow"
    ]))
    error_message = "The scan policy must not grant any Put, Create, Delete, Update, Attach, Detach, Modify, Set, Tag or Untag action."
  }

  assert {
    condition = alltrue(flatten([
      for s in jsondecode(aws_iam_role_policy.scan_read.policy).Statement : [
        for a in flatten([s.Action]) : can(regex("^(Describe|Get|List|Lookup|View|GenerateCredentialReport$)", split(":", a)[1])) || a == "apigateway:GET"
      ] if s.Effect == "Allow"
    ]))
    error_message = "Every scan action must be a Describe, Get, List, Lookup or View call (plus iam:GenerateCredentialReport and the path-scoped apigateway:GET)."
  }

  assert {
    condition = length([
      for s in jsondecode(aws_iam_role_policy.scan_read.policy).Statement : s
      if s.Effect == "Allow" && contains(flatten([s.Action]), "apigateway:GET")
    ]) == 1
    error_message = "apigateway:GET must be granted in exactly one statement."
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_iam_role_policy.scan_read.policy).Statement :
      flatten([s.Action]) == ["apigateway:GET"] && sort(flatten([s.Resource])) == sort(["arn:aws:apigateway:*::/restapis"])
      if s.Effect == "Allow" && anytrue([for a in flatten([s.Action]) : startswith(a, "apigateway:")])
    ])
    error_message = "API Gateway reads must be limited to the REST API list; any wider path can return API key values."
  }

  assert {
    condition     = aws_iam_role_policy.scan_read.role == aws_iam_role.pipetail_cloud.id
    error_message = "The scan policy must be attached to the created role."
  }
}

run "scan_read_lists_amis_and_billed_cost" {
  command = apply

  assert {
    condition = length(setsubtract(
      ["ce:GetCostAndUsage", "ec2:DescribeImages"],
      flatten([
        for s in jsondecode(aws_iam_role_policy.scan_read.policy).Statement : flatten([s.Action])
        if s.Sid == "PipetailScanRead" && s.Resource == "*"
      ])
    )) == 0
    error_message = "PipetailScanRead must grant ce:GetCostAndUsage and ec2:DescribeImages; the portal checks its advertised actions against that statement only."
  }
}

run "scan_read_detects_both_security_hubs" {
  command = apply

  assert {
    condition = length(setsubtract(
      ["securityhub:DescribeHub", "securityhub:DescribeSecurityHubV2"],
      flatten([
        for s in jsondecode(aws_iam_role_policy.scan_read.policy).Statement : flatten([s.Action])
        if s.Sid == "PipetailScanRead" && s.Resource == "*"
      ])
    )) == 0
    error_message = "PipetailScanRead must grant securityhub:DescribeHub and securityhub:DescribeSecurityHubV2; the portal checks its advertised actions against that statement only."
  }
}

run "scan_read_reads_block_public_access_state" {
  command = apply

  assert {
    condition = length(setsubtract(
      ["ec2:GetImageBlockPublicAccessState", "ec2:GetSnapshotBlockPublicAccessState"],
      flatten([
        for s in jsondecode(aws_iam_role_policy.scan_read.policy).Statement : flatten([s.Action])
        if s.Sid == "PipetailScanRead" && s.Resource == "*"
      ])
    )) == 0
    error_message = "PipetailScanRead must grant ec2:GetImageBlockPublicAccessState and ec2:GetSnapshotBlockPublicAccessState; the portal checks its advertised actions against that statement only."
  }
}

run "scan_read_reads_network_interfaces" {
  command = apply

  assert {
    condition = contains(
      flatten([
        for s in jsondecode(aws_iam_role_policy.scan_read.policy).Statement : flatten([s.Action])
        if s.Sid == "PipetailScanRead" && s.Resource == "*"
      ]),
      "ec2:DescribeNetworkInterfaces"
    )
    error_message = "PipetailScanRead must grant ec2:DescribeNetworkInterfaces; the portal checks its advertised actions against that statement only."
  }
}

run "scan_read_reads_iam_roles" {
  command = apply

  assert {
    condition = length(setsubtract(
      ["iam:GetRole", "iam:GetRolePolicy", "iam:ListAttachedRolePolicies", "iam:ListRolePolicies", "iam:ListRoles"],
      flatten([
        for s in jsondecode(aws_iam_role_policy.scan_read.policy).Statement : flatten([s.Action])
        if s.Sid == "PipetailScanRead" && s.Resource == "*"
      ])
    )) == 0
    error_message = "PipetailScanRead must grant iam:GetRole, iam:GetRolePolicy, iam:ListAttachedRolePolicies, iam:ListRolePolicies and iam:ListRoles; the portal checks its advertised actions against that statement only."
  }
}

run "exposes_the_role_name" {
  command = apply

  variables {
    role_name = "example-scan-role"
  }

  assert {
    condition     = output.role_name == "example-scan-role"
    error_message = "role_name must create the role under that name."
  }

  assert {
    condition     = output.role_arn == aws_iam_role.pipetail_cloud.arn
    error_message = "role_arn must expose the created role's ARN."
  }
}

run "rejects_an_empty_external_id" {
  command = plan

  variables {
    external_id = ""
  }

  expect_failures = [var.external_id]
}

run "rejects_a_malformed_portal_account_id" {
  command = plan

  variables {
    portal_aws_account_id = "12345"
  }

  expect_failures = [var.portal_aws_account_id]
}

run "scan_denies_data_reads" {
  command = plan

  assert {
    condition = length(setsubtract(
      [
        "amplify:GetApp",
        "amplify:GetBranch",
        "amplify:ListApps",
        "amplify:ListBranches",
        "apprunner:DescribeService",
        "athena:BatchGetQueryExecution",
        "athena:GetQueryExecution",
        "athena:GetQueryResults",
        "athena:GetQueryResultsStream",
        "autoscaling:DescribeLaunchConfigurations",
        "cloudformation:DescribeChangeSet",
        "cloudformation:DescribeStackEvents",
        "cloudformation:DescribeStacks",
        "cloudformation:GetTemplate",
        "cloudformation:ListExports",
        "codebuild:BatchGetBuilds",
        "codebuild:BatchGetProjects",
        "codebuild:BatchGetReports",
        "datapipeline:GetPipelineDefinition",
        "dynamodb:BatchGetItem",
        "dynamodb:GetItem",
        "dynamodb:GetRecords",
        "dynamodb:PartiQLSelect",
        "dynamodb:Query",
        "dynamodb:Scan",
        "ec2:DescribeInstanceAttribute",
        "ec2:DescribeLaunchTemplateVersions",
        "ec2:DescribeSpotFleetRequests",
        "ec2:DescribeSpotInstanceRequests",
        "ec2:GetConsoleOutput",
        "ec2:GetConsoleScreenshot",
        "ec2:GetLaunchTemplateData",
        "ec2:GetPasswordData",
        "ecr:BatchGetImage",
        "ecr:GetDownloadUrlForLayer",
        "ecs:DescribeTaskDefinition",
        "ecs:DescribeTasks",
        "elasticbeanstalk:DescribeConfigurationSettings",
        "glue:BatchGetJobs",
        "glue:GetConnection",
        "glue:GetConnections",
        "glue:GetJob",
        "glue:GetJobRun",
        "glue:GetJobRuns",
        "glue:GetJobs",
        "kms:Decrypt",
        "kms:ReEncryptFrom",
        "lambda:GetFunction",
        "lambda:GetFunctionConfiguration",
        "lambda:GetLayerVersion",
        "lambda:ListFunctions",
        "lambda:ListVersionsByFunction",
        "logs:FilterLogEvents",
        "logs:GetLogEvents",
        "logs:GetLogRecord",
        "logs:GetQueryResults",
        "logs:StartLiveTail",
        "logs:StartQuery",
        "logs:Unmask",
        "rds-data:BatchExecuteStatement",
        "rds-data:ExecuteSql",
        "rds-data:ExecuteStatement",
        "rds:DescribeDBClusterParameters",
        "rds:DescribeDBLogFiles",
        "rds:DescribeDBParameters",
        "rds:DownloadCompleteDBLogFile",
        "rds:DownloadDBLogFilePortion",
        "s3:GetObject*",
        "secretsmanager:BatchGetSecretValue",
        "secretsmanager:GetSecretValue",
        "sqs:ReceiveMessage",
        "ssm:GetCommandInvocation",
        "ssm:GetDocument",
        "ssm:GetParameter*",
        "ssm:ListCommandInvocations",
        "ssm:ListCommands",
        "states:DescribeExecution",
        "states:DescribeStateMachine",
        "states:DescribeStateMachineForExecution",
        "states:GetExecutionHistory",
      ],
      flatten([
        for s in jsondecode(aws_iam_role_policy.scan_read.policy).Statement : s.Action
        if s.Effect == "Deny" && try(s.Resource == "*", false) && !can(s.Condition)
      ])
    )) == 0
    error_message = "Data reads need an unconditional explicit deny across all resources."
  }

  assert {
    condition = length([
      for s in jsondecode(aws_iam_role_policy.scan_read.policy).Statement : s
      if s.Effect == "Deny" && s.Action == ["apigateway:GET"] && try(s.NotResource == ["arn:aws:apigateway:*::/restapis"], false) && !can(s.Condition)
    ]) == 1
    error_message = "Deny API Gateway reads outside the REST API collection, including stages."
  }

  assert {
    condition = alltrue(flatten([
      for s in jsondecode(aws_iam_role_policy.scan_read.policy).Statement : [
        for a in s.Action : !contains(["lambda:ListFunctions", "ec2:DescribeLaunchTemplateVersions", "budgets:DescribeBudgets"], a)
      ] if s.Effect == "Allow"
    ]))
    error_message = "Keep the allow list limited to valid scan actions."
  }

  assert {
    condition     = length(aws_iam_role_policy.scan_read.policy) <= 10240
    error_message = "The inline policy exceeds the IAM role quota."
  }
}
