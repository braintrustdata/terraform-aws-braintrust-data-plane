locals {
  api_url      = "https://${var.ingress.domain_name}"
  api_name     = "braintrust-api"
  gateway_name = "braintrust-ai-gateway"
  api_port     = 8000
  gateway_port = 8080
  secrets = {
    PG_URL                   = { arn = var.infrastructure.postgres_secret_arn, version_id = var.infrastructure.postgres_secret_version_id }
    REDIS_URL                = { arn = var.infrastructure.redis_secret_arn, version_id = var.infrastructure.redis_secret_version_id }
    FUNCTION_SECRET_KEY      = { arn = var.infrastructure.function_secret_arn, version_id = null }
    SERVICE_TOKEN_SECRET_KEY = { arn = var.infrastructure.service_token_secret_arn, version_id = null }
    BRAINSTORE_LICENSE_KEY = {
      arn        = var.infrastructure.loop_runtime == null ? var.brainstore_license_secret_arn : var.infrastructure.loop_runtime.license_secret_arn
      version_id = null
    }
  }

  secret_annotations = {
    pod = {
      "checksum/runtime-secret-versions" = sha256(jsonencode({
        for key, secret in data.aws_secretsmanager_secret_version.runtime : key => secret.version_id
      }))
    }
  }

  quarantine = var.infrastructure.quarantine
  api_environment = merge(
    {
      BRAINTRUST_DEPLOYMENT_NAME = var.infrastructure.deployment_name
      WHITELISTED_ORIGINS        = join(",", var.infrastructure.whitelisted_origins)
      AWS_REGION                 = var.infrastructure.region
      AI_PROXY_FN_URL            = "http://${local.api_name}:${local.api_port}"
    },
    var.infrastructure.loop_runtime == null ? {} : {
      LOOP_RUNTIME_URL = var.infrastructure.loop_runtime.url
    },
    var.infrastructure.attachment_bucket == null ? {} : {
      ATTACHMENT_BUCKET = var.infrastructure.attachment_bucket
    },
    local.quarantine == null ? {} : {
      QUARANTINE_FUNCTION_ROLE                          = local.quarantine.role_arn
      QUARANTINE_PRIVATE_SUBNET_1_ID                    = local.quarantine.subnet_ids[0]
      QUARANTINE_PRIVATE_SUBNET_2_ID                    = local.quarantine.subnet_ids[1]
      QUARANTINE_PRIVATE_SUBNET_3_ID                    = local.quarantine.subnet_ids[2]
      QUARANTINE_PUB_PRIVATE_VPC_DEFAULT_SECURITY_GROUP = local.quarantine.security_group_id
      QUARANTINE_PUB_PRIVATE_VPC_ID                     = local.quarantine.vpc_id
      QUARANTINE_PROXY_URL                              = coalesce(local.quarantine.proxy_url, "${local.api_url}/v1/proxy")
    },
  )

  services_selector   = { "braintrust/workload" = "services" }
  brainstore_selector = { "braintrust/workload" = "brainstore" }
  brainstore_volumes = {
    objectStoreCacheFileSize = "${floor(var.infrastructure.ephemeral_storage_gib * 0.75)}Gi"
    volume                   = { sizeLimit = "${floor(var.infrastructure.ephemeral_storage_gib * 0.85)}Gi" }
    ephemeralStorage = {
      request = "${var.infrastructure.ephemeral_storage_gib}Gi"
      limit   = "${var.infrastructure.ephemeral_storage_gib}Gi"
    }
  }
  brainstore_scheduling = {
    annotations  = local.secret_annotations
    nodeSelector = local.brainstore_selector
    tolerations = [{
      key      = "braintrust/workload"
      operator = "Equal"
      value    = "brainstore"
      effect   = "NoSchedule"
    }]
    podLabels = local.brainstore_selector
    affinity = {
      podAntiAffinity = {
        requiredDuringSchedulingIgnoredDuringExecution = [{
          labelSelector = { matchLabels = local.brainstore_selector }
          topologyKey   = "kubernetes.io/hostname"
        }]
      }
    }
    podDisruptionBudget = { enabled = true, maxUnavailable = 1 }
    strategy = {
      type          = "RollingUpdate"
      rollingUpdate = { maxSurge = 1, maxUnavailable = 0 }
    }
    extraEnvVars = [
      { name = "AWS_REGION", value = var.infrastructure.region },
      { name = "BRAINSTORE_LOCKS_URI", value = "s3://${var.infrastructure.brainstore_bucket}/${trim(var.infrastructure.locks_s3_path, "/")}" },
      { name = "SERVICE_TOKEN_SECRET_KEY", valueFrom = { secretKeyRef = { name = "braintrust-secrets", key = "SERVICE_TOKEN_SECRET_KEY" } } },
    ]
  }
  brainstore_role = merge(local.brainstore_volumes, local.brainstore_scheduling, {
    resources = {
      requests = { cpu = "16", memory = "64Gi" }
      limits   = { cpu = "24", memory = "96Gi" }
    }
  })
  helm_values = {
    cloud                      = "aws"
    brainstoreWalFooterVersion = var.infrastructure.wal_footer_version
    skipPgForBrainstoreObjects = var.infrastructure.skip_pg_objects
    global = {
      namespace             = var.infrastructure.namespace
      orgName               = var.infrastructure.org_name
      primaryOrgName        = var.infrastructure.primary_org_name
      allowedOrgIds         = var.infrastructure.allowed_org_ids
      controlPlaneTelemetry = var.infrastructure.telemetry
    }
    objectStorage = {
      aws = {
        brainstoreBucket = var.infrastructure.brainstore_bucket
        responseBucket   = var.infrastructure.response_bucket
        codeBundleBucket = var.infrastructure.code_bundle_bucket
      }
    }
    api = {
      annotations  = local.secret_annotations
      name         = local.api_name
      nodeSelector = local.services_selector
      service      = { port = local.api_port }
      extraEnvVars = concat(
        [for name, value in local.api_environment : { name = name, value = value }],
        [{ name = "SERVICE_TOKEN_SECRET_KEY", valueFrom = { secretKeyRef = { name = "braintrust-secrets", key = "SERVICE_TOKEN_SECRET_KEY" } } }],
      )
      allowCodeFunctionExecution = false
      podDisruptionBudget        = { enabled = true, maxUnavailable = 1 }
    }
    aiGateway = {
      annotations      = local.secret_annotations
      enabled          = true
      useGateway       = true
      name             = local.gateway_name
      service          = { port = local.gateway_port }
      nodeSelector     = local.services_selector
      region           = var.infrastructure.region
      braintrustAppUrl = var.infrastructure.app_url
    }
    brainstore = merge(
      { locksBackend = "objectStorage" },
      {
        for role, replicas in var.infrastructure.brainstore_replicas :
        role => merge(local.brainstore_role, { replicas = replicas })
      }
    )
  }
}

