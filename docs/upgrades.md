# Module upgrades

Release notes include the section whose heading matches the module name and
target major version. Add a section with the same heading format when an
upgrade needs caller changes. Keep earlier sections for callers crossing
several major versions.

## aws-events-to-slack v2

Update the module ref and `lambda_version` together to the same 2.x release.
Store the webhook and optional bot token as JSON in Secrets Manager outside
Terraform. Set `slack_webhook_secret_arn` to the full ARN including the
six-character suffix. For a customer managed key, also set
`slack_webhook_kms_key_arn`. After deployment, rotate the webhook and any
bot token because earlier state versions can retain them.

## cluster-autoscaler v2

Check that the root and other modules allow AWS provider 6.x before
upgrading. The region lookup requires that provider major.

## eks v2

The API endpoint is private by default. Check that administrators and CI
can reach it before upgrading. For public access set
`endpoint_public_access = true` and supply the allowed IPv4 ranges in
`endpoint_public_access_cidrs`. Remove any public CIDR list for private
access only.

## pipetail-cloud-health-ingest v2

Remove references to the `set_key_command` output. For each new connection,
follow the module README to set the ingest key outside Terraform.

## pipetail-cloud-role v3

Upgrade the scanner before changing the module ref. The trust policy requires
the existing external ID and an exact match with one of the portal role ARNs.
If the portal uses custom role names, set `portal_role_names` to the complete
list before upgrading. Keep `role_name` unchanged. Terraform updates the trust
policy and inline policy in place.

The role explicitly denies reads of Secrets Manager secret values, S3 object contents,
CloudWatch Logs event contents, Lambda function configuration, EC2 launch template data
and API Gateway stage variables. The scan still reads inventory, findings, DNS records,
tags and cost data.

Compute Optimizer no longer returns Lambda recommendations through this role.
[GetLambdaFunctionRecommendations](https://docs.aws.amazon.com/service-authorization/latest/reference/list_compute-optimizer.html#list_compute-optimizer-operation-GetLambdaFunctionRecommendations)
requires `lambda:ListFunctions`, which the role explicitly denies.

## pipetail-cloud-role v2

Remove the `alerting_log_group` argument. The role no longer grants
`logs:FilterLogEvents` for the alerting Lambda log group.

## pipetail-investigation-role v2

Check investigation tools against the named reads in the module policy.
The role replaces ReadOnlyAccess and explicitly denies actions outside
the list. API Gateway reads cover only the REST and HTTP/WebSocket API
collections.
