# Migrating to v9

Upgrade this module **one major version at a time**. Apply [v8.0.0](https://github.com/braintrustdata/terraform-aws-braintrust-data-plane/releases/tag/v8.0.0) before v9. v8.0.0 still creates the database at `module.database`.

v9 makes that module optional. A module-created database moves from `module.database` to `module.database[0]`. A `moved` block keeps that apply in place. Leave `create_database` unset, or set it to `true`, and the instance is not replaced.

## Existing database

`create_database = false` with `existing_postgres_connection` uses a database this module does not create. The module does not import that instance and does not change it. The caller opens the database port for the security groups listed under [Existing Postgres database](README.md#existing-postgres-database). The credentials secret must be in the deployment account and region, and the Terraform identity must be able to read it during plan.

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

v8 has no reverse `moved` block for the database address. After a v9 apply, a v8 plan destroys `module.database[0]` and creates `module.database`, which recreates the RDS instance. Do not downgrade to v8 after this apply.

v8 has no reverse `moved` blocks for the code bundle bucket addresses. After a v9 apply, a v8 plan destroys the `[0]` bucket resources and creates the unindexed ones. That deletes the module-owned bucket and creates an empty one. Do not downgrade to v8 after this apply.
