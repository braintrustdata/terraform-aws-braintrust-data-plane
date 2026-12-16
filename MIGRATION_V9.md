# Migrating to v9

Upgrade this module **one major version at a time**. Apply [v8.0.0](https://github.com/braintrustdata/terraform-aws-braintrust-data-plane/releases/tag/v8.0.0) before v9. v8.0.0 still creates the database at `module.database`.

Leave `create_database` unset or set it to `true` to keep the managed database. The module address stays `module.database`. Seven `moved` blocks in `modules/database/moved_state.tf` add a `[0]` index to the instance, parameter group, snapshot suffix, credentials and URL secrets, and their versions. Confirm the plan shows address moves without replacement for those resources.

## Existing database

**Do not switch a module-managed database to `create_database = false`.** Terraform plans to destroy the instance and its supporting resources even if you supply the same endpoint and credentials secret. RDS deletion protection does not protect the secrets or ingress rules.

`create_database = false` with `existing_postgres_connection` uses a database this module does not create. The module does not import that instance and does not change it. The caller opens the database port for the security groups listed under [Existing Postgres database](README.md#existing-postgres-database). The credentials secret must be in the deployment account and region, and the Terraform identity must be able to read it during plan.

Schema migrations still run by default. If another deployment owns migrations, set `invoke_database_migrations = false` and set `BRAINTRUST_SKIP_DB_MIGRATIONS = "true"` in `braintrust_api_extra_env_vars`. Verify schema compatibility before starting services.

The CloudWatch companion module's RDS alarms still expect a module-owned instance. Leave those alarms off in this mode.

## Code bundle bucket addresses

v8.0.0 creates the code bundle bucket at unindexed addresses under `module.storage`.

v9 makes that bucket optional. A module-created code bundle bucket and its encryption, versioning, CORS, and lifecycle configuration move to a `[0]` address. `moved` blocks keep that apply in place. Leave `create_code_bundle_s3_bucket` unset, or set it to `true`, and the bucket is not replaced.

The bucket policy and the public access block were already indexed in v8. This upgrade does not move them again.

## Existing code bundle bucket

`create_code_bundle_s3_bucket = false` with `existing_code_bundle_s3_bucket_arn` uses a bucket this module does not create. Set that only on a new stack's first apply, for a bucket this module has never managed. The bucket must be in the deployment region. Terraform reads the bucket during plan and rejects one in another region. The caller owns the bucket's configuration. [Existing code bundle bucket](README.md#existing-code-bundle-bucket) has the inputs.

Use a bucket that holds only this deployment's code bundles and attachments. The API role gets the same whole-bucket read, write, and delete access it has on a module-created code bundle bucket.

A standalone `modules/iam` call (`iam_owner = "customer"`) must receive the same `existing_code_bundle_s3_bucket_arn`, and the same `existing_code_bundle_s3_bucket_kms_key_arn` when that key is set. Both are in the IAM inputs hash, so the data-plane plan fails until that call matches.

Leave `create_code_bundle_s3_bucket` unset on a stack that already let the module create the bucket, including every stack that never had this input. Setting it to `false` there destroys that bucket. Terraform removes the lifecycle, policy, encryption, versioning, CORS, and public access block first. S3 then refuses to delete a non-empty bucket, so the apply fails with those settings already gone and the objects still in the bucket. Passing that same bucket as `existing_code_bundle_s3_bucket_arn` does not keep it.

## Rollback

Terraform can remove the new database resource indexes automatically for a module-managed database. The overall v9 downgrade remains unsafe. A deployment using a caller-provided database also cannot use that option on v8.

v8 has no reverse `moved` blocks for the code bundle bucket addresses. After a v9 apply, a v8 plan destroys the `[0]` bucket resources and creates the unindexed ones. That deletes the module-owned bucket and creates an empty one. Do not downgrade to v8 after this apply.
