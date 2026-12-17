# External IAM example

Deploys a data plane when your security team creates the IAM and you deploy everything else.

## What is this?

With `create_iam = false` the module creates no IAM role, policy or instance profile, no S3 bucket policy and no Lambda permission. It looks up each role and the Brainstore instance profile that your security team created, and it fails the plan unless every one carries `BraintrustIAMOwner = customer`. You still own the buckets, log groups, functions, compute and the KMS key.

Apply the security team's standalone IAM module first. It creates the Gateway
signing key and publishes it as `alias/braintrust/<deployment_name>/gateway-usage`.
The data plane reads that key's ARN and public key in the same account and region
and configures its workloads. The data-plane Terraform identity needs
`kms:GetPublicKey` on the signer. Deployments that supply their own signer can
continue to set `ai_gateway_usage_signing_key` and the matching API public key.

This is for new stacks only. The first apply creates `terraform_data.iam_ownership_mode`, which records the `create_iam` value and fails any later plan that changes it. A flip to external mode would plan to destroy every role the stack created, and that stops every workload.

## Before you start

- Your security team runs `modules/iam` on its own with `iam_owner = "customer"`, in the same account and region, with the same `deployment_name`, `override_iam_names` and feature flags that you set here. It creates every role this stack looks up. It creates no default role and no AIProxy invoke role.
- The roles carry `BraintrustIAMOwner = customer`. `modules/iam` sets it for you. It also sets `BraintrustIAMDeploymentRegion`, the region you pass it, and `BraintrustIAMConfigHash`, a hash of the inputs that shape the policies. This stack checks both against its own region and inputs.
- A supplied main VPC and, with quarantine, a supplied quarantine VPC and its three private subnets. External mode rejects a module-managed VPC.
- Your security team applies the TLS-only bucket policies on the three module-created buckets. The module writes none of them, and it doesn't check that they exist.
- The service-linked roles that your deployment needs. Run `scripts/create-service-linked-roles.sh` for the Auto Scaling role.

External mode needs supplied networks, and it rejects several features and inputs. [MIGRATION_V8.md](../../MIGRATION_V8.md#what-external-mode-rejects) lists them. It also shows the standalone `modules/iam` call, the inputs both calls must match and what to provide before the first apply.

## How do I configure this thing?

1. Copy this directory into your own repository.
2. Edit `provider.tf` for your AWS account, region and credential profile.
3. Edit `terraform.tf` for your remote backend.
4. Edit `main.tf` for your organization, networks and capacity.
5. Supply `brainstore_license_key` through your deployment environment or secret manager.

Roles and the instance profile resolve in this order:

| Input | Behavior |
| --- | --- |
| Nothing | The module looks up the default names, such as `braintrust-APIHandlerRole`, which come from `deployment_name`. |
| `override_iam_names` | A sparse map keyed `role.<key>` or `instance_profile.brainstore`, with `name` and `path`. A field you leave out keeps its default. |
| `existing_iam` | A role entry takes an `arn`, and the instance profile entry takes an `arn` or a `name`. The module reads each one back and applies the same checks. |

## What does the module check?

Each lookup is a postcondition, so a failure stops the plan.

1. A role tagged `BraintrustIAMOwner = braintrust` fails with a message that a module-managed stack owns it. Setting `create_iam = false` would destroy it.
2. A role with no tag fails too. A stack that skipped v7.3.0 never received the `braintrust` tag.
3. The role's ARN must be in this partition and account, and its path must match the override or `/`.
4. No two roles may resolve to the same name.
5. The instance profile must hold the Brainstore role.

Two more checks run on the roles that your security team created, and they fail the plan too. They aren't on the lookups, so an unrelated change to a resource behind one of these inputs can't defer the lookups.

6. The `BraintrustIAMDeploymentRegion` tag must equal this stack's region. IAM is global, so without this check a standalone call with the wrong `region` builds policies for the wrong region, and the services fail with `AccessDenied` at runtime.
7. The `BraintrustIAMConfigHash` tag must equal the hash of this stack's inputs. The feature gates in `main.tf` above are part of the hash, so a standalone call that leaves one out, or sets another value, fails here and not at runtime.

The principal that runs your security team's standalone call needs `iam:TagRole`, `iam:TagPolicy` and `iam:TagInstanceProfile` and the matching `iam:List*Tags` actions on every apply, because the hash tag changes whenever a hashed input does. It needs `iam:Untag*` only when a tag key goes away, for example when `iam_owner` leaves `customer` or a `custom_tags` key is removed. Service control policies, organization tag policies and permissions boundaries must allow the new tag keys. A failed `TagRole` leaves the old hash on a role while its policies are already updated.

Both messages name the roles that don't match and print the expected value. When you change one of the hashed inputs, your security team applies the same change first, because this stack's plan fails until their roles carry the new hash. [MIGRATION_V8.md](../../MIGRATION_V8.md#external-iam-mode-create_iam--false) lists the inputs and the steps for removing one.

## What happens in the first few minutes of a new stack?

Alias-based KMS authorization can take a few minutes after the alias exists. If you see `AccessDenied` on KMS or Secrets Manager from the first API deployment, the migration, quarantine warmup or Brainstore, apply again. If that plan shows no changes, force a new API ECS deployment or start a Brainstore instance refresh. See "The first minutes of a new stack" in [MIGRATION_V8.md](../../MIGRATION_V8.md).

## Teardown

A plain `terraform destroy` works. Destroy this stack before your security team deletes the roles, because the lookups run on destroy plans too.

## Resources

- [MIGRATION_V8.md](../../MIGRATION_V8.md#external-iam-mode-create_iam--false) - The ownership checks, the rejections, security's standalone call and teardown in full.
