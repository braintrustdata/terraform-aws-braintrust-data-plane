import base64
import hashlib
import importlib.util
import json
import unittest
from pathlib import Path
from unittest.mock import patch

import botocore.session

spec = importlib.util.spec_from_file_location("sandbox_installer", Path(__file__).with_name("installer.py"))
installer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(installer)

from cryptography import x509
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.oid import ExtendedKeyUsageOID

SECRETS = {"seed": "arn:seed", "server": "arn:server", "client": "arn:client"}


class FakeSecrets:
    def __init__(self, values=None):
        self.values = dict(values or {})
        self.writes = []

    def read(self, arn, version_id=None):
        return self.values.get((arn, version_id), self.values.get(arn))

    def write(self, arn, value):
        self.values[arn] = value
        self.writes.append(arn)


class FakeKube:
    def __init__(self):
        self.objects = {}
        self.requests = []
        self.worker_replicas = 1
        self.node_group_name = "sandbox-123"
        self.worker_revision = "worker-revision"
        # Worker count once the controller has drained after a --replicas=0 patch.
        self.drained_replicas = 0

    def request(self, path, method="GET", body=None, missing=False):
        self.requests.append((method, path))
        if method == "PUT" and path.endswith("/deployments/sandbox-worker-controller"):
            self.worker_replicas = self.drained_replicas
        if method == "GET":
            if path.endswith("/statefulsets/sandbox-service"):
                count = self.worker_replicas
                return {
                    "metadata": {"generation": 1, "uid": "worker-workload"},
                    "spec": {"replicas": count, "template": {"spec": {"nodeSelector": {
                        "eks.amazonaws.com/nodegroup": self.node_group_name,
                    }}}},
                    "status": {"observedGeneration": 1, "replicas": count, "updatedReplicas": count,
                               "readyReplicas": count, "updateRevision": self.worker_revision},
                }
            return self.objects.get(path)
        if method == "POST":
            name = body["metadata"]["name"]
            self.objects[path.rstrip("/") + "/" + name] = body
        else:
            self.objects[path] = body
        return body


def tls_event(hostname="nodes.test.sandbox.internal", action=None):
    event = {"hostname": hostname, "secrets": SECRETS}
    if action:
        event["tf"] = {"action": action}
    return event


def verify(cert_pem, ca_pem):
    cert = x509.load_pem_x509_certificate(cert_pem.encode())
    ca = x509.load_pem_x509_certificate(ca_pem.encode())
    ca.public_key().verify(cert.signature, cert.tbs_certificate_bytes, ec.ECDSA(hashes.SHA256()))
    return cert


