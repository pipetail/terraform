mock_provider "aws" {}

run "trust_policy_allows_one_role_with_the_session_name" {
  command = apply

  variables {
    principal_arn = "arn:aws:iam::123456789012:role/example-agent"
  }

  assert {
    condition     = length(jsondecode(aws_iam_role.investigation.assume_role_policy).Statement) == 1
    error_message = "The trust policy must hold exactly one statement, so no second statement can grant assume without the session name."
  }

  assert {
    condition     = jsondecode(aws_iam_role.investigation.assume_role_policy).Statement[0].Effect == "Allow"
    error_message = "The trust statement must be an Allow."
  }

  assert {
    condition     = jsondecode(aws_iam_role.investigation.assume_role_policy).Statement[0].Principal.AWS == "arn:aws:iam::123456789012:role/example-agent"
    error_message = "Only principal_arn may be trusted."
  }

  assert {
    condition     = jsondecode(aws_iam_role.investigation.assume_role_policy).Statement[0].Action == "sts:AssumeRole"
    error_message = "The trust policy must grant sts:AssumeRole only."
  }

  assert {
    condition     = jsondecode(aws_iam_role.investigation.assume_role_policy).Statement[0].Condition.StringEquals["sts:RoleSessionName"] == "gate-host-agent"
    error_message = "The trust policy must require the session name gate-host-agent with StringEquals."
  }

  assert {
    condition     = aws_iam_role.investigation.max_session_duration == 3600
    error_message = "The role session must last at most one hour."
  }
}

run "defaults_to_the_gate_host_agent_role" {
  command = plan

  assert {
    condition     = jsondecode(aws_iam_role.investigation.assume_role_policy).Statement[0].Principal.AWS == "arn:aws:iam::680177765279:role/gate-host-agent"
    error_message = "The default principal must be the gate host agent role."
  }

  assert {
    condition     = aws_iam_role.investigation.name == "pipetailInvestigation"
    error_message = "The default role name must be pipetailInvestigation."
  }
}

