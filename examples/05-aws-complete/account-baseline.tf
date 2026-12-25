# One per account: the other examples apply to the same account and must not call this module.
module "account_baseline" {
  source = "../../modules/aws-account-baseline"

  ebs_encryption_enabled             = true
  ebs_snapshot_public_access_blocked = true
  imdsv2_required                    = true
  default_security_groups_closed     = true
  access_analyzer_enabled            = true
  password_policy_enabled            = true
}
