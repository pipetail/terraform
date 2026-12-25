output "namespace" {
  description = "Namespace Argo CD runs in, for the repository and Dex secrets"
  value       = helm_release.this.namespace
}
