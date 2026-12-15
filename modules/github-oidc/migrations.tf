// The provider became optional (create_oidc_provider): keep existing callers'
// provider in state instead of replacing it.
moved {
  from = aws_iam_openid_connect_provider.github
  to   = aws_iam_openid_connect_provider.github[0]
}
