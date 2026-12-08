# Plan-only tests: Brainstore lock objects under brainstore_locks_s3_path expire
# after 1 day. No AWS calls are made.
mock_provider "aws" {}

variables {
  deployment_name = "bt-test"
}

run "default_locks_prefix_expires_after_one_day" {
  command = plan

  module {
    source = "./modules/storage"
  }

  assert {
    condition = anytrue([
      for r in aws_s3_bucket_lifecycle_configuration.brainstore[0].rule :
      r.id == "expire-locks" && r.status == "Enabled" &&
      r.filter[0].prefix == "locks/lock/" && r.expiration[0].days == 1
    ])
    error_message = "Brainstore bucket must expire objects under locks/lock/ after 1 day."
  }
}

run "custom_locks_prefix_follows_locks_s3_path" {
  command = plan

  module {
    source = "./modules/storage"
  }

  variables {
    brainstore_locks_s3_path = "/custom/locks/lock/"
  }

  assert {
    condition = anytrue([
      for r in aws_s3_bucket_lifecycle_configuration.brainstore[0].rule :
      r.id == "expire-locks" && r.filter[0].prefix == "custom/locks/lock/"
    ])
    error_message = "expire-locks prefix must follow brainstore_locks_s3_path."
  }
}
