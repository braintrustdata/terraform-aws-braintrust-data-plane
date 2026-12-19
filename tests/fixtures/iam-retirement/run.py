#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.15"
# dependencies = []
# ///
"""Produce a saved Terraform retirement plan using a local fake IAM/STS server.

build_retirement_fixture(destination, repository) returns plan JSON and raw state
paths in destination. All HCL is handwritten beside this runner. The provider
uses dummy credentials, disabled metadata discovery, zero retries and explicit
loopback IAM/STS endpoints. Only planning and local state are exercised.
"""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import shutil
import subprocess
import threading
from urllib.parse import parse_qs, quote

ACCOUNT = "123456789012"
REGION = "us-east-1"
DEPLOYMENT = "synthetic"
PROVIDER = 'provider["registry.terraform.io/hashicorp/aws"]'


class FakeAWS(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        request = parse_qs(self.rfile.read(int(self.headers["Content-Length"])).decode())
        action = request.get("Action", [""])[0]
        self.server.actions.append(action)
        if action == "GetCallerIdentity":
            body = f"<GetCallerIdentityResult><Arn>arn:aws:iam::{ACCOUNT}:user/offline</Arn><UserId>offline</UserId><Account>{ACCOUNT}</Account></GetCallerIdentityResult>"
        elif action in ("GetRole", "GetInstanceProfile"):
            name = request["RoleName" if action == "GetRole" else "InstanceProfileName"][0]
            role_id = {"customer-api": "AROAOFFLINECUSTOMER123", "customer-brainstore": "AROAOFFLINEBRAINSTORE"}[name]
            tags = {"BraintrustIAMOwner": "customer", "BraintrustDeploymentName": DEPLOYMENT, "BraintrustIAMDeploymentRegion": REGION}
            tag_xml = "".join(f"<member><Key>{key}</Key><Value>{value}</Value></member>" for key, value in tags.items())
            policy = quote('{"Version":"2012-10-17","Statement":[]}', safe="")
            role = (f"<Path>/</Path><RoleName>{name}</RoleName><RoleId>{role_id}</RoleId>"
                    f"<Arn>arn:aws:iam::{ACCOUNT}:role/{name}</Arn><CreateDate>2026-01-01T00:00:00Z</CreateDate>"
                    f"<AssumeRolePolicyDocument>{policy}</AssumeRolePolicyDocument>"
                    f"<MaxSessionDuration>3600</MaxSessionDuration><Tags>{tag_xml}</Tags>")
            if action == "GetRole":
                body = f"<GetRoleResult><Role>{role}</Role></GetRoleResult>"
            else:
                body = ("<GetInstanceProfileResult><InstanceProfile><Path>/</Path>"
                        f"<InstanceProfileName>{name}</InstanceProfileName>"
                        "<InstanceProfileId>AIPAOFFLINEBRAINSTORE</InstanceProfileId>"
                        f"<Arn>arn:aws:iam::{ACCOUNT}:instance-profile/{name}</Arn>"
                        "<CreateDate>2026-01-01T00:00:00Z</CreateDate>"
                        f"<Roles><member>{role}</member></Roles></InstanceProfile></GetInstanceProfileResult>")
        elif action in ("ListRolePolicies", "ListAttachedRolePolicies", "ListRoleTags"):
            body = f"<{action}Result><IsTruncated>false</IsTruncated></{action}Result>"
        else:
            self.send_error(400, "Unexpected fake AWS action")
            return
        response = f'<{action}Response>{body}<ResponseMetadata><RequestId>offline</RequestId></ResponseMetadata></{action}Response>'.encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/xml")
        self.send_header("Content-Length", str(len(response)))
        self.end_headers()
        self.wfile.write(response)


def initial_state() -> dict:
    resources = []
    for name in ("iam_ownership_mode", "iam_cutover"):
        instance = {"schema_version": 0, "attributes": {"id": name, "input": {"value": True, "type": "bool"},
                    "output": {"value": True, "type": "bool"}, "triggers_replace": None}, "sensitive_attributes": []}
        if name == "iam_cutover":
            instance["index_key"] = 0
        resources.append({"mode": "managed", "type": "terraform_data", "name": name,
                          "provider": 'provider["terraform.io/builtin/terraform"]', "instances": [instance]})
    for kind, attributes in (("aws_region", {"id": REGION, "region": REGION, "name": REGION, "description": "US East (N. Virginia)", "endpoint": "ec2.us-east-1.amazonaws.com"}),
                             ("aws_caller_identity", {"id": ACCOUNT, "account_id": ACCOUNT, "arn": f"arn:aws:iam::{ACCOUNT}:user/offline", "user_id": "offline"})):
        resources.append({"mode": "data", "type": kind, "name": "current", "provider": PROVIDER,
                          "instances": [{"schema_version": 0, "attributes": attributes, "sensitive_attributes": []}]})
    for kind, name, legacy_name in (("aws_iam_role", "api_handler", "legacy-api"),
                                    ("aws_iam_role", "brainstore", "legacy-brainstore"),
                                    ("aws_iam_instance_profile", "brainstore", "legacy-brainstore")):
        path = "role" if kind == "aws_iam_role" else "instance-profile"
        attributes = {
            "id": legacy_name, "name": legacy_name, "arn": f"arn:aws:iam::{ACCOUNT}:{path}/{legacy_name}",
            "tags": {"BraintrustIAMOwner": "braintrust", "BraintrustDeploymentName": DEPLOYMENT},
        }
        resources.append({"module": "module.iam", "mode": "managed", "type": kind, "name": name, "provider": PROVIDER,
                          "instances": [{"index_key": 0, "schema_version": 0, "attributes": attributes, "sensitive_attributes": []}]})
    return {"version": 4, "terraform_version": "1.17.2", "lineage": "00000000-0000-0000-0000-000000000001", "serial": 8,
            "outputs": {}, "resources": resources, "check_results": None}


def build_retirement_fixture(destination: Path, repository: Path) -> tuple[Path, Path]:
    destination.mkdir(parents=True, exist_ok=True)
    fixture = Path(__file__).resolve().parent
    shutil.copy2(fixture / "main.tf", destination / "main.tf")
    shutil.copytree(fixture / "iam", destination / "iam")
    shutil.copy2(repository / ".terraform.lock.hcl", destination / ".terraform.lock.hcl")
    state_path = destination / "terraform.tfstate"
    state_path.write_text(json.dumps(initial_state()))
    environment = {key: value for key, value in os.environ.items() if not key.startswith(("AWS_", "TF_"))}
    environment["AWS_EC2_METADATA_DISABLED"] = "true"
    server = ThreadingHTTPServer(("127.0.0.1", 0), FakeAWS)
    server.actions = []
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        def terraform(*arguments):
            result = subprocess.run(["terraform", *arguments], cwd=destination, env=environment, capture_output=True, text=True)
            if result.returncode:
                raise RuntimeError(result.stdout + result.stderr)
            return result.stdout
        terraform("init", "-backend=false", f"-plugin-dir={repository / '.terraform/providers'}")
        terraform("plan", "-input=false", "-refresh=false", "-out=retirement.tfplan", f"-var=endpoint=http://127.0.0.1:{server.server_port}")
        plan_path = destination / "retirement.json"
        plan_path.write_text(terraform("show", "-json", "retirement.tfplan"))
        # Persist the exact representation Terraform reads, including schema defaults.
        state_path.write_text(terraform("state", "pull"))
        return plan_path, state_path
    finally:
        server.shutdown()
        server.server_close()
        thread.join()
