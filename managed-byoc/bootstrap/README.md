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

## Offline rendering

To review a rendered template without contacting AWS, use Python 3.11 or later:

```bash
python3 render.py --inputs binding.json --output-dir customer-bootstrap
```

`binding.json` contains the non-secret account and data-plane values listed in
`manifest.json`. Obtain those values from Braintrust. The renderer writes the
CloudFormation template and reference SCP; use the supplied deployment package
for CloudFormation parameters and installation instructions.
