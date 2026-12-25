# prometheus-heartbeat

Tells you when a cluster can no longer send its own alerts. Alertmanager publishes the always-firing
`Watchdog` alert to an SNS topic, and a CloudWatch alarm outside the cluster fires when the
publishes stop. With the defaults that takes about 25 minutes: while data is missing, CloudWatch
[looks back over five periods](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/alarms-and-missing-data.html)
for an alarm on three, and one publish among them keeps the alarm in `OK`.

## Usage

```hcl
module "prometheus_heartbeat" {
  source = "github.com/pipetail/terraform//modules/prometheus-heartbeat?ref=prometheus-heartbeat-v1.0.0"

  cluster_name           = "example"
  alertmanager_role_name = "example-alertmanager"
  alarm_actions          = ["arn:aws:sns:eu-west-1:123456789012:cloudwatch-alarms"]
}
```

The role is the one the Alertmanager service account gets through EKS Pod Identity or IRSA. Route
the alert in the Alertmanager configuration. `Watchdog` is part of the default rules of the
kube-prometheus-stack chart:

```yaml
route:
  routes:
    - receiver: heartbeat
      matchers: ['alertname = "Watchdog"']
      group_wait: 0s
      group_interval: 1m
      repeat_interval: 5m
receivers:
  - name: heartbeat
    sns_configs:
      - topic_arn: arn:aws:sns:eu-west-1:123456789012:prometheus-heartbeat-example
        sigv4:
          region: eu-west-1
        send_resolved: false
```

Keep `group_interval` below `repeat_interval`. Alertmanager repeats an alert only on a
`group_interval` tick, so with both at 5 minutes the heartbeat comes every 10 minutes.

Set up the route together with the module. Until the first publish arrives, the alarm is in `ALARM`.

## Moving an existing heartbeat into the module

Pass the present names in `name`, `alarm_name` and `role_policy_name`, because a change of any of them
replaces the resource. For a topic without encryption set `kms_key_id = null`, or the move turns
encryption on in place.

```hcl
moved {
  from = aws_sns_topic.heartbeat
  to   = module.prometheus_heartbeat.aws_sns_topic.this
}

moved {
  from = aws_cloudwatch_metric_alarm.heartbeat
  to   = module.prometheus_heartbeat.aws_cloudwatch_metric_alarm.this
}

moved {
  from = aws_iam_role_policy.heartbeat
  to   = module.prometheus_heartbeat.aws_iam_role_policy.publish[0]
}
```

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.2.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 4.0.0, < 7.0.0 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 4.0.0, < 7.0.0 |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [aws_cloudwatch_metric_alarm.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_metric_alarm) | resource |
| [aws_iam_role_policy.publish](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_sns_topic.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/sns_topic) | resource |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_alarm_actions"></a> [alarm\_actions](#input\_alarm\_actions) | ARNs told when the heartbeat stops and when it returns, such as the topic of the slack-alert-topic module. The path must not run through the cluster it watches. | `list(string)` | n/a | yes |
| <a name="input_alarm_name"></a> [alarm\_name](#input\_alarm\_name) | Name of the alarm. Unset, it is the name of the topic. | `string` | `null` | no |
| <a name="input_alertmanager_role_name"></a> [alertmanager\_role\_name](#input\_alertmanager\_role\_name) | IAM role of the Alertmanager service account. Set, it gets permission to publish to the topic. Unset, grant sns:Publish on the topic elsewhere. | `string` | `null` | no |
| <a name="input_cluster_name"></a> [cluster\_name](#input\_cluster\_name) | Cluster named in the alarm text and the default topic name | `string` | n/a | yes |
| <a name="input_evaluation_periods"></a> [evaluation\_periods](#input\_evaluation\_periods) | Evaluation periods of the alarm. CloudWatch also looks at a few older periods while data is missing, so the alarm fires later than period times evaluation\_periods: after 5 silent periods with the default of 3. | `number` | `3` | no |
| <a name="input_kms_key_id"></a> [kms\_key\_id](#input\_kms\_key\_id) | KMS key of the topic. The default AWS managed key needs no KMS permission on the Alertmanager role. | `string` | `"alias/aws/sns"` | no |
| <a name="input_name"></a> [name](#input\_name) | Name of the SNS topic. Defaults to prometheus-heartbeat- followed by the cluster name. Use a unique name per cluster. | `string` | `null` | no |
| <a name="input_period"></a> [period](#input\_period) | Length of one evaluation period in seconds. It must not be shorter than the repeat\_interval of the Alertmanager route. | `number` | `300` | no |
| <a name="input_role_policy_name"></a> [role\_policy\_name](#input\_role\_policy\_name) | Name of the inline policy on alertmanager\_role\_name | `string` | `"prometheus-heartbeat-publish"` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_sns_topic_arn"></a> [sns\_topic\_arn](#output\_sns\_topic\_arn) | ARN of the heartbeat topic, for the Alertmanager SNS receiver |
<!-- END_TF_DOCS -->
