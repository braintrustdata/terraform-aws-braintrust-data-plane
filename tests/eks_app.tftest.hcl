mock_provider "aws" {
  mock_data "aws_secretsmanager_secret_version" {
    defaults = {
      secret_string = "test-secret-value"
      version_id    = "b652135a-afec-4b9b-8ca2-c2580febfd08"
    }
  }
}

mock_provider "helm" {}
mock_provider "kubernetes" {}

variables {
  infrastructure = {
    cluster_name               = "bt-test-eks"
    namespace                  = "braintrust"
    region                     = "us-east-1"
    deployment_name            = "bt-test"
    vpc_id                     = "vpc-123"
    private_subnet_ids         = ["subnet-1", "subnet-2", "subnet-3"]
    node_security_group_id     = "sg-123"
    services_autoscaling_group = "bt-test-services"
    tags                       = { BraintrustDeploymentName = "bt-test" }

    org_name            = "test-org"
    primary_org_name    = "test-org"
    allowed_org_ids     = ""
    telemetry           = "status"
    app_url             = "https://www.braintrust.dev"
    whitelisted_origins = ["https://www.braintrust.dev"]

    brainstore_bucket     = "bt-test-brainstore"
    response_bucket       = "bt-test-responses"
    code_bundle_bucket    = "bt-test-code-bundles"
    locks_s3_path         = "/locks"
    ephemeral_storage_gib = 1400
    brainstore_replicas   = { reader = 2, fastreader = 2, writer = 1, automationwriter = 0 }
    wal_footer_version    = "v3"
    skip_pg_objects       = "all"

    postgres_secret_arn        = "arn:aws:secretsmanager:us-east-1:123456789012:secret:postgres"
    postgres_secret_version_id = "85d6533b-90fb-494a-a772-a8a425f60926"
    redis_secret_arn           = "arn:aws:secretsmanager:us-east-1:123456789012:secret:redis"
    redis_secret_version_id    = "b652135a-afec-4b9b-8ca2-c2580febfd08"
    function_secret_arn        = "arn:aws:secretsmanager:us-east-1:123456789012:secret:functions"
    service_token_secret_arn   = "arn:aws:secretsmanager:us-east-1:123456789012:secret:service-token"
    quarantine                 = null
  }
  brainstore_license_secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:license"
  ingress = {
    domain_name     = "api.example.com"
    certificate_arn = "arn:aws:acm:us-east-1:123456789012:certificate/66e9b45b-3952-4bfd-bc55-028bda027a56"
    route53_zone_id = "Z1111111111111"
    source_cidrs    = ["10.0.0.0/8"]
  }
}

run "renders_aws_application_and_private_ingress" {
  command = plan

  module {
    source = "./modules/eks-app"
  }

  assert {
    condition = (
      local.helm_values.aiGateway.enabled &&
      local.helm_values.aiGateway.useGateway &&
      local.helm_values.api.nodeSelector["braintrust/workload"] == "services" &&
      aws_lb.api.internal &&
      alltrue([for service in kubernetes_service_v1.ingress : service.spec[0].type == "NodePort"])
    )
    error_message = "The AWS application should route API and Gateway through private ingress on the services pool."
  }

  assert {
    condition = alltrue([
      for role in [local.helm_values.brainstore.reader, local.helm_values.brainstore.fastreader, local.helm_values.brainstore.writer] :
      role.ephemeralStorage.request == "1400Gi" &&
      role.ephemeralStorage.limit == "1400Gi" &&
      role.volume.sizeLimit == "1190Gi" &&
      role.nodeSelector["braintrust/workload"] == "brainstore" &&
      role.tolerations[0].value == "brainstore" &&
      role.affinity.podAntiAffinity.requiredDuringSchedulingIgnoredDuringExecution[0].topologyKey == "kubernetes.io/hostname"
    ])
    error_message = "Each Brainstore role must reserve the NVMe budget and schedule on its own Brainstore node."
  }

  assert {
    condition = (
      data.aws_secretsmanager_secret_version.runtime["PG_URL"].version_id == var.infrastructure.postgres_secret_version_id &&
      data.aws_secretsmanager_secret_version.runtime["REDIS_URL"].version_id == var.infrastructure.redis_secret_version_id &&
      !local.helm_values.api.allowCodeFunctionExecution
    )
    error_message = "Use the infrastructure's native Postgres and Redis URLs, and leave in-process function execution disabled."
  }
}
