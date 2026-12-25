mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
      arn        = "arn:aws:iam::123456789012:role/example-deployer"
    }
  }

  mock_data "aws_iam_session_context" {
    defaults = {
      issuer_arn = "arn:aws:iam::123456789012:role/example-deployer"
    }
  }

  mock_data "aws_partition" {
    defaults = {
      partition  = "aws"
      dns_suffix = "amazonaws.com"
    }
  }

  mock_data "aws_eks_addon_version" {
    defaults = {
      version = "v1.0.0-eksbuild.1"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }

  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/example"
    }
  }

  mock_resource "aws_iam_policy" {
    defaults = {
      arn = "arn:aws:iam::123456789012:policy/example"
    }
  }

  mock_resource "aws_iam_openid_connect_provider" {
    defaults = {
      arn = "arn:aws:iam::123456789012:oidc-provider/oidc.eks.eu-central-1.amazonaws.com/id/EXAMPLE"
    }
  }

  mock_resource "aws_launch_template" {
    defaults = {
      id = "lt-0123456789abcdef0"
    }
  }

  mock_resource "aws_eks_node_group" {
    defaults = {
      resources = [{
        autoscaling_groups              = [{ name = "eks-example-asg" }]
        remote_access_security_group_id = ""
      }]
    }
  }

  mock_resource "aws_eks_cluster" {
    defaults = {
      arn                   = "arn:aws:eks:eu-central-1:123456789012:cluster/example"
      certificate_authority = [{ data = "ZXhhbXBsZQ==" }]
      identity = [{
        oidc = [{
          issuer = "https://oidc.eks.eu-central-1.amazonaws.com/id/EXAMPLE"
        }]
      }]
    }
  }
}

mock_provider "tls" {}
mock_provider "time" {}
mock_provider "cloudinit" {}
mock_provider "null" {}

variables {
  name                           = "example"
  vpc_id                         = "vpc-0123456789abcdef0"
  control_plane_subnets          = ["subnet-0aaaaaaaaaaaaaaa1", "subnet-0aaaaaaaaaaaaaaa2"]
  worker_ami_id                  = "ami-0123456789abcdef0"
  secrets_encryption_kms_key_arn = "arn:aws:kms:eu-central-1:123456789012:key/11111111-2222-3333-4444-555555555555"
  worker_groups = [
    {
      name              = "general"
      instance_type     = "t3.large"
      asg_min_size      = 1
      asg_max_size      = 3
      target_group_arns = []
      subnets           = ["subnet-0bbbbbbbbbbbbbbb1"]
      set_taint         = false
      capacity_type     = "ON_DEMAND"
    },
    {
      name              = "ingress"
      instance_type     = "t3.medium"
      asg_min_size      = 2
      asg_max_size      = 2
      target_group_arns = ["arn:aws:elasticloadbalancing:eu-central-1:123456789012:targetgroup/example-http/0123456789abcdef", "arn:aws:elasticloadbalancing:eu-central-1:123456789012:targetgroup/example-https/0123456789abcdef"]
      subnets           = ["subnet-0bbbbbbbbbbbbbbb2"]
      set_taint         = true
      capacity_type     = "SPOT"
    },
  ]
}

run "rejects_cidrs_without_public_access" {
  command = plan

  variables {
    endpoint_public_access_cidrs = ["10.0.0.0/16"]
  }

  expect_failures = [output.endpoint]
}

run "rejects_a_worker_ami_id_that_is_not_an_ami" {
  command = plan

  variables {
    worker_ami_id = "bottlerocket-latest"
  }

  expect_failures = [var.worker_ami_id]
}

run "rejects_a_node_group_timeout_that_is_not_a_duration" {
  command = plan

  variables {
    node_group_timeouts = { create = "fifteen minutes" }
  }

  expect_failures = [var.node_group_timeouts]
}

run "accepts_a_node_group_create_timeout" {
  command = plan

  variables {
    node_group_timeouts = { create = "15m" }
  }
}

run "encrypts_secrets_with_the_provided_kms_key" {
  command = apply

  assert {
    condition     = module.eks.kms_key_arn == null
    error_message = "The upstream module must not create its own KMS key. When it does, it ignores provider_key_arn and encrypts secrets with that key instead."
  }

  assert {
    condition     = aws_kms_alias.secrets_encryption.target_key_id == var.secrets_encryption_kms_key_arn
    error_message = "The secrets encryption alias must point at the provided KMS key."
  }
}

run "creates_the_creator_and_every_listed_access_entry" {
  command = apply

  variables {
    access_entries = {
      readonly = {
        principal_arn = "arn:aws:iam::123456789012:role/example-readonly"
        policy_associations = {
          view = {
            policy_arn   = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSViewPolicy"
            access_scope = { type = "cluster" }
          }
        }
      }
    }
  }

  assert {
    condition     = toset(keys(module.eks.access_entries)) == toset(["cluster_creator", "readonly"])
    error_message = "With API-only authentication, access entries are the only way in. The creator entry and every entry in access_entries must be created."
  }

  assert {
    condition     = module.eks.access_entries["readonly"].principal_arn == "arn:aws:iam::123456789012:role/example-readonly"
    error_message = "access_entries must be passed through to the cluster unchanged."
  }
}

run "drops_the_creator_entry_when_an_administrator_is_listed" {
  command = apply

  variables {
    enable_cluster_creator_admin_permissions = false
    access_entries = {
      administrator = {
        principal_arn = "arn:aws:iam::123456789012:role/example-admin"
        policy_associations = {
          admin = {
            policy_arn   = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
            access_scope = { type = "cluster" }
          }
        }
      }
    }
  }

  assert {
    condition     = toset(keys(module.eks.access_entries)) == toset(["administrator"])
    error_message = "With the creator permissions disabled only the listed entries may exist."
  }
}

