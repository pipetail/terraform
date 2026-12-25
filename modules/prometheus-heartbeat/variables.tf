variable "name" {
  description = "Name of the SNS topic. Defaults to prometheus-heartbeat- followed by the cluster name. Use a unique name per cluster."
  type        = string
  default     = null
}

variable "alarm_name" {
  description = "Name of the alarm. Unset, it is the name of the topic."
  type        = string
  default     = null
}

variable "cluster_name" {
  description = "Cluster named in the alarm text and the default topic name"
  type        = string
}

variable "alarm_actions" {
  description = "ARNs told when the heartbeat stops and when it returns, such as the topic of the slack-alert-topic module. The path must not run through the cluster it watches."
  type        = list(string)

  validation {
    condition     = length(var.alarm_actions) > 0
    error_message = "Pass at least one action. Without one the alarm changes state and tells nobody."
  }
}

variable "alertmanager_role_name" {
  description = "IAM role of the Alertmanager service account. Set, it gets permission to publish to the topic. Unset, grant sns:Publish on the topic elsewhere."
  type        = string
  default     = null
}

variable "role_policy_name" {
  description = "Name of the inline policy on alertmanager_role_name"
  type        = string
  default     = "prometheus-heartbeat-publish"
}

variable "period" {
  description = "Length of one evaluation period in seconds. It must not be shorter than the repeat_interval of the Alertmanager route."
  type        = number
  default     = 300
}

variable "evaluation_periods" {
  description = "Evaluation periods of the alarm. CloudWatch also looks at a few older periods while data is missing, so the alarm fires later than period times evaluation_periods: after 5 silent periods with the default of 3."
  type        = number
  default     = 3
}

variable "kms_key_id" {
  description = "KMS key of the topic. The default AWS managed key needs no KMS permission on the Alertmanager role."
  type        = string
  default     = "alias/aws/sns"
}
