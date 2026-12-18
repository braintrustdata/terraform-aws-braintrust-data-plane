#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.15"
# dependencies = []
# ///
"""Exercise policy removal and IAM retirement against an offline Terraform plan."""

from copy import deepcopy
import hashlib
import json
import os
from pathlib import Path
import runpy
import subprocess
from tempfile import TemporaryDirectory
import unittest

ROOT = Path(__file__).resolve().parents[1]
checker = runpy.run_path(str(ROOT / "scripts/check-iam-migration-state"))
fixture = runpy.run_path(str(ROOT / "tests/fixtures/iam-retirement/run.py"))


class MigrationTests(unittest.TestCase):
    def test_retires_only_verified_legacy_iam(self):
        with TemporaryDirectory() as directory:
            plan_path, state_path = fixture["build_retirement_fixture"](Path(directory), ROOT)
            plan, state = json.loads(plan_path.read_bytes()), json.loads(state_path.read_bytes())
        context = {"account_id": fixture["ACCOUNT"], "region": fixture["REGION"], "deployment_name": fixture["DEPLOYMENT"]}
        role = {"arn": f"arn:aws:iam::{fixture['ACCOUNT']}:role/customer-api", "unique_id": "AROAOFFLINECUSTOMER123"}
        iam = {"identities": {"role.api_handler": role}, "permissions_sha256": "a" * 64}
        source = {key: state[key] for key in ("lineage", "serial")}
        evidence = {"workflow_id": "test", "context": context, "source": source, "plan_sha256": "digest",
                    "cutover_succeeded": True, "runtime_verified": True, "policies_adopted": True, "cleanup_verified": True,
                    "cutover_iam": iam, "current_iam": iam}
        check = checker["check_retirement"]
        check(plan, evidence, state, "", context, "digest")
        changed_permissions = iam | {"permissions_sha256": "b" * 64}
        cleanup = {"approved": True, "runtime_verified": True, "context": context, "identities": iam["identities"],
                   "before_sha256": "a" * 64, "after_sha256": "b" * 64}
        cleaned_evidence = evidence | {"current_iam": changed_permissions}
        check(plan, cleaned_evidence | {"cleanup_receipt": cleanup}, state, "", context, "digest")
        self.assertEqual(evidence["cutover_iam"], iam)
        for bad in ({"approved": False}, {"runtime_verified": False}, {"before_sha256": "c" * 64},
                    {"after_sha256": "c" * 64}, {"context": {}}, {"identities": {}}):
            with self.subTest(cleanup=bad), self.assertRaises(ValueError):
                check(plan, cleaned_evidence | {"cleanup_receipt": cleanup | bad}, state, "", context, "digest")
        recreated = iam | {"identities": {"role.api_handler": role | {"unique_id": "replacement"}}}
        for change in ({"cleanup_verified": False}, {"plan_sha256": "other"}, {"current_iam": recreated},
                       {"current_iam": iam | {"permissions_sha256": "b" * 64}},
                       {"cutover_iam": recreated, "current_iam": recreated}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                check(plan, evidence | change, state, "", context, "digest")
        changes = plan["resource_changes"]
        markers = [item for item in changes if item["change"]["actions"] == ["no-op"]]
        handoff = plan | {"applyable": False, "resource_changes": markers}
        checker["check_source_plan"](handoff, state, "", retiring=False)
        for bad in ({"resource_drift": [{}]}, {"resource_changes": markers[1:]},
                    {"resource_changes": changes}, {"output_changes": {"x": {"actions": ["update"]}}}):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                checker["check_source_plan"](handoff | bad, state, "", retiring=False)
        for bad in ({"resource_drift": [{}]}, {"resource_changes": markers}, {"applyable": False}):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                check(plan | bad, evidence, state, "", context, "digest")

        current = state | {"serial": state["serial"] + 1}
        receipt = {"reviewed": True, "removal": source | {"sha256": "a"}, "current": source | {"serial": current["serial"], "sha256": "b"}}
        reconcile = checker["check_reconciliation"]
        reconcile(state, current, {"reconciliation": receipt}, "", "a", "b")
        for bad in (state, current | {"lineage": "other"}, current | {"resources": []}):
            with self.assertRaises(ValueError):
                reconcile(state, bad, {"reconciliation": receipt}, "", "a", "b")

    def test_retired_deployments_keep_ownership_during_workload_updates(self):
        changes = [{"address": "terraform_data." + name, "change": {"actions": ["no-op"],
                    "before": {"input": value}, "after": {"input": value}}}
                   for name, value in (("iam_ownership_mode", True), ("iam_cutover[0]", True),
                                       ("external_iam_requirements[0]", "retired"))]
        changes.append({"address": "aws_lambda_function.runtime", "type": "aws_lambda_function", "mode": "managed",
                        "change": {"actions": ["update"]}})
        check = checker["check_retired_plan"]
        check({"resource_changes": changes}, "")
        restored_iam = {"address": "module.iam.aws_iam_role.api_handler[0]", "type": "aws_iam_role", "mode": "managed",
                        "change": {"actions": ["create"]}}
        for bad in (changes[1:], changes + [restored_iam]):
            with self.subTest(changes=bad), self.assertRaises(ValueError):
                check({"resource_changes": bad}, "")

        prefix = "module.stack[0]"
        nested = [item | {"address": f"{prefix}.{item['address']}"} for item in changes]
        endpoint = {"address": f"{prefix}.module.main_vpc[0].aws_vpc_endpoint.secrets_manager[0]",
                    "type": "aws_vpc_endpoint", "mode": "managed",
                    "change": {"actions": ["delete"], "before": {"policy": "{}"}, "after": None}}
        check({"resource_changes": nested + [endpoint]}, prefix)
        for address in sorted(checker["INLINE_POLICIES"]):
            moved = {"previous_address": f"{prefix}.{address}", "address": "module.other." + address,
                     "change": {"actions": ["update"], "before": {"policy": "{}"}, "after": {"policy": None}}}
            with self.subTest(moved=address), self.assertRaises(ValueError):
                check({"resource_changes": nested + [moved]}, prefix)
            for change in (endpoint["change"], {"actions": ["update"], "after_unknown": {"policy": True}},
                           {"actions": ["update"], "before": {"policy": "{}"}, "after": {"policy": None}}):
                parent = {"address": f"{prefix}.{address}", "type": address.split(".")[-2], "change": change}
                with self.subTest(address=address, change=change), self.assertRaises(ValueError):
                    check({"resource_changes": nested + [parent]}, prefix)

    def test_removes_only_reviewed_policy_bindings(self):
        before = fixture["initial_state"]()
        for address in sorted(checker["POLICIES"]):
            module, kind, name = address.rsplit(".", 2)
            attrs = {"id": name, "bucket": name, "statement_id": name, "function_name": name}
            before["resources"].append({"module": module, "mode": "managed", "type": kind, "name": name, "provider": fixture["PROVIDER"],
                                        "instances": [{"index_key": 0, "schema_version": 0, "attributes": attrs, "sensitive_attributes": []}]})
        for index, address in enumerate(sorted(checker["INLINE_POLICIES"])):
            module, kind, name = address.rsplit(".", 2)
            before["resources"].append({"module": module, "mode": "managed", "type": kind, "name": name, "provider": fixture["PROVIDER"],
                                        "instances": [{"schema_version": 0, "attributes": {"id": f"inline-{index}"}, "sensitive_attributes": []}]})
        inventory = checker["inventory"]
        environment = {key: value for key, value in os.environ.items() if not key.startswith(("TF_", "AWS_"))}
        with TemporaryDirectory() as directory:
            (Path(directory) / "terraform.tfstate").write_text(json.dumps(before))
            def terraform(*arguments):
                return subprocess.run(["terraform", "state", *arguments], cwd=directory, env=environment,
                                      capture_output=True, text=True, check=True).stdout
            before = json.loads(terraform("pull"))
            report = inventory(before, "")
            terraform("rm", *[entry["address"] for entry in report["removals"]])
            after = json.loads(terraform("pull"))
        self.assertEqual(len(report["removals"]), 7)
        self.assertEqual(len(report["retained_inline_policy_resources"]), 3)
        checker["compare_states"](before, after, report)
        for bad in ({"serial": before["serial"]}, {"lineage": "other"}, {"outputs": {"unexpected": {}}}, {"resources": before["resources"]}):
            with self.assertRaises(ValueError):
                checker["compare_states"](before, after | bad, report)
        for bad in ({}, after, before | {"version": 3}, before | {"resources": [before["resources"][0]] + before["resources"]}):
            with self.assertRaises(ValueError):
                inventory(bad, "")
        for resource in before["resources"]:
            if resource["name"] in ("brainstore", "allow_quarantine_pruner_eventbridge"):
                resource["instances"] = []
        self.assertEqual(len(inventory(before, "")["removals"]), 5)
        for parent in ("module.services[0].aws_lambda_function.quarantine_pruner", "module.main_vpc[0].aws_vpc.vpc"):
            module, kind, name = parent.rsplit(".", 2)
            resource = {"module": module, "mode": "managed", "type": kind, "name": name, "instances": [{}]}
            resources = [item for item in before["resources"] if checker["resource_address"](item) != "module.main_vpc[0].aws_vpc_endpoint.s3"]
            with self.assertRaises(ValueError):
                inventory(before | {"resources": resources + [resource]}, "")
        for invalid in ({"status": "tainted"}, {"deposed": "old"}, {"index_key": 0}):
            bad = deepcopy(before)
            marker = next(item for item in bad["resources"] if item["name"] == "iam_ownership_mode")
            marker["instances"][0].update(invalid)
            with self.assertRaises(ValueError):
                inventory(bad, "")

    def test_rejects_a_different_backend_workspace(self):
        metadata = {"backend": {"type": "s3", "config": {}}}
        digest = hashlib.sha256(b"{}").hexdigest()
        checker["validate_context"](metadata, "test", "s3", digest, "test")
        with self.assertRaises(ValueError):
            checker["validate_context"](metadata, "wrong", "s3", digest, "test")


if __name__ == "__main__":
    unittest.main()
