moved {
  from = module.kms.aws_kms_key.main
  to   = aws_kms_key.main
}

import {
  to = aws_iam_role.organization_account_access
  id = "OrganizationAccountAccessRole"
}

import {
  to = aws_iam_role_policy_attachment.organization_account_access_admin
  id = "OrganizationAccountAccessRole/arn:aws:iam::aws:policy/AdministratorAccess"
}
