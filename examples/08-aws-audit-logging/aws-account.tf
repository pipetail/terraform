
data "aws_iam_role" "organization_account_access" {
  name = "OrganizationAccountAccessRole"
}

resource "aws_iam_role" "organization_account_access" {
  name               = data.aws_iam_role.organization_account_access.name
  assume_role_policy = sensitive(data.aws_iam_role.organization_account_access.assume_role_policy)
}

resource "aws_iam_role_policy_attachment" "organization_account_access_admin" {
  #checkov:skip=CKV_AWS_274:Detaching the AWS Organizations administrator policy would revoke access during adoption.
  role       = aws_iam_role.organization_account_access.name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"
}
