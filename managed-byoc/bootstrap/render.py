#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = []
# ///
"""Render a released AWS bootstrap blueprint without contacting AWS."""

import argparse
import hashlib
import json
from pathlib import Path
import re

SCHEMA = "braintrust.byoc.aws-bootstrap-package/v1"
IDENTITY_MODEL = "customer-three-role-per-data-plane-license/v1"
MARKER = re.compile(r"<([A-Z_]+)>")


def compact(document):
    return json.dumps(document, sort_keys=True, separators=(",", ":")).encode()


def validate_inputs(values, expected):
    if len(expected) != len(set(expected)) or set(values) != set(expected) or any(not isinstance(v, str) for v in values.values()):
        raise ValueError("Supply exactly the string-valued binding inputs in manifest.json")
    patterns = {
        "ACCOUNT_ID": r"[0-9]{12}",
        "METRIC_RECEIVER_ACCOUNT_ID": r"[0-9]{12}",
        "REGION": r"[a-z]{2}-[a-z]+-[0-9]+",
        "BOOTSTRAP_IDENTIFIER": r"[a-z0-9][a-z0-9-]{0,15}",
        "MANAGED_RESOURCE_PREFIX": r"[a-z0-9][a-z0-9-]{0,6}-",
        "DEPLOYMENT_PRINCIPAL_ARN": r"arn:aws:iam::[0-9]{12}:role/[A-Za-z0-9_+=,.@/-]+",
        "OBSERVER_PRINCIPAL_ARN": r"arn:aws:iam::[0-9]{12}:role/[A-Za-z0-9_+=,.@/-]+",
        "DIAGNOSTICS_PRINCIPAL_ARN": r"arn:aws:iam::[0-9]{12}:role/[A-Za-z0-9_+=,.@/-]+",
        "STATE_BUCKET": r"[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]",
        "OPERATION_LOG_BUCKET": r"[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]",
    }
    if set(patterns) != set(expected):
        raise ValueError("Unrecognized bootstrap binding format")
    for name, pattern in patterns.items():
        if not re.fullmatch(pattern, values[name]):
            raise ValueError(f"Invalid binding input: {name}")
        if name.endswith("PRINCIPAL_ARN") and len(values[name]) > 256:
            raise ValueError(f"Binding principal ARN exceeds the reviewed length limit: {name}")
    if values["ACCOUNT_ID"] == values["METRIC_RECEIVER_ACCOUNT_ID"]:
        raise ValueError("Metrics receiver must differ from the bootstrap account")
    if values["STATE_BUCKET"] == values["OPERATION_LOG_BUCKET"]:
        raise ValueError("State and operation-log buckets must differ")
    for name in ("STATE_BUCKET", "OPERATION_LOG_BUCKET"):
        value = values[name]
        if any(s in value for s in ("..", ".-", "-.")) or value.startswith(values["MANAGED_RESOURCE_PREFIX"]):
            raise ValueError(f"Invalid bootstrap bucket: {name}")


def render(directory, values):
    manifest = json.loads((directory / "manifest.json").read_bytes())
    if manifest["schema_version"] != SCHEMA or manifest["identity_model"] != IDENTITY_MODEL:
        raise ValueError("Unrecognized bootstrap package format")
    validate_inputs(values, manifest["inputs"])

    def substitute(value):
        if isinstance(value, str):
            return MARKER.sub(lambda match: values[match[1]], value)
        if isinstance(value, list):
            return [substitute(item) for item in value]
        if isinstance(value, dict):
            if any(MARKER.search(key) for key in value):
                raise ValueError("Binding substitutions in object keys are forbidden")
            return {key: substitute(item) for key, item in value.items()}
        return value

    output = {}
    if set(manifest["files"]) != {"cloudformation.template.json", "customer-service-control-policy.json"}:
        raise ValueError("Unexpected bootstrap package files")
    for name, expected in manifest["files"].items():
        raw = (directory / name).read_bytes()
        if hashlib.sha256(raw).hexdigest() != expected:
            raise ValueError(f"Bootstrap package hash mismatch: {name}")
        output[name] = compact(substitute(json.loads(raw)))
    if len(output["cloudformation.template.json"]) > 51200:
        raise ValueError("Rendered template exceeds CloudFormation's inline limit")
    template = json.loads(output["cloudformation.template.json"])
    def validate_policy(document):
        if not isinstance(document, dict) or document.get("Version") != "2012-10-17" or not isinstance(document.get("Statement"), list) or not document["Statement"] or not all(isinstance(s, dict) and s for s in document["Statement"]):
            raise ValueError("Invalid bootstrap policy document")

    for resource in template["Resources"].values():
        if resource["Type"] == "AWS::IAM::ManagedPolicy":
            validate_policy(resource["Properties"]["PolicyDocument"])
            if len(compact(resource["Properties"]["PolicyDocument"])) > 6144:
                raise ValueError("Rendered managed policy exceeds IAM's size limit")
    validate_policy(json.loads(output["customer-service-control-policy.json"]))
    if len(output["customer-service-control-policy.json"]) > 5120:
        raise ValueError("Rendered SCP exceeds the organization policy size limit")
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--inputs", type=Path, required=True)
    parser.add_argument("--output-dir", type=Path, required=True)
    args = parser.parse_args()
    try:
        output = render(Path(__file__).resolve().parent, json.loads(args.inputs.read_bytes()))
        args.output_dir.mkdir(mode=0o700, parents=True, exist_ok=False)
        for name, raw in output.items():
            (args.output_dir / name).write_bytes(raw)
    except (ValueError, KeyError, OSError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
