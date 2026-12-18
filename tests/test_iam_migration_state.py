#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.15"
# dependencies = []
# ///
"""Exercise policy removal and IAM retirement against an offline Terraform plan."""

from copy import deepcopy
import hashlib
import json
from pathlib import Path
import runpy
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

    def test_removes_only_reviewed_policy_bindings(self):
        marker = {"mode": "managed", "type": "terraform_data", "name": "iam_ownership_mode",
                  "instances": [{"attributes": {"id": "marker", "input": True, "output": True}}]}
        after = {"version": 4, "lineage": "test", "serial": 8, "resources": [marker]}
        before = deepcopy(after)
        before["serial"] -= 1
        for address in sorted(checker["POLICIES"]):
            module, kind, name = address.rsplit(".", 2)
            attrs = {"id": name, "bucket": name, "statement_id": name, "function_name": name}
            before["resources"].append({"module": module, "mode": "managed", "type": kind, "name": name,
                                        "instances": [{"index_key": 0, "attributes": attrs}]})
        inventory = checker["inventory"]
        report = inventory(before, "")
        checker["compare_states"](before, after, report)
        for bad in ({"serial": 7}, {"lineage": "other"}, {"outputs": {}}, {"resources": before["resources"]}):
            with self.assertRaises(ValueError):
                checker["compare_states"](before, after | bad, report)
        for bad in ({}, after, before | {"version": 3}, before | {"resources": [marker] + before["resources"]}):
            with self.assertRaises(ValueError):
                inventory(bad, "")
        for resource in before["resources"]:
            if resource["name"] in ("brainstore", "allow_quarantine_pruner_eventbridge"):
                resource["instances"] = []
        self.assertEqual(len(inventory(before, "")["removals"]), 5)
        for parent in ("module.services[0].aws_lambda_function.quarantine_pruner", "module.main_vpc[0].aws_vpc.vpc"):
            module, kind, name = parent.rsplit(".", 2)
            resource = {"module": module, "mode": "managed", "type": kind, "name": name, "instances": [{}]}
            with self.assertRaises(ValueError):
                inventory(before | {"resources": before["resources"] + [resource]}, "")
        for invalid in ({"status": "tainted"}, {"deposed": "old"}, {"index_key": 0}):
            bad = deepcopy(before)
            bad["resources"][0]["instances"][0].update(invalid)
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
