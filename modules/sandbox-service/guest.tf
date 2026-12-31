# Look up the release tag when overridden, or verify the default digest in ECR.
# Keep both data sources present when a caller computes the override at apply.
locals {
  guest_repository = "braintrust/codex-runtime"
  guest_reference  = coalesce(local.version_override, local.versions["codex-runtime"])
}

data "http" "guest_token" {
  url = "https://public.ecr.aws/token/?scope=repository:${local.guest_repository}:pull"

  retry {
    attempts     = 5
    min_delay_ms = 500
    max_delay_ms = 5000
  }
  request_timeout_ms = 10000

  lifecycle {
    postcondition {
      condition     = self.status_code == 200
      error_message = "Couldn't get an ECR Public pull token for ${local.guest_repository} (HTTP ${self.status_code})."
    }
  }
}

data "http" "guest_manifest" {
  url    = "https://public.ecr.aws/v2/${local.guest_repository}/manifests/${local.guest_reference}"
  method = "HEAD"
  request_headers = {
    Authorization = "Bearer ${try(jsondecode(data.http.guest_token.response_body).token, "")}"
    Accept = join(", ", [
      "application/vnd.oci.image.index.v1+json",
      "application/vnd.docker.distribution.manifest.list.v2+json",
      "application/vnd.oci.image.manifest.v1+json",
      "application/vnd.docker.distribution.manifest.v2+json",
    ])
  }

  retry {
    attempts     = 5
    min_delay_ms = 500
    max_delay_ms = 5000
  }
  request_timeout_ms = 10000

  lifecycle {
    postcondition {
      condition     = self.status_code == 200 && (local.version_override == null || can(regex("^sha256:[0-9a-f]{64}$", self.response_headers["Docker-Content-Digest"])))
      error_message = "Could not resolve Sandbox Service guest ${local.guest_repository} at ${local.guest_reference} in ECR Public (HTTP ${self.status_code})."
    }
  }
}
