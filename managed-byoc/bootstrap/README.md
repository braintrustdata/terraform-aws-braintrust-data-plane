# AWS bootstrap package

This directory publishes the customer bootstrap definition with the repository's
regular `vX.Y.Z` releases. Outpost selects a release, pins its commit and file
hashes, and renders a customer handoff using that bootstrap's existing binding.

`cloudformation.template.json` and `customer-service-control-policy.json` are
JSON blueprints. Their explicit `<MARKER>` values identify non-secret binding
inputs. CloudFormation expressions and the `ExternalId` parameter are preserved.
The package format is declared in `manifest.json`.

Render an offline package with Python 3:

```bash
python3 render.py --inputs binding.json --output-dir customer-bootstrap
```

The input keys are listed in the manifest. Obtain the exact binding values from
Outpost. The renderer writes the complete CloudFormation template and reference
SCP; it does not call AWS. Outpost supplies the customer-specific instructions,
CloudFormation parameters, and registration workflow.

`DIAGNOSTICS_PRINCIPAL_ARN` is a required input that has no marker in either
blueprint. The template installs the closed Diagnostics trust policy. The input
names the principal in the
[active trust policy](../trust-policies/diagnostics-active-trust-policy.json),
which Outpost applies to the Diagnostics role only for an approved, time-limited
activation.

## What a release can change

Package format v1 carries permission changes only: the policy documents of the
eleven managed policies in the template, and the reference SCP. Roles, trust
relationships, storage, parameters, conditions and outputs are fixed. Outpost
does not offer a release that changes them, and `test_package.py` fails when the
template changes outside its policy documents. Such a change needs a new package
format.

For an upgrade, use Outpost's upgrade package for the existing stack. Preserve
the stack name, resource identities, backend locations, and existing parameter
values. Review a CloudFormation change set before execution. Applying a module
release does not update the bootstrap automatically. Organization controls use
the customer's separate policy deployment process; CloudFormation does not
attach the reference SCP.
