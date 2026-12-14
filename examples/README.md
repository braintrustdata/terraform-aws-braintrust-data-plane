# Examples

Example configurations for deploying the Braintrust data plane on AWS. Copy the relevant directory into your own repository and customize it for your environment.

| Example | Description |
|---|---|
| [braintrust-data-plane](./braintrust-data-plane/) | Standard production-sized deployment. Start here for most use cases. |
| [braintrust-data-plane-private](./braintrust-data-plane-private/) | Private deployment with an internal HTTPS ALB. Requires an ACM certificate, customer DNS, and client network connectivity. |
| [braintrust-data-plane-sandbox](./braintrust-data-plane-sandbox/) | Minimal deployment for infrastructure testing. Downsized instances, no quarantine VPC, deletion protection disabled. Not for workload testing. |
| [braintrust-data-plane-external-iam](./braintrust-data-plane-external-iam/) | New deployment where your security team creates the IAM roles and instance profile, and the module looks them up. |
| [braintrust-data-plane-eks](./braintrust-data-plane-eks/) | Managed EKS deployment with the Braintrust Helm chart. |
| [braintrust-data-plane-external-eks-quarantine](./braintrust-data-plane-external-eks-quarantine/) | Deployment with an external EKS cluster and quarantine VPC for user-defined functions. |
| [cloudfront-logging](./cloudfront-logging/) | Add-on example for enabling CloudFront access logging to S3. |

See the [self-hosting documentation](https://docs.braintrust.dev/admin/self-hosting/deploy) for full setup instructions.
