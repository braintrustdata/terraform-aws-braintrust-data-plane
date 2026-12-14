"""Offline contract checks for the released bootstrap package."""

import importlib.util
import json
from pathlib import Path
import shutil
import tempfile
import unittest

ROOT = Path(__file__).resolve().parent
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
        for name, value in (("ACCOUNT_ID", "*"), ("DEPLOYMENT_PRINCIPAL_ARN", "arn:aws:iam::444455556666:root"), ("EXTERNAL_ID", "never-a-blueprint-input")):
            with self.subTest(name=name):
                values = binding()
                values[name] = value
                with self.assertRaises(ValueError):
                    renderer.render(ROOT, values)


if __name__ == "__main__":
    unittest.main()
