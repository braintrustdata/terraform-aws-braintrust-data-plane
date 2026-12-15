"""Offline contract checks for the released bootstrap package."""

import importlib.util
import hashlib
import json
from pathlib import Path
import shutil
import tempfile
import unittest

ROOT = Path(__file__).resolve().parent
# SHA-256 of the template blueprint without Metadata, Description and the managed
# policy documents, as compact JSON with sorted keys.
FORMAT_V1_SKELETON_SHA256 = "b34b19c4debf7708b30fc95ddb6689e66e2113cfa9d1d67cabc51e0b31e6eab6"
spec = importlib.util.spec_from_file_location("bootstrap_renderer", ROOT / "render.py")
renderer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(renderer)


def binding(region="us-east-1"):
    return {
        "ACCOUNT_ID": "111122223333",
        "REGION": region,
        "BOOTSTRAP_IDENTIFIER": "b0123456789",
        "MANAGED_RESOURCE_PREFIX": "b012345-",
        "DEPLOYMENT_PRINCIPAL_ARN": "arn:aws:iam::444455556666:role/braintrust-byoc-execution/example",
        "OBSERVER_PRINCIPAL_ARN": "arn:aws:iam::444455556666:role/observer",
        "DIAGNOSTICS_PRINCIPAL_ARN": "arn:aws:iam::444455556666:role/diagnostics",
        "STATE_BUCKET": f"bt-byoc-b0123456789-tfstate-{region}-111122223333",
        "OPERATION_LOG_BUCKET": f"bt-byoc-b0123456789-opslog-{region}-111122223333",
        "METRIC_RECEIVER_ACCOUNT_ID": "777788889999",
    }