class TlsTests(unittest.TestCase):
    def test_creates_persistent_mutual_tls_without_returning_keys(self):
        secrets = FakeSecrets()
        result = installer.tls_handler(tls_event(), None, secrets=secrets)

        self.assertEqual(set(result), {"server_tls_secret_arn", "client_tls_secret_arn", "tls_revision"})
        self.assertNotIn("PRIVATE KEY", json.dumps(result))
        self.assertEqual(secrets.writes, ["arn:seed", "arn:server", "arn:client"])
        seed = json.loads(secrets.values["arn:seed"])
        server = json.loads(secrets.values["arn:server"])
        client = json.loads(secrets.values["arn:client"])
        # Each side trusts the other side's CA, as the Loop init container and chart expect.
        self.assertEqual(server["ca_cert"], seed["client"]["cert"])
        self.assertEqual(client["ca_cert"], seed["server"]["cert"])
        server_cert = verify(server["cert"], seed["server"]["cert"])
        client_cert = verify(client["cert"], seed["client"]["cert"])
        self.assertEqual(server_cert.extensions.get_extension_for_class(x509.SubjectAlternativeName).value.get_values_for_type(x509.DNSName),
                         ["nodes.test.sandbox.internal"])
        self.assertEqual(list(server_cert.extensions.get_extension_for_class(x509.ExtendedKeyUsage).value), [ExtendedKeyUsageOID.SERVER_AUTH])
        self.assertEqual(list(client_cert.extensions.get_extension_for_class(x509.ExtendedKeyUsage).value), [ExtendedKeyUsageOID.CLIENT_AUTH])
        ca = x509.load_pem_x509_certificate(seed["server"]["cert"].encode())
        self.assertTrue(ca.extensions.get_extension_for_class(x509.BasicConstraints).value.ca)
        for bundle in (server, client):
            self.assertTrue(all(bundle[field] for field in installer.TLS_SECRET_FIELDS))

    def test_reuses_stored_bundles(self):
        secrets = FakeSecrets()
        first = installer.tls_handler(tls_event(), None, secrets=secrets)
        secrets.writes.clear()
        second = installer.tls_handler(tls_event(), None, secrets=secrets)
        self.assertEqual(secrets.writes, [])
        self.assertEqual(first["tls_revision"], second["tls_revision"])

    def test_hostname_change_reissues_only_the_server_certificate(self):
        secrets = FakeSecrets()
        first = installer.tls_handler(tls_event(), None, secrets=secrets)
        seed, client = secrets.values["arn:seed"], secrets.values["arn:client"]
        secrets.writes.clear()
        second = installer.tls_handler(tls_event("nodes.other.sandbox.internal"), None, secrets=secrets)
        self.assertEqual(secrets.writes, ["arn:server"])
        self.assertEqual(secrets.values["arn:seed"], seed)
        self.assertEqual(secrets.values["arn:client"], client)
        self.assertNotEqual(first["tls_revision"], second["tls_revision"])

    def test_refuses_to_rotate_trust_roots(self):
        secrets = FakeSecrets()
        installer.tls_handler(tls_event(), None, secrets=secrets)
        other = FakeSecrets()
        installer.tls_handler(tls_event(), None, secrets=other)
        secrets.values["arn:server"] = other.values["arn:server"]
        with self.assertRaisesRegex(RuntimeError, "trust roots differ"):
            installer.tls_handler(tls_event(), None, secrets=secrets)

    def test_refuses_to_replace_an_invalid_bundle(self):
        secrets = FakeSecrets()
        installer.tls_handler(tls_event(), None, secrets=secrets)
        secrets.values["arn:client"] = json.dumps({"cert": "x"})
        with self.assertRaisesRegex(RuntimeError, "invalid"):
            installer.tls_handler(tls_event(), None, secrets=secrets)

    def test_delete_keeps_secrets(self):
        secrets = FakeSecrets()
        self.assertEqual(installer.tls_handler(tls_event(action="delete"), None, secrets=secrets), {})
        self.assertEqual(secrets.writes, [])

    def test_rejects_invalid_hostname(self):
        with self.assertRaisesRegex(RuntimeError, "hostname"):
            installer.tls_handler(tls_event("bad host"), None, secrets=FakeSecrets())