data "aws_secretsmanager_secret_version" "runtime" {
  for_each   = local.secrets
  secret_id  = each.value.arn
  version_id = each.value.version_id
}

resource "kubernetes_namespace_v1" "braintrust" {
  metadata {
    name = var.infrastructure.namespace
  }
}

resource "kubernetes_secret_v1" "braintrust" {
  metadata {
    name      = "braintrust-secrets"
    namespace = kubernetes_namespace_v1.braintrust.metadata[0].name
  }

  data = { for key, secret in data.aws_secretsmanager_secret_version.runtime : key => secret.secret_string }
  type = "Opaque"
}

resource "helm_release" "braintrust" {
  name          = "braintrust"
  repository    = "oci://public.ecr.aws/braintrust/helm"
  chart         = "braintrust"
  version       = var.helm_chart_version
  namespace     = kubernetes_secret_v1.braintrust.metadata[0].namespace
  wait          = true
  wait_for_jobs = true
  timeout       = 3000

  values = [yamlencode(local.helm_values)]

  lifecycle {
    precondition {
      condition     = !var.ingress.internal || local.quarantine == null || try(trimspace(local.quarantine.proxy_url) != "", false)
      error_message = "An internal API with Quarantine enabled needs quarantine_proxy_url reachable from the Quarantine VPC."
    }
  }
}
