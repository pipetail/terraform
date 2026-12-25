mock_provider "helm" {}

variables {
  chart_version = "10.20.12"
}

run "installs_a_private_argo_cd_by_default" {
  command = plan

  assert {
    condition     = helm_release.this.version == "10.20.12" && helm_release.this.repository == "oci://ghcr.io/argoproj/argo-helm"
    error_message = "The release must install the chart version the caller pins, from the OCI registry."
  }

  assert {
    condition     = yamldecode(helm_release.this.values[0]).server.ingress == { enabled = false }
    error_message = "Without a hostname the server must have no ingress."
  }

  assert {
    condition     = yamldecode(helm_release.this.values[0]).dex.enabled == false
    error_message = "Without dex_config Dex must not be installed."
  }

  assert {
    condition     = yamldecode(helm_release.this.values[0]).global == {}
    error_message = "Without image_tag the chart must choose the image."
  }

  assert {
    condition     = yamldecode(helm_release.this.values[0]).configs.params == {}
    error_message = "argocd-server must keep serving TLS by default."
  }
}

run "keeps_the_local_admin_off_unless_asked" {
  command = plan

  assert {
    condition     = yamldecode(helm_release.this.values[0]).configs.cm["admin.enabled"] == "false"
    error_message = "The local admin account must be off by default."
  }
}

run "enables_the_local_admin_on_request" {
  command = plan

  variables {
    admin_enabled = true
  }

  assert {
    condition     = yamldecode(helm_release.this.values[0]).configs.cm["admin.enabled"] == "true"
    error_message = "admin_enabled must turn the local admin account on."
  }
}

run "org_admin_has_no_exec" {
  command = plan

  assert {
    condition     = !strcontains(yamldecode(helm_release.this.values[0]).configs.rbac["policy.csv"], "exec")
    error_message = "role:org-admin must not be able to open a shell in a pod."
  }

  assert {
    condition     = strcontains(yamldecode(helm_release.this.values[0]).configs.rbac["policy.csv"], "p, role:org-admin, applications, *, */*, allow\n")
    error_message = "role:org-admin must manage applications by default."
  }
}

run "limits_org_admin_and_binds_a_group" {
  command = plan

  variables {
    org_admin_application_actions = ["get", "sync"]
    rbac_records                  = <<-EOT
      g, example-org:platform, role:org-admin
    EOT
  }

  assert {
    condition = (
      strcontains(yamldecode(helm_release.this.values[0]).configs.rbac["policy.csv"], "p, role:org-admin, applications, sync, */*, allow\n") &&
      !strcontains(yamldecode(helm_release.this.values[0]).configs.rbac["policy.csv"], "applications, *,")
    )
    error_message = "org_admin_application_actions must replace the wildcard."
  }

  assert {
    condition     = endswith(yamldecode(helm_release.this.values[0]).configs.rbac["policy.csv"], "\ng, example-org:platform, role:org-admin\n")
    error_message = "rbac_records must follow the built-in role on lines of their own."
  }
}

run "signs_in_through_dex_behind_an_ingress" {
  command = plan

  variables {
    hostname           = "argocd.example.com"
    ingress_class_name = "traefik"
    server_insecure    = true
    image_tag          = "v3.6.7"
    dex_config         = <<-EOT
      connectors:
        - type: github
          id: github
          name: GitHub
          config:
            clientID: $argocd-dex:clientID
            clientSecret: $argocd-dex:clientSecret
    EOT
  }

  assert {
    condition = yamldecode(helm_release.this.values[0]).server == {
      extraArgs = ["--dex-server-strict-tls=false"]
      ingress   = { enabled = true, hostname = "argocd.example.com", ingressClassName = "traefik" }
    }
    error_message = "The server must get the ingress and accept the certificate Dex signs itself."
  }

  assert {
    condition = (
      yamldecode(helm_release.this.values[0]).configs.cm.url == "https://argocd.example.com" &&
      yamldecode(yamldecode(helm_release.this.values[0]).configs.cm["dex.config"]).connectors[0].config.clientSecret == "$argocd-dex:clientSecret"
    )
    error_message = "argocd-cm must carry the public URL and the Dex configuration unchanged."
  }

  assert {
    condition = (
      yamldecode(helm_release.this.values[0]).configs.params["server.insecure"] == true &&
      yamldecode(helm_release.this.values[0]).global.image.tag == "v3.6.7"
    )
    error_message = "server_insecure and image_tag must reach the chart."
  }
}

run "accepts_a_reference_to_a_secret_with_secret_in_its_name" {
  command = plan

  variables {
    dex_config = <<-EOT
      connectors:
        - type: github
          config:
            clientSecret: $github-secret:clientSecret
        - {type: ldap, config: {bindPW: "$ldap-password:bindPW"}}
    EOT
  }

  assert {
    condition     = yamldecode(helm_release.this.values[0]).dex.enabled == true
    error_message = "A reference must pass, whatever the Secret is called."
  }
}

run "rejects_a_literal_secret_in_json" {
  command = plan

  variables {
    dex_config = "{\"connectors\": [{\"config\": {\"clientSecret\":\"literal\"}}]}"
  }

  expect_failures = [var.dex_config]
}

run "rejects_a_literal_client_secret" {
  command = plan

  variables {
    dex_config = <<-EOT
      connectors:
        - type: github
          config:
            clientID: $argocd-dex:clientID
            clientSecret: "not-a-reference"
    EOT
  }

  expect_failures = [var.dex_config]
}

run "rejects_a_literal_ldap_password" {
  command = plan

  variables {
    dex_config = <<-EOT
      connectors:
        - type: ldap
          config:
            bindPW: not-a-reference
    EOT
  }

  expect_failures = [var.dex_config]
}

run "appends_the_callers_values_last" {
  command = plan

  variables {
    values = ["controller:\n  resources:\n    requests:\n      memory: 768Mi\n"]
  }

  assert {
    condition     = length(helm_release.this.values) == 2 && yamldecode(helm_release.this.values[1]).controller.resources.requests.memory == "768Mi"
    error_message = "The caller's values must come after the module's, so they win."
  }
}
