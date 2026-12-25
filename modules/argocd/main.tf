locals {
  org_admin_policy = concat(
    ["p, role:org-admin, projects, *, *, allow"],
    [for action in var.org_admin_application_actions : "p, role:org-admin, applications, ${action}, */*, allow"],
    [for action in ["get", "update", "create"] : "p, role:org-admin, clusters, ${action}, *, allow"],
    [for action in ["get", "create", "update", "delete"] : "p, role:org-admin, repositories, ${action}, *, allow"],
    ["p, role:org-admin, logs, get, *, allow"],
  )

  base_values = {
    global = var.image_tag == null ? {} : { image = { tag = var.image_tag } }

    dex = { enabled = var.dex_config != null }

    server = {
      # Dex signs its own certificate, and a strict argocd-server refuses every login through it.
      extraArgs = var.dex_config == null ? [] : ["--dex-server-strict-tls=false"]
      ingress = merge(
        { enabled = var.hostname != null },
        var.hostname == null ? {} : { hostname = var.hostname },
        var.ingress_class_name == null ? {} : { ingressClassName = var.ingress_class_name },
      )
    }

    configs = {
      params = var.server_insecure ? { "server.insecure" = true } : {}
      rbac   = { "policy.csv" = join("\n", concat(local.org_admin_policy, [trimspace(var.rbac_records), ""])) }
      cm = merge(
        { "admin.enabled" = tostring(var.admin_enabled) },
        var.hostname == null ? {} : { url = "https://${var.hostname}" },
        var.dex_config == null ? {} : { "dex.config" = var.dex_config },
      )
    }
  }
}

resource "helm_release" "this" {
  name      = var.name
  namespace = var.namespace
  # Not https://argoproj.github.io/argo-helm: its index points at GitHub downloads that fail at times.
  repository       = "oci://ghcr.io/argoproj/argo-helm"
  chart            = "argo-cd"
  version          = var.chart_version
  atomic           = var.atomic
  wait             = var.wait
  max_history      = var.max_history
  create_namespace = var.create_namespace

  # Plans print this list in plain text, also values marked sensitive.
  values = concat([yamlencode(local.base_values)], var.values)
}