class BootstrapPackageTests(unittest.TestCase):
    def test_template_policies_match_the_customer_reference(self):
        values = binding()
        files = renderer.render(ROOT, values)
        template = json.loads(files["cloudformation.template.json"])
        resources = template["Resources"]
        account = values["ACCOUNT_ID"]
        identifier = values["BOOTSTRAP_IDENTIFIER"]
        iam = f"arn:aws:iam::{account}:"
        replacements = {
            "AWS_PARTITION": "aws", "AWS_ACCOUNT_ID": account, "AWS_REGION": values["REGION"],
            "BOOTSTRAP_NAME": identifier, "MANAGED_RESOURCE_PREFIX": values["MANAGED_RESOURCE_PREFIX"],
            "STATE_BUCKET_NAME": values["STATE_BUCKET"], "OPERATION_LOG_BUCKET_NAME": values["OPERATION_LOG_BUCKET"],
            "BRAINTRUST_ARTIFACT_BUCKET_NAME": "braintrust-assets-" + values["REGION"],
            "RUNTIME_BOUNDARY_ARN": iam + "policy/braintrust-byoc/BraintrustRuntimeBoundary-" + identifier,
            "DIAGNOSTICS_ROLE_ARN": iam + "role/braintrust-byoc/BraintrustDiagnosticsRole-" + identifier,
            "BRAINTRUST_DEPLOYMENT_PRINCIPAL_ARN": values["DEPLOYMENT_PRINCIPAL_ARN"],
            "BRAINTRUST_HUMAN_PRINCIPAL_ARN": values["OBSERVER_PRINCIPAL_ARN"],
            "BRAINTRUST_DIAGNOSTICS_PRINCIPAL_ARN": values["DIAGNOSTICS_PRINCIPAL_ARN"],
            "BRAINTRUST_METRIC_RECEIVER_ACCOUNT_ID": values["METRIC_RECEIVER_ACCOUNT_ID"],
            "UNIQUE_EXTERNAL_ID": "${ExternalId}", "BOOTSTRAP_STACK_ARN": "${AWS::StackId}",
        }

        def normalize(value):
            if isinstance(value, str):
                return renderer.MARKER.sub(lambda match: replacements[match[1]], value)
            if isinstance(value, list):
                return sorted((normalize(item) for item in value), key=lambda item: json.dumps(item, sort_keys=True))
            if isinstance(value, dict):
                if set(value) == {"Ref"}:
                    return "${" + value["Ref"] + "}"
                # The deployable template drops descriptive statement Sids to
                # stay within CloudFormation's inline limit.
                return {key: normalize(item) for key, item in value.items() if key != "Sid"}
            return value

        def reference(path):
            return normalize(json.loads((ROOT.parent / path).read_bytes()))

        policies = {
            "deployment-infrastructure-policy": "BraintrustDeploymentInfrastructurePolicy",
            "deployment-data-policy": "BraintrustDeploymentDataPolicy",
            "deployment-diagnostics-policy": "BraintrustDeploymentDiagnosticsPolicy",
            "deployment-eks-policy": "BraintrustDeploymentEKSPolicy",
            "deployment-workload-policy": "BraintrustDeploymentWorkloadPolicy",
            "deployment-service-linked-roles-policy": "BraintrustDeploymentServiceLinkedRolesPolicy",
            "deployment-services-policy": "BraintrustDeploymentServicesPolicy",
            "inspection-policy": "BraintrustInspectionPolicy",
            "inspection-services-policy": "BraintrustInspectionServicesPolicy",
            "diagnostics-policy": "BraintrustDiagnosticsPolicy",
            "runtime-permissions-boundary": "BraintrustRuntimeBoundary",
        }
        for file, logical_id in policies.items():
            with self.subTest(policy=file):
                self.assertEqual(normalize(resources[logical_id]["Properties"]["PolicyDocument"]), reference(f"policies/{file}.json"))
        self.assertEqual(normalize(json.loads(files["customer-service-control-policy.json"])), reference("guardrails/customer-service-control-policy.json"))
        for logical_id, file in (("DeploymentRole", "deployment-role"), ("ObserverRole", "human-role")):
            self.assertEqual(normalize(resources[logical_id]["Properties"]["AssumeRolePolicyDocument"]), reference(f"trust-policies/{file}-trust-policy.json"))
        diagnostics = resources["DiagnosticsRole"]["Properties"]["AssumeRolePolicyDocument"]["Fn::If"]
        self.assertEqual(normalize(diagnostics[1]), reference("trust-policies/diagnostics-role-trust-policy.json"))
        self.assertEqual(normalize(diagnostics[2]), reference("trust-policies/diagnostics-disabled-trust-policy.json"))
        disabled = resources["DeploymentRole"]["Properties"]["Policies"][0]["Fn::If"][2]["PolicyDocument"]
        self.assertEqual(normalize(disabled), reference("policies/customer-disable-policy.json"))

    def test_binding_preserves_customer_stack_contract(self):
        for region in ("us-east-1", "ap-southeast-2"):
            with self.subTest(region=region):
                files = renderer.render(ROOT, binding(region))
                template = json.loads(files["cloudformation.template.json"])
                self.assertTrue(template["Parameters"]["ExternalId"]["NoEcho"])
                self.assertEqual(set(template["Parameters"]), {"ExternalId", "DiagnosticsActivationEnabled"})
                resources = template["Resources"]
                roles = {name for name, value in resources.items() if value["Type"] == "AWS::IAM::Role"}
                self.assertEqual(roles, {"DeploymentRole", "ObserverRole", "DiagnosticsRole"})
                self.assertEqual(resources["DeploymentRole"]["Properties"]["RoleName"], "BraintrustDeploymentRole-b0123456789")
                for name in ("StateBucket", "OperationLogBucket"):
                    self.assertEqual(resources[name]["DeletionPolicy"], "Retain")
                    self.assertEqual(resources[name]["UpdateReplacePolicy"], "Retain")
                self.assertEqual(template["Outputs"]["AwsAccountId"]["Value"], {"Ref": "AWS::AccountId"})
                self.assertNotIn(b"<ACCOUNT_ID>", files["cloudformation.template.json"])

    def test_format_v1_changes_only_policy_documents(self):
        # Outpost accepts a format v1 release only when the template outside the
        # managed policy documents is unchanged. Do not update this digest for an
        # ordinary release: a change to roles, trust, storage, parameters,
        # conditions or outputs needs a new package format.
        template = json.loads((ROOT / "cloudformation.template.json").read_bytes())
        template.pop("Metadata", None)
        template.pop("Description", None)
        policies = [value for value in template["Resources"].values() if value["Type"] == "AWS::IAM::ManagedPolicy"]
        self.assertEqual(len(policies), 11)
        for policy in policies:
            del policy["Properties"]["PolicyDocument"]
        skeleton = json.dumps(template, sort_keys=True, separators=(",", ":")).encode()
        self.assertEqual(
            hashlib.sha256(skeleton).hexdigest(),
            FORMAT_V1_SKELETON_SHA256,
            "The template changed outside its managed policy documents. Format v1 cannot carry that change.",
        )

    def test_source_corruption_is_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory)
            for name in ("manifest.json", "cloudformation.template.json", "customer-service-control-policy.json"):
                shutil.copyfile(ROOT / name, target / name)
            with (target / "cloudformation.template.json").open("ab") as output:
                output.write(b" ")
            with self.assertRaisesRegex(ValueError, "hash mismatch"):
                renderer.render(target, binding())

    def test_invalid_or_secret_binding_inputs_are_rejected(self):
        for name, value in (("ACCOUNT_ID", "*"), ("DEPLOYMENT_PRINCIPAL_ARN", "arn:aws:iam::444455556666:root"), ("DEPLOYMENT_PRINCIPAL_ARN", "arn:aws:iam::444455556666:role/" + "a" * 256), ("EXTERNAL_ID", "never-a-blueprint-input")):
            with self.subTest(name=name):
                values = binding()
                values[name] = value
                with self.assertRaises(ValueError):
                    renderer.render(ROOT, values)

    def test_manifest_hash_does_not_make_a_malformed_scp_valid(self):
        for document in (None, {}, {"Version": "2012-10-17", "Statement": []}):
            with self.subTest(document=document), tempfile.TemporaryDirectory() as directory:
                target = Path(directory)
                for name in ("manifest.json", "cloudformation.template.json", "customer-service-control-policy.json"):
                    shutil.copyfile(ROOT / name, target / name)
                raw = json.dumps(document).encode()
                (target / "customer-service-control-policy.json").write_bytes(raw)
                manifest = json.loads((target / "manifest.json").read_bytes())
                manifest["files"]["customer-service-control-policy.json"] = hashlib.sha256(raw).hexdigest()
                (target / "manifest.json").write_text(json.dumps(manifest))
                with self.assertRaisesRegex(ValueError, "Invalid bootstrap policy"):
                    renderer.render(target, binding())


if __name__ == "__main__":
    unittest.main()
