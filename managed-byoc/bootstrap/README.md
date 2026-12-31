# AWS bootstrap package

The bootstrap creates the IAM roles, permissions boundary, and storage used to
manage a Braintrust data plane in your AWS account.

Use the customer-specific package and instructions supplied by Braintrust for
installation or upgrades. The source templates in this directory contain
placeholders and cannot be deployed directly.

- `cloudformation.template.json` defines the bootstrap resources and permissions.
- `customer-service-control-policy.json` is a reference SCP for your AWS
  Organizations policy process. The CloudFormation stack does not attach it.

For an upgrade, update the existing stack and review the CloudFormation change
set before execution. Preserve the stack name, resource identities, storage
locations, and existing parameter values as directed by the supplied instructions.
Applying a Terraform module release does not update the bootstrap automatically.