class DownloadTests(unittest.TestCase):
    def test_requires_a_pin(self):
        with self.assertRaisesRegex(RuntimeError, "Missing SHA-256"):
            installer.download("https://example.com/file", "")

    def test_rejects_a_mismatch(self):
        class Response:
            def __enter__(self):
                return self

            def __exit__(self, *args):
                return False

            def read(self):
                return b"tampered"

        with patch.object(installer.urllib.request, "urlopen", return_value=Response()), \
                self.assertRaisesRegex(RuntimeError, "Checksum mismatch"):
            installer.download("https://example.com/file", hashlib.sha256(b"expected").hexdigest())

    def test_loads_pinned_wheels(self):
        import io
        import sys
        import tempfile
        import zipfile

        wheel = io.BytesIO()
        with zipfile.ZipFile(wheel, "w") as archive:
            archive.writestr("pinned_wheel_probe.py", "VALUE = 7\n")
        with tempfile.TemporaryDirectory() as path, \
                patch.object(installer, "download", return_value=wheel.getvalue()) as download:
            installer.load_crypto([{"url": "https://example.com/probe.whl", "sha256": "c" * 64}], Path(path))
            try:
                import pinned_wheel_probe
                self.assertEqual(pinned_wheel_probe.VALUE, 7)
            finally:
                sys.path.remove(path)
                sys.modules.pop("pinned_wheel_probe", None)
        download.assert_called_once_with("https://example.com/probe.whl", "c" * 64)


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        tls_secrets = FakeSecrets()
        self.tls = installer.tls_handler(tls_event(), None, secrets=tls_secrets)
        tls_secrets.values[("arn:license", "license-version")] = "license-value"
        self.secrets = tls_secrets
        self.kube = FakeKube()
        self.helm_calls = []
        self.helm_results = {}
        self.suspended = []

    def event(self, action=None):
        event = {
            "cluster_name": "bt-test-sandbox",
            "namespace": "braintrust-sandbox",
            "node_group_name": "sandbox-123",
            "worker_autoscaling_group": "eks-sandbox-123-abcd",
            "chart": "oci://public.ecr.aws/braintrust/helm/sandbox-service",
            "chart_version": "0.0.0-test",
            "helm": {"url": "https://get.helm.sh/helm.tgz", "sha256": "b" * 64},
            "helm_timeout_seconds": 780,
            "helm_values": {"hostname": "nodes.test.sandbox.internal", "replicas": 1},
            "server_tls_secret_arn": "arn:server",
            "client_tls_secret_arn": "arn:client",
            "tls_revision": self.tls["tls_revision"],
            "license_key_secret_arn": "arn:license",
            "license_key_secret_version": "license-version",
        }
        if action:
            event["tf"] = {"action": action}
        return event

    def run_release(self, event):
        suspended = self.suspended

        class Autoscaling:
            def suspend_processes(self, **request):
                suspended.append(request)

        class Eks:
            def describe_cluster(self, name):
                return {"cluster": {"endpoint": "https://eks.example.internal",
                                    "certificateAuthority": {"data": base64.b64encode(b"ca").decode()}}}

        class Result:
            def __init__(self, returncode=0, stderr=""):
                self.returncode = returncode
                self.stderr = stderr

        def fake_helm(binary, kubeconfig, *args):
            self.helm_calls.append(args)
            config = json.loads(Path(kubeconfig).read_text())
            self.assertEqual(config["users"][0]["user"]["token"], "test-token")
            if args[0] == "upgrade" and "--values" in args:
                self.values = json.loads(Path(args[args.index("--values") + 1]).read_text())
                if not self.helm_results.get("upgrade", (0, ""))[0]:
                    if self.kube.node_group_name != event["node_group_name"]:
                        self.kube.node_group_name = event["node_group_name"]
                        self.kube.worker_revision = "replacement-revision"
                    self.seed_controller()
                    self.confirm_worker_rollout()
            return Result(*self.helm_results.get(args[0], (0, "")))

        with patch.object(installer, "Kube", return_value=self.kube), \
                patch.object(installer, "helm_binary", return_value=Path("/bin/true")), \
                patch.object(installer, "helm", side_effect=fake_helm):
            return installer.release_handler(event, None, secrets=self.secrets, eks=Eks(), token_source=lambda: "test-token", autoscaling=Autoscaling())

    def secret_data(self, name):
        body = self.kube.objects[f"/api/v1/namespaces/braintrust-sandbox/secrets/{name}"]
        return {key: base64.b64decode(value).decode() for key, value in body["data"].items()}

    def test_install_writes_credentials_and_waits_for_workers(self):
        result = self.run_release(self.event())

        self.assertEqual(result, {"release": "sandbox-service", "namespace": "braintrust-sandbox"})
        self.assertIn(("POST", "/api/v1/namespaces"), self.kube.requests)
        client = json.loads(self.secrets.values["arn:client"])
        server = json.loads(self.secrets.values["arn:server"])
        self.assertEqual(self.secret_data("sandbox-client-tls"), {"client.pem": client["cert"], "client.key": client["key"], "server-ca.pem": client["ca_cert"]})
        self.assertEqual(self.secret_data("sandbox-tls"), {"cert.pem": server["cert"], "key.pem": server["key"], "ca_cert.pem": server["ca_cert"]})
        self.assertEqual(self.secret_data("sandbox-telemetry"), {"license-key": "license-value"})
        upgrade = self.helm_calls[0]
        self.assertEqual(upgrade[:6], ("upgrade", "--install", "sandbox-service",
                                       "oci://public.ecr.aws/braintrust/helm/sandbox-service", "--version", "0.0.0-test"))
        self.assertIn("--wait", upgrade)
        self.assertIn("--atomic", upgrade)
        self.assertIn(("GET", self.ROLLOUT), self.kube.requests)
        self.assertEqual(upgrade[upgrade.index("--timeout") + 1], "780s")
        self.assertEqual(self.values["tlsRevision"], installer.worker_revision(self.event()))
        self.assertEqual(self.values["hostname"], "nodes.test.sandbox.internal")
        self.assertIn(("GET", "/apis/apps/v1/namespaces/braintrust-sandbox/statefulsets/sandbox-service"), self.kube.requests)
        self.assertEqual(self.suspended, [{"AutoScalingGroupName": "eks-sandbox-123-abcd", "ScalingProcesses": ["AZRebalance"]}])

    def test_update_preserves_secret_metadata(self):
        self.run_release(self.event())
        path = "/api/v1/namespaces/braintrust-sandbox/secrets/sandbox-tls"
        self.kube.objects[path]["metadata"]["resourceVersion"] = "7"
        self.run_release(self.event("update"))
        self.assertIn(("PUT", path), self.kube.requests)
        self.assertEqual(self.kube.objects[path]["metadata"]["resourceVersion"], "7")

    def test_confirmed_same_group_update_does_not_wait_for_new_workers(self):
        self.confirm_worker_rollout()
        with patch.object(self, "confirm_worker_rollout"), \
                patch.object(installer, "wait_for_workers", side_effect=TimeoutError) as wait:
            result = self.run_release(self.event("update"))

        self.assertEqual(result, {"release": "sandbox-service", "namespace": "braintrust-sandbox"})
        wait.assert_not_called()
        self.assertNotIn("--wait", self.helm_calls[0])
        self.assertNotIn("--atomic", self.helm_calls[0])

    def test_update_waits_for_workers_without_a_confirmed_rollout(self):
        self.run_release(self.event("update"))
        self.assertIn("--wait", self.helm_calls[0])
        self.assertIn("--atomic", self.helm_calls[0])
        self.assertIn(("GET", self.ROLLOUT), self.kube.requests)

    def test_pool_replacement_waits_even_after_the_selector_changes(self):
        self.confirm_worker_rollout()
        event = self.event("update")
        event["node_group_name"] = "sandbox-456"
        for pool in ("sandbox-123", "sandbox-456"):
            with self.subTest(pool=pool):
                self.assertEqual(self.kube.node_group_name, pool)
                with patch.object(self, "confirm_worker_rollout"), \
                        patch.object(installer.time, "monotonic", side_effect=[0, 10_000]), \
                        self.assertRaisesRegex(RuntimeError, "Run the apply again to resume waiting"):
                    self.run_release(event)
                self.assertIn("--wait", self.helm_calls[-1])
                self.assertIn("--atomic", self.helm_calls[-1])

        self.run_release(event)
        self.assertIn("--wait", self.helm_calls[-1])
        self.assertEqual(self.kube.objects[self.ROLLOUT]["data"]["revision"], "replacement-revision")

    def test_license_only_change_rolls_workers(self):
        self.run_release(self.event())
        first = self.values["tlsRevision"]
        self.run_release(self.event("update"))
        self.assertEqual(self.values["tlsRevision"], first)

        self.secrets.values[("arn:license", "license-version-2")] = "rotated-license"
        event = self.event("update")
        event["license_key_secret_version"] = "license-version-2"
        self.run_release(event)
        self.assertNotIn("--wait", self.helm_calls[-1])
        self.assertEqual(self.secret_data("sandbox-telemetry"), {"license-key": "rotated-license"})
        # The chart annotates the worker pod template with tlsRevision, so a new
        # value makes the controller drain and replace workers.
        self.assertNotEqual(self.values["tlsRevision"], first)
        self.assertEqual({key: value for key, value in self.values.items() if key != "tlsRevision"}, event["helm_values"])

    def test_missing_license_value_fails(self):
        del self.secrets.values[("arn:license", "license-version")]
        with self.assertRaisesRegex(RuntimeError, "license"):
            self.run_release(self.event())

    CONTROLLER = "/apis/apps/v1/namespaces/braintrust-sandbox/deployments/sandbox-worker-controller"
    ROLLOUT = "/api/v1/namespaces/braintrust-sandbox/configmaps/sandbox-rollout"

    def confirm_worker_rollout(self):
        self.kube.objects[self.ROLLOUT] = {"data": {
            "workload_uid": "worker-workload",
            "revision": self.kube.worker_revision,
            "configuration_revision": "3",
            "replicas": str(self.kube.worker_replicas),
        }}

    def seed_controller(self):
        self.kube.objects[self.CONTROLLER] = {"metadata": {"name": "sandbox-worker-controller", "resourceVersion": "9"}, "spec": {"template": {"spec": {"containers": [
            {"name": "worker-controller", "args": ["--endpoint=https://nodes.test.sandbox.internal:9400", "--replicas=1", "--configuration-revision=3"]},
        ]}}}}

    def test_delete_drains_through_the_controller_then_uninstalls(self):
        self.seed_controller()
        self.assertEqual(self.run_release(self.event("delete")), {})
        self.assertEqual([call[0] for call in self.helm_calls], ["status", "uninstall"])
        controller = self.kube.objects[self.CONTROLLER]
        self.assertEqual(controller["spec"]["template"]["spec"]["containers"][0]["args"],
                         ["--endpoint=https://nodes.test.sandbox.internal:9400", "--replicas=0", "--configuration-revision=3"])
        self.assertEqual(controller["metadata"]["resourceVersion"], "9")
        self.assertIn(("PUT", self.CONTROLLER), self.kube.requests)
        self.assertEqual(self.suspended, [])

    def test_install_timeout_asks_for_a_retry(self):
        self.kube.worker_replicas = 0
        with patch.object(installer.time, "sleep"), \
                patch.object(installer.time, "monotonic", side_effect=[0, 10_000]), \
                self.assertRaisesRegex(RuntimeError, "Run the apply again to resume waiting"):
            self.run_release(self.event())

    def test_replacement_pool_suspends_az_rebalancing(self):
        self.run_release(self.event())
        event = self.event("update")
        event["worker_autoscaling_group"] = "eks-sandbox-456-efgh"
        self.run_release(event)
        self.assertEqual([request["AutoScalingGroupName"] for request in self.suspended], ["eks-sandbox-123-abcd", "eks-sandbox-456-efgh"])

    def test_delete_without_a_release_does_nothing(self):
        self.helm_results["status"] = (1, "Error: release: not found")
        self.assertEqual(self.run_release(self.event("delete")), {})
        self.assertEqual([call[0] for call in self.helm_calls], ["status"])

    def test_delete_fails_when_status_is_unknown(self):
        self.seed_controller()
        self.helm_results["status"] = (1, "Error: Kubernetes cluster unreachable: the server has asked for the client to provide credentials")
        with self.assertRaisesRegex(RuntimeError, "status check failed"):
            self.run_release(self.event("delete"))
        self.assertEqual([call[0] for call in self.helm_calls], ["status"])
        self.assertNotIn(("PUT", self.CONTROLLER), self.kube.requests)

    def test_delete_fails_clearly_while_workers_drain(self):
        self.seed_controller()
        self.kube.drained_replicas = 1
        with patch.object(installer.time, "sleep"), \
                patch.object(installer.time, "monotonic", side_effect=[0, 0, 10_000]), \
                self.assertRaisesRegex(RuntimeError, "still draining"):
            self.run_release(self.event("delete"))
        self.assertNotIn("uninstall", [call[0] for call in self.helm_calls])

    def test_delete_reports_a_refused_pre_delete_hook_as_draining(self):
        self.seed_controller()
        self.helm_results["uninstall"] = (1, 'Error: pre-delete hooks failed: job "sandbox-check-drained" failed')
        with self.assertRaisesRegex(RuntimeError, "still draining"):
            self.run_release(self.event("delete"))


