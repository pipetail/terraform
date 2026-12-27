locals {
  read_key = contains(var.event_sets, "root-read-only-calls") ? "root-read-only-calls" : null
  patterns = merge(var.additional_event_patterns, {
    for key, pattern in local.event_patterns : key => pattern if contains(var.event_sets, key)
  })

  event_patterns = {
    alarms = jsonencode({
      source      = ["aws.cloudwatch"]
      detail-type = ["CloudWatch Alarm State Change"]
      detail = {
        alarmName = [{ "anything-but" = { prefix = "TargetTracking-" } }]
        state     = { value = ["ALARM", "OK"] }
      }
    })
    console-login = jsonencode({
      detail-type = ["AWS Console Sign In via CloudTrail"]
      detail = {
        eventName = ["ConsoleLogin"]
        "$or" = [
          { userIdentity = { type = ["Root"] } },
          { responseElements = { ConsoleLogin = ["Failure"] } },
          { additionalEventData = { MFAUsed = [{ exists = false }, { "anything-but" = "Yes" }] } },
        ]
      }
    })
    root-calls = jsonencode({
      detail-type = ["AWS API Call via CloudTrail"]
      detail      = { userIdentity = { type = ["Root"] } }
    })

    api-calls = jsonencode({
      detail-type = ["AWS API Call via CloudTrail"]
      detail = {
        eventName = [
          "DeleteTrail",
          "StopLogging",
          "UpdateTrail",
          "PutBucketPolicy",
          "AuthorizeSecurityGroupIngress",
          "StopInstances",
          "TerminateInstances",
        ]
        sourceIPAddress = [{ "anything-but" = "autoscaling.amazonaws.com" }]
      }
    })

    data-protection = jsonencode({
      detail-type = ["AWS API Call via CloudTrail"]
      detail = {
        "$or" = [
          {
            eventName = [
              "ScheduleKeyDeletion",
              "DisableKey",
              "PutKeyPolicy",
              "DeleteDBSnapshot",
              "DeleteDBClusterSnapshot",
              "ModifySnapshotAttribute",
              "ModifyDBSnapshotAttribute",
              "ModifyDBClusterSnapshotAttribute",
              "DeleteBucket",
              "PutBucketVersioning",
              "PutBucketLifecycle",
              "PutBucketLifecycleConfiguration",
              "DeleteSecret",
              "DeleteRepository",
              "BatchDeleteImage",
              "DeleteCluster",
              "CreateAccessEntry",
              "UpdateAccessEntry",
              "DeleteAccessEntry",
              "AssociateAccessPolicy",
              "DisassociateAccessPolicy",
              "DeleteRecoveryPoint",
              "DeleteBackupVault",
              "UpdateRecoveryPointLifecycle",
              "UpdateBackupPlan",
            ]
          },
          {
            eventName = ["DeleteDBCluster", "DeleteDBInstance"]
            errorCode = [{ exists = true }]
          },
          {
            eventName         = ["ModifyDBCluster", "ModifyDBInstance"]
            requestParameters = { deletionProtection = [false] }
          },
          {
            eventName = ["UpdateClusterConfig"]
            requestParameters = {
              logging = {
                clusterLogging = {
                  types   = ["audit", "authenticator"]
                  enabled = [false]
                }
              }
            }
          },
          {
            eventSource  = ["ec2.amazonaws.com"]
            eventName    = ["DeleteSnapshot"]
            userIdentity = { invokedBy = [{ exists = false }, { "anything-but" = "dlm.amazonaws.com" }] }
          },
          {
            eventSource = ["ssm.amazonaws.com"]
            eventName   = ["StartSession", "ResumeSession"]
          },
        ]
      }
    })
    iam-calls = jsonencode({
      source      = ["aws.iam"]
      detail-type = ["AWS API Call via CloudTrail"]
      detail = {
        eventName = [
          "CreateUser", "DeleteUser", "CreateRole", "DeleteRole",
          "CreateAccessKey", "DeleteAccessKey", "AttachUserPolicy", "AttachRolePolicy",
          "PutUserPolicy", "PutRolePolicy", "PutGroupPolicy", "AttachGroupPolicy",
          "AddUserToGroup", "UpdateAssumeRolePolicy",
          "CreatePolicyVersion", "SetDefaultPolicyVersion",
          "CreateLoginProfile", "UpdateLoginProfile", "DeactivateMFADevice",
          "CreateOpenIDConnectProvider", "CreateSAMLProvider",
        ]
        sourceIPAddress = [{ "anything-but" = "autoscaling.amazonaws.com" }]
      }
    })
    root-read-only-calls = jsonencode({
      detail-type = ["AWS API Call via CloudTrail"]
      detail = {
        userIdentity = { type = ["Root"] }
        readOnly     = [true]
      }
    })
  }
}
