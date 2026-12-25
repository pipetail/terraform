# All state migrations go in this file. Using moved/import blocks instead of
# manual `terraform state mv` or `terraform import` commands keeps migrations
# versioned, reviewable, and safely applied across all environments.
#
# Keep applied blocks: a state that has not seen them still needs them. An import goes
# only together with the resource it targets.

# --- moved: simple resource rename ---

moved {
  from = aws_alb.nginx
  to   = aws_alb.nginx_ingress
}

moved {
  from = aws_alb_target_group.nginx
  to   = aws_alb_target_group.nginx_ingress
}

moved {
  from = aws_alb.nginx_ingress
  to   = aws_alb.ingress
}

moved {
  from = aws_alb_target_group.nginx_ingress
  to   = aws_alb_target_group.ingress
}

moved {
  from = aws_alb_listener.nginx_ingress
  to   = aws_alb_listener.ingress
}

moved {
  from = aws_alb_listener_rule.nginx_ingress
  to   = aws_alb_listener_rule.ingress
}

moved {
  from = aws_elasticache_replication_group.redis
  to   = aws_elasticache_replication_group.valkey
}

moved {
  from = random_password.redis_auth_token
  to   = random_password.valkey_auth_token
}

# --- moved: module rename ---

moved {
  from = module.vpc_main
  to   = module.vpc
}

moved {
  from = module.sg_elasticache
  to   = module.sg_redis
}

moved {
  from = module.sg_redis
  to   = module.sg_valkey
}

# --- moved: extracting a resource into a module ---

moved {
  from = aws_cloudtrail.audit
  to   = module.cloudtrail.aws_cloudtrail.main
}

moved {
  from = aws_kms_key.encryption
  to   = aws_kms_key.main
}

# --- moved: for_each key rename ---

moved {
  from = aws_route53_record.dns["A"]
  to   = aws_route53_record.dns["a"]
}

# --- moved: count to for_each ---

moved {
  from = aws_elasticache_replication_group.cache[0]
  to   = aws_elasticache_replication_group.redis
}

# --- import: bring existing resources under Terraform management ---

# import {
#   to = aws_budgets_budget.cost
#   id = "overall-cost"
# }

# import {
#   to = aws_kms_key.main
#   id = "arn:aws:kms:eu-west-1:123456789012:key/12345678-1234-1234-1234-123456789012"
# }

# --- removed + import: resource type upgrade ---
# Use this pattern when upgrading resource types (e.g. kubernetes_namespace
# to kubernetes_namespace_v1). The removed block prevents Terraform from
# destroying the old resource, and the import block brings it under the new
# resource type.

# removed {
#   from = kubernetes_namespace.monitoring
#   lifecycle { destroy = false }
# }
#
# import {
#   to = kubernetes_namespace_v1.monitoring
#   id = "monitoring"
# }

moved {
  from = aws_ec2_instance_metadata_defaults.main
  to   = module.account_baseline.aws_ec2_instance_metadata_defaults.this["eu-west-1"]
}

moved {
  from = aws_ec2_instance_metadata_defaults.virginia
  to   = module.account_baseline.aws_ec2_instance_metadata_defaults.this["us-east-1"]
}
