data "aws_ssm_parameter" "bottlerocket_ami" {
  name = "/aws/service/bottlerocket/aws-k8s-${local.bottlerocket.k8s_version}/${local.bottlerocket.k8s_architecture}/${local.bottlerocket_version}/image_id"
}

module "eks" {
  // Applying helm_release.traefik requires a private route to the API or endpoint_public_access with the applier's egress CIDRs.
  #checkov:skip=CKV_TF_1:Terraform Registry sources use an exact version in place of a Git revision
  source  = "terraform-aws-modules/eks/aws"
  version = "21.31.0"

  name               = "${var.name_prefix}-prod"
  kubernetes_version = local.bottlerocket.k8s_version
  subnet_ids         = module.vpc.private_subnets
  vpc_id             = module.vpc.vpc_id

  create_kms_key = false
  encryption_config = {
    resources        = ["secrets"]
    provider_key_arn = aws_kms_key.main.arn
  }

  addons = {
    coredns    = {}
    kube-proxy = { before_compute = true }
    vpc-cni    = { before_compute = true }
  }

  node_security_group_additional_rules = {
    https = {
      type                     = "ingress"
      source_security_group_id = module.sg_alb.id
      from_port                = local.ingress_ports.https
      to_port                  = local.ingress_ports.https
      protocol                 = "tcp"
    }
  }

  eks_managed_node_groups = {
    mainpool = {
      instance_types             = ["m7g.large"]
      ami_type                   = "BOTTLEROCKET_ARM_64"
      ami_id                     = nonsensitive(data.aws_ssm_parameter.bottlerocket_ami.value)
      enable_bootstrap_user_data = true
      min_size                   = 1
      desired_size               = 1
      max_size                   = 6
    }
  }

  authentication_mode                      = "API"
  enable_cluster_creator_admin_permissions = true

  access_entries = {
    // administrators assume this role to get full cluster access.
    // the github actions role that applies terraform is the cluster creator
    // and gets admin via enable_cluster_creator_admin_permissions in the module.
    administrator = {
      principal_arn = aws_iam_role.eks_access_administrator.arn
      policy_associations = {
        admin = {
          policy_arn = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
          access_scope = {
            type = "cluster"
          }
        }
      }
    }
  }
}

resource "aws_autoscaling_attachment" "ingress" {
  autoscaling_group_name = one(module.eks.eks_managed_node_groups["mainpool"].node_group_autoscaling_group_names)
  lb_target_group_arn    = aws_alb_target_group.ingress.arn
}

locals {
  bottlerocket = jsondecode(file("${path.module}/bottlerocket.json"))

  # renovate: datasource=github-releases depName=bottlerocket-os/bottlerocket versioning=semver
  bottlerocket_version = "1.71.0"

  eks_admin_principals = coalesce(
    var.eks_administrator_principals,
    ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"],
  )

  // An account root principal in a trust policy restricts nothing on its own —
  // it hands the whole decision to identity policies, so any role carrying
  // sts:AssumeRole on a wildcard (PowerUserAccess does) can assume this one and
  // reach cluster-admin. When the caller has not named principals explicitly,
  // the eks-admin tag becomes the gate, which the eks-administrators group's
  // assume policy then complements from the identity side.
  eks_admin_trust_conditions = merge(
    {
      Bool = { "aws:MultiFactorAuthPresent" = "true" }
    },
    var.eks_administrator_principals == null ? {
      StringEquals = { "aws:PrincipalTag/eks-admin" = "true" }
    } : {},
  )
}

// roles and groups for the EKS access
resource "aws_iam_role" "eks_access_administrator" {
  name = "eks_administrator"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Principal = {
          AWS = local.eks_admin_principals
        }
        Effect    = "Allow"
        Condition = local.eks_admin_trust_conditions
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "eks_access_administrator_kubeconfig" {
  policy_arn = aws_iam_policy.eks_kubeconfig.arn
  role       = aws_iam_role.eks_access_administrator.name
}

resource "aws_iam_policy" "eks_kubeconfig" {
  #checkov:skip=CKV_AWS_355:Wildcard is intentional to allow describing all EKS clusters
  name        = "eks_kubeconfig"
  path        = "/"
  description = "allow obtaining of kubeconfig for all EKS clusters"

  policy = jsonencode({
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "eks:DescribeCluster"
        ]
        Resource = [
          "*",
        ]
      }
    ]
    Version = "2012-10-17"
  })
}

// policies that allow sts:AssumeRole for the EKS groups
resource "aws_iam_policy" "eks_access_administrator_allow_assume" {
  name = "eks_administrator_allow_assume"
  path = "/"

  policy = jsonencode({
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "sts:AssumeRole",
        ]
        Resource = [
          aws_iam_role.eks_access_administrator.arn,
        ],
      }
    ]
    Version = "2012-10-17"
  })
}

// groups for the EKS access, user assigned to such group
// will be able to assume the role
resource "aws_iam_group" "eks_access_administrator" {
  name = "eks-administrators"
}

resource "aws_iam_group_policy_attachment" "eks_access_administrator" {
  group      = aws_iam_group.eks_access_administrator.name
  policy_arn = aws_iam_policy.eks_access_administrator_allow_assume.arn
}