class PackageTests(unittest.TestCase):
    def test_committed_package_contains_only_the_current_installer(self):
        import zipfile

        with zipfile.ZipFile(Path(__file__).with_name("installer.zip")) as archive:
            self.assertEqual(archive.namelist(), ["installer.py"])
            self.assertEqual(archive.read("installer.py"), Path(__file__).with_name("installer.py").read_bytes())


class TokenTests(unittest.TestCase):
    def test_eks_token_is_a_presigned_sts_request_for_the_cluster(self):
        session = botocore.session.get_session()
        session.set_credentials("AKIDEXAMPLE", "secret")

        class Session:
            def client(self, name, region_name):
                return session.create_client(name, region_name=region_name)

            def get_credentials(self):
                return session.get_credentials()

            events = session.get_component("event_emitter")

        token = installer.eks_token("bt-test-sandbox", "us-east-1", session=Session())
        self.assertTrue(token.startswith("k8s-aws-v1."))
        encoded = token.removeprefix("k8s-aws-v1.")
        url = base64.urlsafe_b64decode(encoded + "=" * (-len(encoded) % 4)).decode()
        self.assertTrue(url.startswith("https://sts.us-east-1.amazonaws.com/?Action=GetCallerIdentity"))
        self.assertIn("x-k8s-aws-id", url)


if __name__ == "__main__":
    unittest.main()
