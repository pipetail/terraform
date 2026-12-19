locals {
  investigation_reads = [
    "amplify:ListDomainAssociations",
    "appconfig:ListApplications",
    "appconfig:ListEnvironments",
    "appconfig:ListConfigurationProfiles",
    "athena:ListWorkGroups",
    "athena:ListDataCatalogs",
    "autoscaling:DescribeAutoScalingGroups",
    "autoscaling:DescribeScalingActivities",
    "bedrock:ListAgents",
    "bedrock:ListKnowledgeBases",
    "bedrock-agentcore:ListMemories",
    "cloudtrail:DescribeTrails",
    "cloudtrail:GetTrailStatus",
    "cloudwatch:DescribeAlarms",
    "cloudwatch:GetMetricData",
    "cloudwatch:GetMetricStatistics",
    "cloudwatch:ListMetrics",
    "codebuild:ListProjects",
    "codebuild:ListBuildsForProject",
    "codecommit:ListRepositories",
    "cognito-idp:ListUserPools",
    "dax:DescribeClusters",
    "dynamodb:DescribeTable",
    "dynamodb:DescribeTimeToLive",
    "dynamodb:ListTables",
    "ec2:DescribeAddresses",
    "ec2:DescribeAvailabilityZones",
    "ec2:DescribeImages",
    "ec2:DescribeInstances",
    "ec2:DescribeInstanceStatus",
    "ec2:DescribeInstanceTypes",
    "ec2:DescribeLaunchTemplates",
    "ec2:DescribeNatGateways",
    "ec2:DescribeNetworkAcls",
    "ec2:DescribeNetworkInterfaces",
    "ec2:DescribeRegions",
    "ec2:DescribeRouteTables",
    "ec2:DescribeSecurityGroups",
    "ec2:DescribeSnapshots",
    "ec2:DescribeSubnets",
    "ec2:DescribeVolumes",
    "ec2:DescribeVolumeStatus",
    "ec2:DescribeVpcs",
    "ecr:DescribeImages",
    "ecr:DescribeRepositories",
    "ecr:ListImages",
    "ecr-public:DescribeRepositories",
    "ecs:DescribeClusters",
    "ecs:DescribeServices",
    "ecs:ListClusters",
    "ecs:ListServices",
    "ecs:ListTasks",
    "ecs:ListTaskDefinitions",
    "eks:DescribeCluster",
    "eks:DescribeNodegroup",
    "eks:ListClusters",
    "eks:ListNodegroups",
    "elasticloadbalancing:DescribeLoadBalancers",
    "elasticloadbalancing:DescribeListeners",
    "elasticloadbalancing:DescribeTargetGroups",
    "elasticloadbalancing:DescribeTargetHealth",
    "es:DescribeDomain",
    "es:ListDomainNames",
    "iam:GetRole",
    "iam:GetRolePolicy",
    "iam:GetPolicy",
    "iam:GetPolicyVersion",
    "iam:ListAttachedRolePolicies",
    "iam:ListRolePolicies",
    "iam:ListRoles",
    "kinesis:DescribeStreamSummary",
    "kinesis:ListStreams",
    "kinesisvideo:DescribeStream",
    "kinesisvideo:ListStreams",
    "kms:DescribeKey",
    "kms:ListAliases",
    "kms:ListKeys",
    "lambda:ListAliases",
    "lambda:ListLayers",
    "logs:DescribeLogGroups",
    "logs:DescribeLogStreams",
    "logs:FilterLogEvents",
    "logs:GetLogEvents",
    "rds:DescribeDBClusters",
    "rds:DescribeDBInstances",
    "rds:DescribeDBSnapshots",
    "rds:DescribeEvents",
    "redshift:DescribeClusters",
    "s3:GetBucketLocation",
    "s3:GetBucketVersioning",
    "s3:GetEncryptionConfiguration",
    "s3:GetBucketPublicAccessBlock",
    "s3:ListAllMyBuckets",
    "s3:ListBucket",
    "s3-outposts:ListOutpostsWithS3",
    "s3express:ListAllMyDirectoryBuckets",
    "s3tables:ListTableBuckets",
    "s3tables:ListTables",
    "s3vectors:ListVectorBuckets",
    "s3vectors:ListIndexes",
    "secretsmanager:DescribeSecret",
    "secretsmanager:ListSecrets",
    "secretsmanager:ListSecretVersionIds",
    "sqs:GetQueueAttributes",
    "sqs:GetQueueUrl",
    "sqs:ListQueues",
    "ssm:DescribeInstanceInformation",
    "ssm:DescribeParameters",
    "states:ListStateMachines",
    "states:ListExecutions",
  ]

  api_collections = [
    "arn:aws:apigateway:*::/apis",
    "arn:aws:apigateway:*::/restapis",
  ]
}

resource "aws_iam_role" "investigation" {
  name                 = var.role_name
  description          = "Read-only role pipetail assumes to investigate this account, through inventory, metrics and logs"
  max_session_duration = 3600

  # The session name condition makes every call show up in CloudTrail under
  # that name. It is attribution, not access control: the principal picks it.
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          AWS = var.principal_arn
        }
        Action = "sts:AssumeRole"
        Condition = {
          StringEquals = {
            "sts:RoleSessionName" = "gate-host-agent"
          }
        }
      }
    ]
  })

  tags = var.tags
}

resource "aws_iam_role_policy" "deny_data_reads" {
  #checkov:skip=CKV_AWS_355:Investigations cover inventory and logs across the account
  name = "PipetailInvestigationDenyDataReads"
  role = aws_iam_role.investigation.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "InvestigationReads"
        Effect   = "Allow"
        Action   = local.investigation_reads
        Resource = "*"
      },
      {
        Sid      = "ListApis"
        Effect   = "Allow"
        Action   = ["apigateway:GET"]
        Resource = local.api_collections
      },
      {
        # Resource policies can grant the role access independently.
        Sid       = "DenyOtherActions"
        Effect    = "Deny"
        NotAction = concat(local.investigation_reads, ["apigateway:GET"])
        Resource  = "*"
      },
      {
        Sid         = "DenyOtherApiPaths"
        Effect      = "Deny"
        Action      = ["apigateway:GET"]
        NotResource = local.api_collections
      }
    ]
  })
}
