# With version_override, resolve the guest image tag to its digest on ECR
# Public, which Firecracker workers require for prewarm templates. ECR Public
# needs an anonymous pull token even for public images.
locals {
  guest_repository = "braintrust/codex-runtime"
}

data "http" "guest_token" {
  count = local.version_override == null ? 0 : 1
  url   = "https://public.ecr.aws/token/?scope=repository:${local.guest_repository}:pull"

  lifecycle {
    postcondition {
      condition     = self.status_code == 200
      error_message = "Couldn't get an ECR Public pull token for ${local.guest_repository} (HTTP ${self.status_code})."
    }
  }
}

data "http" "guest_manifest" {
  count  = local.version_override == null ? 0 : 1
  url    = "https://public.ecr.aws/v2/${local.guest_repository}/manifests/${local.version_override}"
  method = "HEAD"
  request_headers = {
    Authorization = "Bearer ${jsondecode(data.http.guest_token[0].response_body).token}"
    Accept = join(", ", [
      "application/vnd.oci.image.index.v1+json",
      "application/vnd.docker.distribution.manifest.list.v2+json",
      "application/vnd.oci.image.manifest.v1+json",
      "application/vnd.docker.distribution.manifest.v2+json",
    ])
  }

  lifecycle {
    postcondition {
      condition     = self.status_code == 200 && can(regex("^sha256:[0-9a-f]{64}$", self.response_headers["Docker-Content-Digest"]))
      error_message = "public.ecr.aws/${local.guest_repository}:${local.version_override} isn't published (HTTP ${self.status_code}), so loop_runtime_version_override can't be used for Sandbox Service."
    }
  }
}
