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
import sys
from tempfile import TemporaryDirectory
import unittest

ROOT = Path(__file__).resolve().parents[1]
checker = runpy.run_path(str(ROOT / "scripts/check-iam-migration-state"))
fixture = runpy.run_path(str(ROOT / "tests/fixtures/iam-retirement/run.py"))


class RetirementTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with TemporaryDirectory() as directory:
            plan_path, state_path = fixture["build_retirement_fixture"](Path(directory), ROOT)
            plan, state = json.loads(plan_path.read_bytes()), json.loads(state_path.read_bytes())
        context = {"account_id": fixture["ACCOUNT"], "region": fixture["REGION"], "deployment_name": fixture["DEPLOYMENT"]}
        role = {"arn": f"arn:aws:iam::{fixture['ACCOUNT']}:role/customer-api", "unique_id": "AROAOFFLINECUSTOMER123"}
        brainstore = {"arn": f"arn:aws:iam::{fixture['ACCOUNT']}:role/customer-brainstore", "unique_id": "AROAOFFLINEBRAINSTORE"}
        profile = {"arn": f"arn:aws:iam::{fixture['ACCOUNT']}:instance-profile/customer-brainstore",
                   "unique_id": "AIPAOFFLINEBRAINSTORE", "role_id": brainstore["unique_id"]}
        iam = {"identities": {"role.api_handler": role, "role.brainstore": brainstore, "instance_profile.brainstore": profile},
               "permissions_sha256": "a" * 64}
        source = {key: state[key] for key in ("lineage", "serial")}
        evidence = {"workflow_id": "test", "context": context, "source": source, "plan_sha256": "digest",
                    "cutover_succeeded": True, "runtime_verified": True, "policies_adopted": True, "cleanup_verified": True,
                    "cutover_iam": iam, "current_iam": iam}
        cls.plan, cls.state, cls.evidence = plan, state, evidence

    def test_retirement_rejects_a_recreated_instance_profile(self):
        plan = deepcopy(self.plan)
        prior = checker["planned_resources"](plan["prior_state"]["values"]["root_module"])
        profile = prior["module.iam.data.aws_iam_instance_profile.external[0]"]["values"]
        self.assertEqual(profile["id"], "AIPAOFFLINEBRAINSTORE")
        profile["id"] = "AIPAOFFLINEREPLACEMENT"
        with self.assertRaisesRegex(ValueError, "Customer InstanceProfileId changed"):
            checker["check_retirement"](plan, self.evidence, self.state, "", self.evidence["context"], "digest")

    def test_retires_only_verified_legacy_iam(self):
        plan, state, evidence = self.plan, self.state, self.evidence
        context, iam, source = evidence["context"], evidence["cutover_iam"], evidence["source"]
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
        role = iam["identities"]["role.api_handler"]
        recreated = iam | {"identities": iam["identities"] | {"role.api_handler": role | {"unique_id": "replacement"}}}
        for change in ({"cleanup_verified": False}, {"plan_sha256": "other"}, {"current_iam": recreated},
                       {"current_iam": iam | {"permissions_sha256": "b" * 64}},
                       {"cutover_iam": recreated, "current_iam": recreated}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                check(plan, evidence | change, state, "", context, "digest")
        changes = plan["resource_changes"]
        markers = [item for item in changes if item["change"]["actions"] == ["no-op"]]
        handoff = plan | {"applyable": False, "resource_changes": markers}
        checker["check_source_plan"](handoff, state, "", retiring=False)
        for bad in ({"deferred_changes": [{}]}, {"resource_changes": markers[1:]},
                    {"resource_changes": changes}, {"output_changes": {"x": {"actions": ["update"]}}}):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                checker["check_source_plan"](handoff | bad, state, "", retiring=False)
        for bad in ({"deferred_changes": [{}]}, {"resource_changes": markers}, {"applyable": False}):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                check(plan | bad, evidence, state, "", context, "digest")

        current = state | {"serial": state["serial"] + 1}
        receipt = {"reviewed": True, "removal": source | {"sha256": "a"}, "current": source | {"serial": current["serial"], "sha256": "b"}}
        reconcile = checker["check_reconciliation"]
        reconcile(state, current, {"reconciliation": receipt}, "", "a", "b")
        for bad in (state, current | {"lineage": "other"}, current | {"resources": []}):
            with self.assertRaises(ValueError):
                reconcile(state, bad, {"reconciliation": receipt}, "", "a", "b")


class MigrationTests(unittest.TestCase):
    def check_drift(self, drift, *, retiring, prefix="module.stack[0]"):
        state = fixture["initial_state"]()
        markers = []
        for resource in state["resources"]:
            if resource["type"] != "terraform_data":
                continue
            if prefix:
                resource["module"] = prefix
            name = resource["name"]
            address = checker["resource_address"](resource) + ("[0]" if name == "iam_cutover" else "")
            values = {"id": name, "input": True}
            markers.append({"address": address, "type": "terraform_data",
                            "change": {"actions": ["no-op"], "before": values, "after": values}})
        plan = {"complete": True, "errored": False, "applyable": retiring,
                "resource_changes": markers, "resource_drift": drift}
        return checker["check_source_plan"](plan, state, prefix, retiring=retiring)

    def test_handoff_and_retirement_accept_drift_outside_protected_resources(self):
        drift = [{"address": "module.stack[0].module.database[0].aws_db_instance.main",
                  "change": {"actions": ["update"], "before": {"latest_restorable_time": "2026-12-18T23:16:31Z"},
                             "after": {"latest_restorable_time": "2026-12-18T23:26:31Z"}}},
                 {"address": "module.stack[1].module.iam.aws_iam_role.api[0]"},
                 {"address": "module.stack[0].module.iam_other.aws_iam_role.api[0]"},
                 {"address": "module.stack[0].module.main_vpc[0].aws_vpc_endpoint.secrets_manager[0]"}]
        for retiring in (False, True):
            with self.subTest(retiring=retiring):
                changes = self.check_drift(drift, retiring=retiring)
                self.assertIn("module.stack[0].terraform_data.iam_cutover[0]", changes)

    def test_handoff_and_retirement_reject_protected_drift(self):
        for prefix in ("", "module.stack[0]"):
            base = prefix + "." if prefix else ""
            for address, field in (
                ("terraform_data.iam_ownership_mode", "input"),
                ("terraform_data.iam_cutover[0]", "input"),
                ("module.storage.aws_s3_bucket_policy.brainstore[0]", "policy"),
                ("module.other.aws_s3_bucket_policy.extra", "policy"),
                ("aws_lambda_permission.extra[0]", "statement_id"),
                ("module.kms[0].aws_kms_key.braintrust", "policy"),
                ("module.main_vpc[0].aws_vpc_endpoint.s3", "policy"),
                ("module.iam.aws_iam_role.api_handler[0]", "assume_role_policy"),
                ("module.iam.aws_iam_role_policy_attachment.api[0]", "policy_arn"),
            ):
                update = {"address": base + address, "change": {"actions": ["update"],
                          "before": {field: "original"}, "after": {field: "changed"}}}
                deletion = {"address": base + address, "change": {"actions": ["delete"], "after": None}}
                moved = update | {"previous_address": base + address, "address": "module.other.aws_kms_key.moved"}
                for retiring in (False, True):
                    for drift in (update, deletion, moved):
                        with self.subTest(retiring=retiring, drift=drift), self.assertRaisesRegex(ValueError, "protected resource"):
                            self.check_drift([drift], retiring=retiring, prefix=prefix)

    def test_rejects_drift_without_a_resource_address(self):
        for retiring in (False, True):
            with self.subTest(retiring=retiring), self.assertRaisesRegex(ValueError, "drift resource address"):
                self.check_drift([{}], retiring=retiring)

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

    def removal_state(self):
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
        return before

    def test_removes_only_reviewed_policy_bindings(self):
        before = self.removal_state()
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
            if resource["type"] in ("aws_s3_bucket_policy", "aws_lambda_permission") and resource["name"] in ("brainstore", "allow_quarantine_pruner_eventbridge"):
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

    def test_verifies_two_removals_against_the_original_inventory(self):
        before = self.removal_state()
        report = checker["inventory"](before, "")
        with TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "terraform.tfstate").write_text(json.dumps(before))
            env = {key: value for key, value in os.environ.items() if not key.startswith(("TF_", "AWS_"))}

            def terraform(*args):
                return subprocess.run(["terraform", "state", *args], cwd=root, env=env,
                                      capture_output=True, check=True).stdout

            (root / "before.tfstate").write_bytes(terraform("pull"))
            addresses = [item["address"] for item in report["removals"]]
            terraform("rm", *addresses[:-1])
            (root / "partial.tfstate").write_bytes(terraform("pull"))
            terraform("rm", addresses[-1])
            (root / "after.tfstate").write_bytes(terraform("pull"))
            (root / ".terraform").mkdir(exist_ok=True)
            (root / ".terraform/terraform.tfstate").write_text(json.dumps({"backend": {"type": "local", "config": {}}}))
            result = subprocess.run([
                sys.executable, ROOT / "scripts/check-iam-migration-state",
                "--before", "before.tfstate", "--after", "partial.tfstate", "--after", "after.tfstate",
                "--module-prefix", "", "--working-directory", ".", "--backend-type", "local",
                "--backend-config-sha256", hashlib.sha256(b"{}").hexdigest(), "--workspace", "default",
            ], cwd=root, env=env, capture_output=True, check=True)
            self.assertTrue(json.loads(result.stdout)["postcheck_passed"])

    def test_rejects_incomplete_repeated_or_unrelated_removal_steps(self):
        before = self.removal_state()
        report = checker["inventory"](before, "")
        policies = [r for r in before["resources"] if r["type"] in ("aws_s3_bucket_policy", "aws_lambda_permission")]
        retained = [r for r in before["resources"] if r not in policies]
        partial = before | {"serial": before["serial"] + 1, "resources": retained + policies[:1]}
        after = partial | {"serial": partial["serial"] + 1, "resources": retained}
        edited = deepcopy(partial)
        edited["resources"][0]["instances"][0]["attributes"]["id"] = "different"
        for case, intermediate, final in (
            ("unapproved removal", partial | {"resources": retained[1:] + policies[:1]}, after),
            ("serial jump", partial | {"serial": partial["serial"] + 1}, after),
            ("changed retained attribute", edited, after),
            ("different lineage", partial | {"lineage": "other"}, after),
            ("repeated removal", partial, partial | {"serial": after["serial"]}),
            ("reintroduced binding", partial, after | {"resources": retained + policies[1:2]}),
            ("missing snapshot", None, after),
            ("unfinished removal", None, partial),
        ):
            with self.subTest(case=case), self.assertRaises(ValueError):
                checker["compare_states"](before, final, report, intermediates=[] if intermediate is None else [intermediate])

    def test_removal_accepts_reordered_checks_and_objects_but_rejects_other_differences(self):
        before = self.removal_state()
        first = {"object_addr": "aws_iam_role.worker[0]", "status": "pass"}
        second = {"object_addr": "aws_iam_role.worker[1]", "status": "pass"}
        roles = {"object_kind": "resource", "config_addr": "aws_iam_role.worker",
                 "status": "pass", "objects": [first, second]}
        pending = {"object_kind": "check", "config_addr": "check.ready", "status": "unknown", "objects": None}
        before["check_results"] = [roles, pending]
        before["outputs"] = {"order": {"value": ["a", "b"], "type": ["list", "string"]}}
        reversed_roles = roles | {"objects": [second, first]}
        after = before | {"serial": before["serial"] + 1, "check_results": [pending, reversed_roles]}
        report = checker["inventory"](before, "")
        after["resources"] = [r for r in before["resources"] if r["type"] not in ("aws_s3_bucket_policy", "aws_lambda_permission")]
        compare = checker["compare_states"]
        compare(before, after, report)

        for checks in (
            [pending | {"status": "fail"}, reversed_roles],
            [pending, roles | {"objects": [second, first | {"status": "fail"}]}],
            [pending, roles | {"objects": [second]}],
            [pending, roles | {"objects": [second, first, first]}],
            [pending | {"objects": []}, reversed_roles],
            [reversed_roles],
            [pending, pending, reversed_roles],
        ):
            with self.subTest(checks=checks), self.assertRaises(ValueError):
                compare(before, after | {"check_results": checks}, report)
        with self.assertRaises(ValueError):
            compare(before, after | {"outputs": {"order": {"value": ["b", "a"], "type": ["list", "string"]}}}, report)

    def test_rejects_a_different_backend_workspace(self):
        metadata = {"backend": {"type": "s3", "config": {}}}
        digest = hashlib.sha256(b"{}").hexdigest()
        checker["validate_context"](metadata, "test", "s3", digest, "test")
        with self.assertRaises(ValueError):
            checker["validate_context"](metadata, "wrong", "s3", digest, "test")


if __name__ == "__main__":
    unittest.main()
