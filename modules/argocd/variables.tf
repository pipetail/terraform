variable "name" {
  description = "Helm release name"
  type        = string
  default     = "argocd"
}

variable "namespace" {
  description = "Kubernetes namespace to deploy to"
  type        = string
  default     = "argocd"
}

variable "create_namespace" {
  description = "Let Helm create the namespace when it does not exist"
  type        = bool
  default     = true
}

variable "chart_version" {
  description = "Version of the argo-cd chart, from https://artifacthub.io/packages/helm/argo/argo-cd. It has no default, so an Argo CD upgrade is always a change in the calling repository."
  type        = string
}

variable "image_tag" {
  description = "Argo CD image tag that overrides the one the chart ships, for a security release that has no chart yet. Move it or unset it with every chart_version change."
  type        = string
  default     = null
}

variable "hostname" {
  description = "Hostname of the Argo CD web UI and API. Unset, the chart creates no ingress and the server is reachable only inside the cluster."
  type        = string
  default     = null
}

variable "ingress_class_name" {
  description = "Ingress class of the server ingress. Unset, the cluster's default class applies."
  type        = string
  default     = null
}

variable "server_insecure" {
  description = "Serve plain HTTP from argocd-server. Set it when TLS ends at or before the ingress controller, which otherwise loops on the redirect to HTTPS."
  type        = bool
  default     = false
}

variable "dex_config" {
  description = "Dex configuration as YAML, see https://argo-cd.readthedocs.io/en/stable/operator-manual/user-management/#dex. Unset, Dex is not installed. Secrets must be references such as $argocd-dex:clientSecret, because the value ends up in plan output and in the argocd-cm ConfigMap."
  type        = string
  default     = null

  validation {
    condition = var.dex_config == null ? true : alltrue([
      for value in regexall("(?i)(?:secret|password|bindpw)(?:[\"'][ \\t]*:|[ \\t]*:(?:\\s|$))[ \\t]*[\"']?([^\\s\"']?)", var.dex_config) : value[0] == "$"
    ])
    error_message = "Every secret, password and bindPW in dex_config must be a reference that starts with $, such as $argocd-dex:clientSecret."
  }
}

variable "admin_enabled" {
  description = "Enable the local admin account. It signs in with a password and skips the identity provider and its second factor."
  type        = bool
  default     = false
}

variable "org_admin_application_actions" {
  description = "Actions that role:org-admin may take on every application. Use [\"get\", \"sync\"] to keep changes in Git only."
  type        = list(string)
  default     = ["*"]
}

variable "rbac_records" {
  description = "RBAC records added after the built-in role:org-admin, see https://argo-cd.readthedocs.io/en/stable/operator-manual/rbac/. A group gets nothing until a record binds it."
  type        = string
  default     = ""
}

variable "values" {
  description = "Extra Helm values documents as YAML, for example resources, metrics or ingress annotations. Later documents win over earlier ones and over the module. Plans print them, so they must hold no secret."
  type        = list(string)
  default     = []
}

variable "atomic" {
  description = "Roll back a failed upgrade and purge a failed install"
  type        = bool
  default     = true
}

variable "wait" {
  description = "Wait until all resources are ready before the release counts as successful"
  type        = bool
  default     = true
}

variable "max_history" {
  description = "Number of release revisions Helm keeps. 0 keeps all of them."
  type        = number
  default     = 0
}
