# Migrating from v8 to v9

## Gateway usage signing

The Terraform module provisions the private Gateway's signing key and adds its
public key to API trust. Remove `ai_gateway_usage_signing_key` from the data-plane
module and any standalone IAM module call. The module ignores signer identifiers
left in the Gateway's extra environment variables or secrets. API trust supplied
as `GATEWAY_USAGE_SIGNING_PUBLIC_KEY` in `braintrust_api_extra_env_vars` is added
to the private Gateway's public key. Keep the hosted SaaS public key there if
that Gateway also sends signed usage to the API.

With external IAM, apply the updated standalone IAM module before applying the
data-plane change. It creates the key and publishes it under
`alias/braintrust/<deployment_name>/gateway-usage`. The data-plane Terraform
identity needs `kms:GetPublicKey` on the key. If the security stack previously
configured a signer input, this apply also updates its `BraintrustIAMConfigHash`.
The hash for a deployment without a former signer input is unchanged.

On the first apply, the Gateway rolls before the API. The API can reject usage
signed with the new key until its tasks finish rolling out. Keep the old key
available if you need to roll back to v8 with the former signing configuration.

For external EKS, the deployment infrastructure provisions the Gateway identity
and the `braintrust-gateway-usage` Secret consumed by the chart. The chart sources
signer configuration and API verification from that Secret when the Gateway is
enabled. Apply that infrastructure before upgrading the chart.
