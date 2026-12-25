# argocd

Installs the Argo CD Helm chart. The local admin account is off, `role:org-admin` cannot open a
shell in a pod, and a Dex configuration with a literal secret fails the plan, because Helm values
are printed in plan output. Everything else in the chart is set through `values`.

The module creates no secrets. Argo CD reads repository credentials from Secrets labelled
`argocd.argoproj.io/secret-type: repository` or `repo-creds`, and resolves `$<secret>:<key>` in
`dex_config` from Secrets labelled `app.kubernetes.io/part-of: argocd`. Create both outside the
module, for example with External Secrets Operator, so that no key reaches the Terraform state.

## Usage

```hcl
module "argocd" {
  source = "github.com/pipetail/terraform//modules/argocd?ref=argocd-v1.0.0"

  chart_version      = "10.20.12"
  hostname           = "argocd.example.com"
  ingress_class_name = "traefik"
  server_insecure    = true

  dex_config = <<-EOT
    connectors:
      - type: github
        id: github
        name: GitHub
        config:
          clientID: $argocd-dex:clientID
          clientSecret: $argocd-dex:clientSecret
          orgs:
            - name: example-org
  EOT

  rbac_records = "g, example-org:platform, role:org-admin"

  values = [yamlencode({
    controller = { resources = { requests = { memory = "768Mi" } } }
  })]
}
```

With `admin_enabled = false` and no `dex_config` nobody can sign in to the UI. Access is then only
through `kubectl` and `argocd --core`.

## Moving an existing release into the module

Keep `name` and `namespace`, because a change of either replaces the release. Move the release, and
keep the Secrets that a local module created by moving them to the root:

```hcl
moved {
  from = module.argocd_local.helm_release.this
  to   = module.argocd.helm_release.this
}

moved {
  from = module.argocd_local.kubernetes_secret_v1.repo_creds
  to   = kubernetes_secret_v1.argocd_repo_creds
}
```

Pin the `chart_version` and `image_tag` that run now, and upgrade in a later change. Before the
apply, render the old and the new values with `helm template` and compare the manifests.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.2.0 |
| <a name="requirement_helm"></a> [helm](#requirement\_helm) | >= 2.8.0, < 4.0.0 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_helm"></a> [helm](#provider\_helm) | >= 2.8.0, < 4.0.0 |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [helm_release.this](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_admin_enabled"></a> [admin\_enabled](#input\_admin\_enabled) | Enable the local admin account. It signs in with a password and skips the identity provider and its second factor. | `bool` | `false` | no |
| <a name="input_atomic"></a> [atomic](#input\_atomic) | Roll back a failed upgrade and purge a failed install | `bool` | `true` | no |
| <a name="input_chart_version"></a> [chart\_version](#input\_chart\_version) | Version of the argo-cd chart, from https://artifacthub.io/packages/helm/argo/argo-cd. It has no default, so an Argo CD upgrade is always a change in the calling repository. | `string` | n/a | yes |
| <a name="input_create_namespace"></a> [create\_namespace](#input\_create\_namespace) | Let Helm create the namespace when it does not exist | `bool` | `true` | no |
| <a name="input_dex_config"></a> [dex\_config](#input\_dex\_config) | Dex configuration as YAML, see https://argo-cd.readthedocs.io/en/stable/operator-manual/user-management/#dex. Unset, Dex is not installed. Secrets must be references such as $argocd-dex:clientSecret, because the value ends up in plan output and in the argocd-cm ConfigMap. | `string` | `null` | no |
| <a name="input_hostname"></a> [hostname](#input\_hostname) | Hostname of the Argo CD web UI and API. Unset, the chart creates no ingress and the server is reachable only inside the cluster. | `string` | `null` | no |
| <a name="input_image_tag"></a> [image\_tag](#input\_image\_tag) | Argo CD image tag that overrides the one the chart ships, for a security release that has no chart yet. Move it or unset it with every chart\_version change. | `string` | `null` | no |
| <a name="input_ingress_class_name"></a> [ingress\_class\_name](#input\_ingress\_class\_name) | Ingress class of the server ingress. Unset, the cluster's default class applies. | `string` | `null` | no |
| <a name="input_max_history"></a> [max\_history](#input\_max\_history) | Number of release revisions Helm keeps. 0 keeps all of them. | `number` | `0` | no |
| <a name="input_name"></a> [name](#input\_name) | Helm release name | `string` | `"argocd"` | no |
| <a name="input_namespace"></a> [namespace](#input\_namespace) | Kubernetes namespace to deploy to | `string` | `"argocd"` | no |
| <a name="input_org_admin_application_actions"></a> [org\_admin\_application\_actions](#input\_org\_admin\_application\_actions) | Actions that role:org-admin may take on every application. Use ["get", "sync"] to keep changes in Git only. | `list(string)` | <pre>[<br/>  "*"<br/>]</pre> | no |
| <a name="input_rbac_records"></a> [rbac\_records](#input\_rbac\_records) | RBAC records added after the built-in role:org-admin, see https://argo-cd.readthedocs.io/en/stable/operator-manual/rbac/. A group gets nothing until a record binds it. | `string` | `""` | no |
| <a name="input_server_insecure"></a> [server\_insecure](#input\_server\_insecure) | Serve plain HTTP from argocd-server. Set it when TLS ends at or before the ingress controller, which otherwise loops on the redirect to HTTPS. | `bool` | `false` | no |
| <a name="input_values"></a> [values](#input\_values) | Extra Helm values documents as YAML, for example resources, metrics or ingress annotations. Later documents win over earlier ones and over the module. Plans print them, so they must hold no secret. | `list(string)` | `[]` | no |
| <a name="input_wait"></a> [wait](#input\_wait) | Wait until all resources are ready before the release counts as successful | `bool` | `true` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_namespace"></a> [namespace](#output\_namespace) | Namespace Argo CD runs in, for the repository and Dex secrets |
<!-- END_TF_DOCS -->