run "keeps_the_creator_entry_address_for_a_listed_deployer" {
  command = apply

  variables {
    enable_cluster_creator_admin_permissions = false
    access_entries = {
      cluster_creator = {
        principal_arn = "arn:aws:iam::123456789012:role/example-deployer"
        policy_associations = {
          admin = {
            policy_arn   = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
            access_scope = { type = "cluster" }
          }
        }
      }
    }
  }

  assert {
    condition     = keys(module.eks.access_entries) == ["cluster_creator"] && keys(module.eks.access_policy_associations) == ["cluster_creator_admin"]
    error_message = "A deployer listed as cluster_creator must keep the addresses of the entry the module created, or it loses access during the apply."
  }
}

run "rejects_a_cluster_without_an_administrator" {
  command = plan

  variables {
    enable_cluster_creator_admin_permissions = false
    access_entries = {
      readonly = {
        principal_arn = "arn:aws:iam::123456789012:role/example-readonly"
        policy_associations = {
          view = {
            policy_arn   = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSViewPolicy"
            access_scope = { type = "cluster" }
          }
        }
      }
    }
  }

  expect_failures = [output.endpoint]
}

run "accepts_an_administrator_in_the_config_map" {
  command = plan

  variables {
    authentication_mode                      = "API_AND_CONFIG_MAP"
    enable_cluster_creator_admin_permissions = false
  }
}

run "accepts_an_entry_without_policies" {
  command = plan

  variables {
    access_entries = {
      groups = {
        principal_arn       = "arn:aws:iam::123456789012:role/example-groups"
        kubernetes_groups   = ["example"]
        policy_associations = null
      }
    }
  }
}

run "rejects_an_administrator_of_one_namespace_only" {
  command = plan

  variables {
    enable_cluster_creator_admin_permissions = false
    access_entries = {
      team = {
        principal_arn = "arn:aws:iam::123456789012:role/example-team"
        policy_associations = {
          admin = {
            policy_arn   = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
            access_scope = { type = "namespace", namespaces = ["example"] }
          }
        }
      }
    }
  }

  expect_failures = [output.endpoint]
}

run "rejects_authentication_without_access_entries" {
  command = plan

  variables {
    authentication_mode = "CONFIG_MAP"
  }

  expect_failures = [var.authentication_mode]
}

run "fans_out_one_node_group_per_worker_group" {
  command = apply

  assert {
    condition     = toset(keys(module.eks.eks_managed_node_groups)) == toset(["nodegroup0", "nodegroup1"])
    error_message = "Each worker group must become its own managed node group, keyed by list index."
  }

  assert {
    condition     = module.eks.eks_managed_node_groups["nodegroup1"].node_group_labels["nodepool"] == "ingress"
    error_message = "Each node group must be labelled with its worker group name."
  }

  assert {
    condition     = length(module.eks.eks_managed_node_groups["nodegroup0"].node_group_taints) == 0 && length(module.eks.eks_managed_node_groups["nodegroup1"].node_group_taints) == 1
    error_message = "Only worker groups with set_taint get the nodepool taint."
  }

  assert {
    condition     = toset(keys(aws_autoscaling_attachment.node_target_groups)) == toset(["nodegroup1-0", "nodegroup1-1"])
    error_message = "Each target group ARN of a worker group must be attached to that worker group's ASG, and only to it."
  }
}

run "rejects_public_access_without_cidrs" {
  command = plan

  variables {
    endpoint_public_access = true
  }

  expect_failures = [output.endpoint]
}

run "rejects_public_access_with_empty_cidrs" {
  command = plan

  variables {
    endpoint_public_access       = true
    endpoint_public_access_cidrs = []
  }

  expect_failures = [output.endpoint]
}

run "rejects_unrestricted_public_access" {
  command = plan

  variables {
    endpoint_public_access       = true
    endpoint_public_access_cidrs = ["10.0.0.0/16", "0.0.0.0/0"]
  }

  expect_failures = [var.endpoint_public_access_cidrs]
}

run "private_endpoint_by_default" {
  command = plan

  assert {
    condition     = local.endpoint.private && !local.endpoint.public
    error_message = "Only the private API endpoint should be enabled by default."
  }
}

run "public_access_keeps_private_endpoint" {
  command = plan

  variables {
    endpoint_public_access       = true
    endpoint_public_access_cidrs = ["10.0.0.0/16"]
  }

  assert {
    condition     = local.endpoint.private && local.endpoint.public && local.endpoint.cidrs == tolist(["10.0.0.0/16"])
    error_message = "Public access must preserve private access for nodes and use the supplied CIDRs."
  }
}

run "worker_nodes_get_only_session_manager_from_ssm" {
  command = apply

  assert {
    condition     = alltrue([for group in local.node_groups : values(group.iam_role_additional_policies) == [aws_iam_policy.session_manager.arn]])
    error_message = "The Session Manager policy must be the only additional policy on the role of every node group."
  }

  assert {
    condition = toset(jsondecode(aws_iam_policy.session_manager.policy).Statement[0].Action) == toset([
      "ssm:UpdateInstanceInformation",
      "ssmmessages:CreateControlChannel",
      "ssmmessages:CreateDataChannel",
      "ssmmessages:OpenControlChannel",
      "ssmmessages:OpenDataChannel",
    ])
    error_message = "The worker nodes may use Session Manager and nothing else of Systems Manager."
  }

  assert {
    condition     = length(jsondecode(aws_iam_policy.session_manager.policy).Statement) == 1
    error_message = "The Session Manager policy must hold no second statement."
  }
}
