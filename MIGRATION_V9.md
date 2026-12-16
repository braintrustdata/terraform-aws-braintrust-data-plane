# Migrating to v9

Upgrade this module **one major version at a time**. Apply [v8.0.0](https://github.com/braintrustdata/terraform-aws-braintrust-data-plane/releases/tag/v8.0.0) before v9. v8.0.0 creates the code bundle bucket at unindexed addresses under `module.storage`.

v9 makes that bucket optional. A module-created code bundle bucket and its encryption, versioning, CORS, and lifecycle configuration move to a `[0]` address. `moved` blocks keep that apply in place. Leave `create_code_bundle_s3_bucket` unset, or set it to `true`, and the bucket is not replaced.

The bucket policy and the public access block were already indexed in v8. This upgrade does not move them again.

## Existing code bundle bucket

`create_code_bundle_s3_bucket = false` with `existing_code_bundle_s3_bucket_arn` uses a bucket this module does not create. Set that only on a new stack's first apply, for a bucket this module has never managed. The bucket must be in the deployment region. Terraform reads the bucket during plan and rejects one in another region. The caller owns the bucket's configuration. [Existing code bundle bucket](README.md#existing-code-bundle-bucket) has the inputs.

Use a bucket that holds only this deployment's code bundles and attachments. The API role gets the same whole-bucket read, write, and delete access it has on a module-created code bundle bucket.

A standalone `modules/iam` call (`iam_owner = "customer"`) must receive the same `existing_code_bundle_s3_bucket_arn`, and the same `existing_code_bundle_s3_bucket_kms_key_arn` when that key is set. Both are in the IAM inputs hash, so the data-plane plan fails until that call matches.

Leave `create_code_bundle_s3_bucket` unset on a stack that already let the module create the bucket, including every stack that never had this input. Setting it to `false` there destroys that bucket. Terraform removes the lifecycle, policy, encryption, versioning, CORS, and public access block first. S3 then refuses to delete a non-empty bucket, so the apply fails with those settings already gone and the objects still in the bucket. Passing that same bucket as `existing_code_bundle_s3_bucket_arn` does not keep it.

## Rollback

v8 has no reverse `moved` blocks for these addresses. After a v9 apply, a v8 plan destroys the `[0]` bucket resources and creates the unindexed ones. That deletes the module-owned bucket and creates an empty one. Do not downgrade to v8 after this apply.