run "limits_investigation_reads" {
  command = apply

  assert {
    condition     = aws_iam_role_policy.investigation_reads.name == "PipetailInvestigationDenyDataReads"
    error_message = "Renaming the inline policy can remove the deny before ReadOnlyAccess detaches during an upgrade."
  }

  assert {
    condition     = aws_iam_role_policy.investigation_reads.role == aws_iam_role.investigation.id
    error_message = "Attach the inline policy to the investigation role."
  }

  assert {
    condition     = length(aws_iam_role_policy.investigation_reads.policy) <= 10240
    error_message = "The inline policy exceeds the IAM role quota."
  }

  assert {
    condition = length(setsubtract(
      [
        "acm:DescribeCertificate",
        "acm:ListCertificates",
        "cloudfront:ListCachePolicies",
        "cloudfront:ListDistributionsByCachePolicyId",
        "cloudfront:ListInvalidations",
        "cloudtrail:LookupEvents",
        "cloudwatch:DescribeAlarmHistory",
        "ec2:DescribeVpcEndpoints",
        "elasticache:DescribeCacheClusters",
        "elasticache:DescribeReplicationGroups",
        "elasticloadbalancing:DescribeLoadBalancerAttributes",
        "elasticloadbalancing:DescribeTargetGroupAttributes",
        "elasticloadbalancing:DescribeListenerAttributes",
        "events:ListRules",
        "events:ListEventBuses",
        "health:DescribeEvents",
        "lambda:GetAccountSettings",
        "lambda:GetFunctionConcurrency",
        "lambda:ListEventSourceMappings",
        "logs:GetQueryResults",
        "logs:StartQuery",
        "logs:StopQuery",
        "route53:ListHostedZones",
        "route53:ListResourceRecordSets",
        "sns:GetTopicAttributes",
        "sns:ListTopics",
        "tag:GetResources",
        "cloudwatch:GetMetricData", "logs:DescribeLogGroups", "logs:DescribeLogStreams",
        "logs:GetLogEvents", "logs:FilterLogEvents", "ec2:DescribeInstances",
        "ecs:DescribeServices", "eks:DescribeCluster", "s3:ListBucket",
        "ssm:DescribeParameters", "secretsmanager:DescribeSecret", "kms:DescribeKey",
        "dynamodb:DescribeTable", "rds:DescribeDBInstances", "sqs:GetQueueAttributes",
        "lambda:ListAliases", "ecr:DescribeRepositories", "states:ListStateMachines",
      ],
      flatten([for s in jsondecode(aws_iam_role_policy.investigation_reads.policy).Statement : s.Action if s.Effect == "Allow" && try(s.Resource == "*", false)])
    )) == 0
    error_message = "Investigations need log events, metrics and resource inventory."
  }

  assert {
    condition = length(setintersection(
      [
        "cloudfront:ListDistributions", "cloudfront:GetDistribution", "cloudfront:GetDistributionConfig",
        "events:ListTargetsByRule", "ecs:DescribeTasks",
        "amplify:ListApps", "lambda:ListFunctions", "ecs:DescribeTaskDefinition", "amplify:GetApp",
        "amplify:ListBranches", "ec2:DescribeLaunchTemplateVersions", "logs:Unmask",
        "eks:AccessKubernetesApi", "ssm:SendCommand", "ssm:StartSession", "sts:AssumeRole", "sts:GetFederationToken",
        "amplify:GetBackendEnvironment",
        "amplify:GetBranch",
        "appconfig:GetConfiguration",
        "appconfig:GetHostedConfigurationVersion",
        "appconfig:GetLatestConfiguration",
        "athena:GetQueryResults",
        "athena:GetQueryResultsStream",
        "bedrock-agentcore:GetEvent",
        "bedrock-agentcore:GetMemoryRecord",
        "bedrock-agentcore:ListEvents",
        "bedrock-agentcore:ListMemoryRecords",
        "bedrock-agentcore:RetrieveMemoryRecords",
        "bedrock:AgenticRetrieveStream",
        "bedrock:GetAgentMemory",
        "bedrock:GetDocumentContent",
        "bedrock:Retrieve",
        "cassandra:Select",
        "codebuild:BatchGetBuildBatches",
        "codebuild:BatchGetBuilds",
        "codebuild:BatchGetProjects",
        "codecommit:GetBlob",
        "codecommit:GetFile",
        "codecommit:GetFolder",
        "codecommit:GitPull",
        "cognito-idp:AdminGetDevice",
        "cognito-idp:AdminGetUser",
        "cognito-idp:AdminListDevices",
        "cognito-idp:AdminListUserAuthEvents",
        "cognito-idp:ListUsers",
        "cognito-idp:ListUsersInGroup",
        "dax:BatchGetItem",
        "dax:GetItem",
        "dax:Query",
        "dax:Scan",
        "dynamodb:BatchGetItem",
        "dynamodb:GetItem",
        "dynamodb:GetRecords",
        "dynamodb:PartiQLSelect",
        "dynamodb:Query",
        "dynamodb:ReadDataForReplication",
        "dynamodb:Scan",
        "dynamodb:SearchVectors",
        "ec2:DescribeInstanceAttribute",
        "ec2:GetConsoleOutput",
        "ec2:GetConsoleScreenshot",
        "ec2:GetLaunchTemplateData",
        "ec2:GetPasswordData",
        "ecr-public:GetAuthorizationToken",
        "ecr:BatchGetImage",
        "ecr:GetAuthorizationToken",
        "ecr:GetDownloadUrlForLayer",
        "es:ESHttpGet",
        "es:ESHttpHead",
        "kinesis:GetRecords",
        "kinesisvideo:GetClip",
        "kinesisvideo:GetDASHStreamingSessionURL",
        "kinesisvideo:GetHLSStreamingSessionURL",
        "kinesisvideo:GetImages",
        "kinesisvideo:GetMedia",
        "kinesisvideo:GetMediaForFragmentList",
        "kms:Decrypt",
        "lambda:GetFunction",
        "lambda:GetFunctionConfiguration",
        "lambda:GetLayerVersion",
        "qldb:GetBlock",
        "qldb:GetRevision",
        "rds-data:BatchExecuteStatement",
        "rds-data:ExecuteSql",
        "rds-data:ExecuteStatement",
        "rds-db:connect",
        "redshift-data:GetStatementResult",
        "s3-object-lambda:GetObject",
        "s3-object-lambda:GetObjectVersion",
        "s3-outposts:GetObject",
        "s3-outposts:GetObjectVersion",
        "s3:GetObject",
        "s3:GetObjectTorrent",
        "s3:GetObjectVersion",
        "s3:GetObjectVersionForReplication",
        "s3:GetObjectVersionTorrent",
        "s3express:CreateSession",
        "s3tables:GetTableData",
        "s3vectors:GetVectors",
        "s3vectors:QueryVectors",
        "secretsmanager:BatchGetSecretValue",
        "secretsmanager:GetSecretValue",
        "sqs:ReceiveMessage",
        "ssm:GetParameter",
        "ssm:GetParameterHistory",
        "ssm:GetParameters",
        "ssm:GetParametersByPath",
        "states:DescribeExecution",
        "states:GetExecutionHistory",
      ],
      flatten([for s in jsondecode(aws_iam_role_policy.investigation_reads.policy).Statement : [for a in s.Action : a] if s.Effect == "Allow"])
    )) == 0
    error_message = "Exclude stored data, credentials, user data, environment variables and privilege escalation."
  }

  assert {
    condition = alltrue(flatten([
      for s in jsondecode(aws_iam_role_policy.investigation_reads.policy).Statement : [
        for a in s.Action : can(regex("^[a-z0-9-]+:(Describe|List|Get)[A-Za-z0-9]+$|^(cloudtrail:LookupEvents|logs:FilterLogEvents|logs:StartQuery|logs:StopQuery|apigateway:GET)$", a))
      ] if s.Effect == "Allow"
    ]))
    error_message = "Grant only individual investigation reads."
  }
}

