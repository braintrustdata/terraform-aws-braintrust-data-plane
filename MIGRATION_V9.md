# Migrating to v9

Upgrade this module **one major version at a time**. Apply [v8.0.0](https://github.com/braintrustdata/terraform-aws-braintrust-data-plane/releases/tag/v8.0.0) before v9. v8.0.0 creates the code bundle bucket at unindexed addresses under `module.storage`.

v9 makes that bucket optional. A module-created code bundle bucket and its encryption, versioning, CORS, and lifecycle configuration move to a `[0]` address. `moved` blocks keep that apply in place. Leave `create_code_bundle_s3_bucket` unset, or set it to `true`, and the bucket is not replaced.

The bucket policy and the public access block were already indexed in v8. This upgrade does not move them again.

v9 also removes the Lambda MicroVM sandbox backend. Loop always runs its sandboxes on Sandbox Service.

## Loop on Lambda MicroVMs

If `enable_loop_runtime` is false, or your stack already runs Loop on Sandbox Service and has no Lambda sandbox infrastructure, there is nothing to migrate. Delete the removed inputs listed below if your configuration sets any of them, even with Loop off, because Terraform rejects them at any value. The upgrade doesn't change your sandboxes.

If your configuration sets `create_loop_runtime_microvm = true`, finish the [v8 migration](MIGRATION_V8.md) on v8 first. Its last apply sets `create_loop_runtime_microvm = false`, after the running MicroVMs have expired. Then upgrade to v9.

Until then, a v9 plan fails with `An argument named "create_loop_runtime_microvm" is not expected here`. Don't delete the input to get past that error before the v8 migration is done. v9 would switch Loop and delete the Lambda infrastructure in the same apply, and AWS refuses to delete a MicroVM image while a MicroVM is running or suspended.

Once the Lambda infrastructure is gone, delete these inputs from your configuration as part of the v9 upgrade. Nothing replaces them:

- `create_sandbox_service`, `enable_sandbox_service` and `create_loop_runtime_microvm`
- `loop_runtime_microvm_minimum_memory_mib`, `loop_runtime_microvm_max_idle_duration_seconds`, `loop_runtime_microvm_suspended_duration_seconds`, `loop_runtime_microvm_maximum_duration_seconds` and `loop_runtime_microvm_auth_token_expiration_minutes`
- `enable_loop_runtime_microvm_runtime_logs`
- `loop_runtime_sandbox_egress_mode`, `loop_runtime_sandbox_vpc_cidr`, `loop_runtime_sandbox_existing_vpc_id`, `loop_runtime_sandbox_manage_existing_vpc_dns_firewall` and `loop_runtime_sandbox_existing_private_subnet_1_id` through `_3_id`

The `loop_runtime_microvm_image_arn` output is gone too, and `monitoring_contract` no longer lists the `loop-runtime-sandbox` log group.

## Existing code bundle bucket

`create_code_bundle_s3_bucket = false` with `existing_code_bundle_s3_bucket_arn` uses a bucket this module does not create. Set that only on a new stack's first apply, for a bucket this module has never managed. The bucket must be in the deployment region. Terraform reads the bucket during plan and rejects one in another region. The caller owns the bucket's configuration. [Existing code bundle bucket](README.md#existing-code-bundle-bucket) has the inputs.

Use a bucket that holds only this deployment's code bundles and attachments. The API role gets the same whole-bucket read, write, and delete access it has on a module-created code bundle bucket.

A standalone `modules/iam` call (`iam_owner = "customer"`) must receive the same `existing_code_bundle_s3_bucket_arn`, and the same `existing_code_bundle_s3_bucket_kms_key_arn` when that key is set. Both are in the IAM inputs hash, so the data-plane plan fails until that call matches.

Leave `create_code_bundle_s3_bucket` unset on a stack that already let the module create the bucket, including every stack that never had this input. Setting it to `false` there destroys that bucket. Terraform removes the lifecycle, policy, encryption, versioning, CORS, and public access block first. S3 then refuses to delete a non-empty bucket, so the apply fails with those settings already gone and the objects still in the bucket. Passing that same bucket as `existing_code_bundle_s3_bucket_arn` does not keep it.

## Rollback

v8 has no reverse `moved` blocks for these addresses. After a v9 apply, a v8 plan destroys the `[0]` bucket resources and creates the unindexed ones. That deletes the module-owned bucket and creates an empty one. Do not downgrade to v8 after this apply.
