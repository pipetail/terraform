moved {
  from = aws_iam_role_policy.deny_data_reads
  to   = aws_iam_role_policy.investigation_reads
}
