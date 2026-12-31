resource "aws_iam_role" "pipetail_cloud" {
  #checkov:skip=CKV_AWS_61:Account-root principal is the documented cross-account pattern; the external ID condition below is what constrains it
  name        = var.role_name
  description = "Read-only role pipetail.cloud assumes to inspect this account"

  # The external ID is what stops a confused deputy: the portal assumes this role from a
  # single shared AWS account, so without the condition any other tenant of that account
  # could name this role ARN and read the account. It must be the value the portal minted
  # for THIS connection — an ID copied from another connected account fails to assume.
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          AWS = "arn:aws:iam::${var.portal_aws_account_id}:root"
        }
        Action = "sts:AssumeRole"
        Condition = {
          StringEquals = {
            "sts:ExternalId" = var.external_id
          }
        }
      }
    ]
  })

  tags = var.tags
}

resource "aws_iam_role_policy" "scan_read" {
  #checkov:skip=CKV_AWS_355:Account-wide Describe/List/Get calls have no resource-level scoping to apply
  name = "PipetailScanRead"
  role = aws_iam_role.pipetail_cloud.id

  # Every action the scan services call, and nothing else — the broad AWS-managed
  # SecurityAudit policy is deliberately not attached. PipetailScanRead holds account-wide
  # Describe/List/Get calls with no resource-level scoping available, hence Resource "*".
  # ce:Get* calls are the only billable ones (Cost Explorer API, priced
  # per request): https://aws.amazon.com/aws-cost-management/aws-cost-explorer/pricing/
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "PipetailScanRead"
        Effect = "Allow"
        Action = [
          "access-analyzer:ListAnalyzers",
          "acm:DescribeCertificate",
          "acm:ListCertificates",
          # Compute Optimizer's GetAutoScalingGroupRecommendations reads the groups
          # on the caller's behalf and fails with AccessDenied when this is missing,
          # even though the compute-optimizer action itself is granted.
          "autoscaling:DescribeAutoScalingGroups",
          "backup:ListBackupPlans",
          # DescribeBudgets is authorized against budgets:ViewBudget, not the
          # like-named action — granting only DescribeBudgets denies the call.
          "budgets:ViewBudget",
          "ce:GetAnomalies",
          "ce:GetAnomalyMonitors",
          "ce:GetAnomalySubscriptions",
          "ce:GetCostAndUsage",
          "ce:GetCostForecast",
          "ce:GetReservationCoverage",
          "ce:GetReservationPurchaseRecommendation",
          "ce:GetSavingsPlansCoverage",
          "ce:GetSavingsPlansPurchaseRecommendation",
          "ce:GetSavingsPlansUtilization",
          "cloudtrail:DescribeTrails",
          "cloudtrail:GetEventSelectors",
          "cloudtrail:GetTrailStatus",
          "cloudtrail:LookupEvents",
          "cloudwatch:DescribeAlarms",
          "cloudwatch:GetMetricData",
          "codebuild:ListProjects",
          # Compute Optimizer answers only for accounts that opted in (free, one-time);
          # an unenrolled account returns status Inactive rather than an error.
          "compute-optimizer:GetAutoScalingGroupRecommendations",
          "compute-optimizer:GetEBSVolumeRecommendations",
          "compute-optimizer:GetEC2InstanceRecommendations",
          "compute-optimizer:GetEnrollmentStatus",
          "compute-optimizer:GetIdleRecommendations",
          "compute-optimizer:GetLambdaFunctionRecommendations",
          "compute-optimizer:GetRDSDatabaseRecommendations",
          "config:DescribeConfigurationRecorderStatus",
          "ec2:DescribeAddresses",
          "ec2:DescribeFlowLogs",
          "ec2:DescribeImages",
          "ec2:DescribeInstanceTypes",
          "ec2:DescribeInstances",
          "ec2:DescribeNatGateways",
          "ec2:DescribeNetworkAcls",
          "ec2:DescribeNetworkInterfaces",
          "ec2:DescribeRegions",
          "ec2:DescribeReservedInstances",
          "ec2:DescribeRouteTables",
          "ec2:DescribeSecurityGroups",
          "ec2:DescribeSnapshotAttribute",
          "ec2:DescribeSnapshots",
          "ec2:DescribeVolumes",
          "ec2:DescribeVpcs",
          "ec2:GetEbsEncryptionByDefault",
          "ec2:GetImageBlockPublicAccessState",
          "ec2:GetInstanceMetadataDefaults",
          "ec2:GetSnapshotBlockPublicAccessState",
          "eks:DescribeCluster",
          "eks:DescribeClusterVersions",
          "eks:ListClusters",
          "elasticache:DescribeCacheClusters",
          "elasticache:DescribeReplicationGroups",
          "elasticache:DescribeUpdateActions",
          "elasticfilesystem:DescribeFileSystems",
          "elasticloadbalancing:DescribeLoadBalancers",
          "elasticloadbalancing:DescribeTargetGroups",
          "guardduty:GetDetector",
          "guardduty:GetFindings",
          "guardduty:ListDetectors",
          "guardduty:ListFindings",
          "iam:GenerateCredentialReport",
          "iam:GetAccountPasswordPolicy",
          "iam:GetCredentialReport",
          "iam:GetPolicyVersion",
          "iam:GetRole",
          "iam:GetRolePolicy",
          "iam:ListAttachedRolePolicies",
          "iam:ListAttachedUserPolicies",
          "iam:ListEntitiesForPolicy",
          "iam:ListPolicies",
          "iam:ListRolePolicies",
          "iam:ListRoles",
          "iam:ListServerCertificates",
          "iam:ListUserTags",
          "iam:ListUsers",
          "kms:DescribeKey",
          "kms:GetKeyRotationStatus",
          "kms:ListKeys",
          "lambda:ListProvisionedConcurrencyConfigs",
          "lambda:ListTags",
          "logs:DescribeLogGroups",
          "organizations:DescribeOrganization",
          "rds:DescribeDBClusters",
          "rds:DescribeDBInstances",
          "rds:DescribeDBMajorEngineVersions",
          "rds:DescribeEvents",
          "rds:DescribePendingMaintenanceActions",
          "rds:DescribeReservedDBInstances",
          "route53:ListHostedZones",
          "route53:ListQueryLoggingConfigs",
          "route53:ListResourceRecordSets",
          "s3:GetAccountPublicAccessBlock",
          "s3:GetBucketLocation",
          "s3:GetBucketLogging",
          "s3:GetBucketPolicy",
          "s3:GetBucketTagging",
          "s3:ListAllMyBuckets",
          "savingsplans:DescribeSavingsPlans",
          "secretsmanager:ListSecrets",
          "securityhub:DescribeHub",
          "securityhub:DescribeSecurityHubV2",
          "tag:GetResources",
        ]
        Resource = "*"
      },
      {
        Sid      = "PipetailApiGatewayRead"
        Effect   = "Allow"
        Action   = ["apigateway:GET"]
        Resource = ["arn:aws:apigateway:*::/restapis"]
      },
      {
        # API Gateway uses the same verb for the collection and individual resources.
        Sid         = "DenyOtherApiPaths"
        Effect      = "Deny"
        Action      = ["apigateway:GET"]
        NotResource = ["arn:aws:apigateway:*::/restapis"]
      },
      {
        Sid    = "DenyDataReads"
        Effect = "Deny"
        Action = [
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
        ]
        Resource = "*"
      }
    ]
  })
}