run "restricts_other_grants" {
  command = plan

  assert {
    condition = toset(one([
      for s in jsondecode(aws_iam_role_policy.investigation_reads.policy).Statement : s.NotAction
      if s.Effect == "Deny" && try(s.Resource == "*", false)
      ])) == toset(flatten([
      for s in jsondecode(aws_iam_role_policy.investigation_reads.policy).Statement : s.Action if s.Effect == "Allow"
    ]))
    error_message = "Deny all actions outside the investigation allowlist even when another policy grants access."
  }

  assert {
    condition = {
      for s in jsondecode(aws_iam_role_policy.investigation_reads.policy).Statement :
      s.Effect => (s.Effect == "Allow" ? s.Resource : s.NotResource)
      if try(contains(s.Action, "apigateway:GET"), false)
      } == {
      Allow = ["arn:aws:apigateway:*::/apis", "arn:aws:apigateway:*::/restapis"]
      Deny  = ["arn:aws:apigateway:*::/apis", "arn:aws:apigateway:*::/restapis"]
    }
    error_message = "API Gateway GET must be limited to API collections."
  }
}

run "exposes_the_role_arn" {
  command = apply

  variables {
    role_name = "example-investigation-role"
  }

  assert {
    condition     = aws_iam_role.investigation.name == "example-investigation-role"
    error_message = "role_name must create the role under that name."
  }

  assert {
    condition     = output.role_arn == aws_iam_role.investigation.arn
    error_message = "role_arn must expose the created role's ARN."
  }
}

run "rejects_an_account_root_principal" {
  command = plan

  variables {
    principal_arn = "arn:aws:iam::123456789012:root"
  }

  expect_failures = [var.principal_arn]
}

run "rejects_a_wildcard_principal" {
  command = plan

  variables {
    principal_arn = "arn:aws:iam::123456789012:role/*"
  }

  expect_failures = [var.principal_arn]
}
