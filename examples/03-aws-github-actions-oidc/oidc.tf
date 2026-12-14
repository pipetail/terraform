# // roles and identity providers for GitHub Actions
# module "github_oidc" {
#   source = "../../modules/github-oidc"

#   repository_name = "pipetail/terraform"

#   # you can use Managed Policy Arns to attach to the created role
#   managed_policy_arns = ["arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryPowerUser"]
# }

// roles and identity providers for GitHub Actions
module "github_oidc_custom_policy" {
  source = "../../modules/github-oidc"

  repository_name = "pipetail/terraform"

  # Subjects are matched exactly, so every ref that needs credentials is listed.
  # pull_request stays here until the plan workflows assume the plan role below;
  # then this list can go and the role trusts the default branch only.
  allowed_subjects = [
    "repo:pipetail/terraform:ref:refs/heads/master",
    "repo:pipetail/terraform:pull_request",
  ]

  # A read-only role for terraform plan on pull requests: ReadOnlyAccess plus
  # the state bucket, where it may write only lock files.
  enable_plan_role            = true
  terraform_state_bucket_arns = ["arn:aws:s3:::pipetail-examples-terraform-state"]

  # we don't use managed_policy_arns here to specify a custom policy
}

resource "aws_iam_role_policy" "github_actions_push_to_ecr" {
  name = "github-actions-push-to-ecr"
  role = module.github_oidc_custom_policy.role_name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "ecr:BatchGetImage",
        "ecr:BatchCheckLayerAvailability",
        "ecr:CompleteLayerUpload",
        "ecr:GetDownloadUrlForLayer",
        "ecr:InitiateLayerUpload",
        "ecr:PutImage",
        "ecr:UploadLayerPart",
      ]
      Resource = [aws_ecr_repository.test.arn]
    }]
  })
}

resource "aws_ecr_repository" "test" {
  #checkov:skip=CKV_AWS_136: Not using KMS encryption here for simplicity
  name = "test"

  image_tag_mutability = "IMMUTABLE"
  image_scanning_configuration {
    scan_on_push = true
  }
}
