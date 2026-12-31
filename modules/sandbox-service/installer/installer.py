"""Install Sandbox Service on the private EKS cluster.

Terraform invokes these handlers directly through aws_lambda_invocation with
lifecycle_scope = "CRUD". Private keys stay in Secrets Manager and the cluster;
handler results contain only ARNs and a certificate revision.
"""
import base64
import datetime
import hashlib
import io
import json
import os
import re
import ssl
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.error
import urllib.request
import zipfile
from pathlib import Path

import boto3
from botocore.exceptions import ClientError
from botocore.signers import RequestSigner

TLS_SECRET_FIELDS = ("cert", "key", "ca_cert")
WORKER_STATEFULSET = "sandbox-service"
RELEASE_NAME = "sandbox-service"


def action(event):
    return event.get("tf", {}).get("action", "create")


def download(url, sha256, timeout=60):
    if not re.fullmatch(r"[0-9a-f]{64}", sha256 or ""):
        raise RuntimeError(f"Missing SHA-256 pin for {url}")
    with urllib.request.urlopen(url, timeout=timeout) as response:
        data = response.read()
    if hashlib.sha256(data).hexdigest() != sha256:
        raise RuntimeError(f"Checksum mismatch for {url}")
    return data


def private_file(path, value):
    path.write_text(value)
    path.chmod(0o600)
    return str(path)


class Secrets:
    def __init__(self, client=None):
        self.client = client or boto3.client("secretsmanager")

    def read(self, arn, version_id=None):
        args = {"SecretId": arn}
        if version_id:
            args["VersionId"] = version_id
        try:
            return self.client.get_secret_value(**args)["SecretString"]
        except ClientError as error:
            # A secret container without a value reports ResourceNotFoundException.
            if error.response["Error"]["Code"] == "ResourceNotFoundException":
                return None
            raise

    def write(self, arn, value):
        self.client.put_secret_value(SecretId=arn, SecretString=value)


# TLS -------------------------------------------------------------------------


def load_crypto(wheels, directory):
    """Load pinned cryptography wheels; the Lambda runtime has no openssl."""
    for wheel in wheels:
        with zipfile.ZipFile(io.BytesIO(download(wheel["url"], wheel["sha256"]))) as archive:
            archive.extractall(directory)
    sys.path.insert(0, str(directory))


def _pem(cert, key):
    from cryptography.hazmat.primitives import serialization

    return {
        "cert": cert.public_bytes(serialization.Encoding.PEM).decode(),
        "key": key.private_bytes(
            serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()
        ).decode(),
    }


def _certificate(subject, issuer, issuer_key, public_key, extensions):
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes

    now = datetime.datetime.now(datetime.timezone.utc)
    builder = (
        x509.CertificateBuilder()
        .subject_name(subject)
        .issuer_name(issuer)
        .public_key(public_key)
        .serial_number(x509.random_serial_number())
        .not_valid_before(now - datetime.timedelta(minutes=5))
        .not_valid_after(now + datetime.timedelta(days=3650))
    )
    for extension, critical in extensions:
        builder = builder.add_extension(extension, critical=critical)
    return builder.sign(issuer_key, hashes.SHA256())


def _name(common_name):
    from cryptography import x509
    from cryptography.x509.oid import NameOID

    return x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, common_name)])


def _key_usage(**enabled):
    from cryptography import x509

    fields = ("digital_signature", "content_commitment", "key_encipherment", "data_encipherment",
              "key_agreement", "key_cert_sign", "crl_sign", "encipher_only", "decipher_only")
    return x509.KeyUsage(**{field: enabled.get(field, False) for field in fields})


def create_ca(name):
    from cryptography import x509
    from cryptography.hazmat.primitives.asymmetric import ec

    key = ec.generate_private_key(ec.SECP256R1())
    subject = _name(name)
    cert = _certificate(subject, subject, key, key.public_key(), [
        (x509.BasicConstraints(ca=True, path_length=None), True),
        (_key_usage(key_cert_sign=True, crl_sign=True), True),
    ])
    return _pem(cert, key)


def create_identity(ca, name, hostname=None):
    from cryptography import x509
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric import ec
    from cryptography.x509.oid import ExtendedKeyUsageOID

    ca_key = serialization.load_pem_private_key(ca["key"].encode(), password=None)
    ca_cert = x509.load_pem_x509_certificate(ca["cert"].encode())
    key = ec.generate_private_key(ec.SECP256R1())
    extensions = [
        (x509.BasicConstraints(ca=False, path_length=None), True),
        (_key_usage(digital_signature=True), True),
    ]
    if hostname:
        extensions += [
            (x509.ExtendedKeyUsage([ExtendedKeyUsageOID.SERVER_AUTH]), False),
            (x509.SubjectAlternativeName([x509.DNSName(hostname)]), False),
        ]
    else:
        extensions.append((x509.ExtendedKeyUsage([ExtendedKeyUsageOID.CLIENT_AUTH]), False))
    cert = _certificate(_name(name), ca_cert.subject, ca_key, key.public_key(), extensions)
    return _pem(cert, key)


def tls_bundles(secrets, config):
    """Create persistent CAs once, then reuse valid bundles. Matches the GKE installer."""
    names = config["secrets"]
    seed_value = secrets.read(names["seed"])
    if seed_value is None:
        seed = {kind: create_ca("sandbox-" + kind + "-ca") for kind in ("server", "client")}
        # Reserved concurrency of one prevents two first-time writers.
        secrets.write(names["seed"], json.dumps(seed))
    else:
        seed = json.loads(seed_value)
    bundles = {}
    for kind, peer in (("server", "client"), ("client", "server")):
        existing = secrets.read(names[kind])
        if existing is not None:
            bundle = json.loads(existing)
            if not all(isinstance(bundle.get(field), str) and bundle[field] for field in TLS_SECRET_FIELDS):
                raise RuntimeError("Stored TLS bundle is invalid; refusing to replace it")
            if bundle["ca_cert"] != seed[peer]["cert"]:
                raise RuntimeError("Stored TLS trust roots differ; refusing to rotate them")
            if kind == "client" or bundle.get("hostname") == config["hostname"]:
                bundles[kind] = bundle
                continue
        bundle = create_identity(seed[kind], "sandbox-" + kind, config["hostname"] if kind == "server" else None)
        bundle["ca_cert"] = seed[peer]["cert"]
        if kind == "server":
            bundle["hostname"] = config["hostname"]
        secrets.write(names[kind], json.dumps(bundle))
        bundles[kind] = bundle
    return bundles


def tls_revision(bundles):
    return hashlib.sha256((bundles["server"]["cert"] + bundles["client"]["cert"]).encode()).hexdigest()


def tls_handler(event, context, secrets=None):
    if action(event) == "delete":
        # Terraform deletes the secret containers; nothing else to remove.
        return {}
    if not re.fullmatch(r"[a-zA-Z0-9.-]+", event["hostname"]):
        raise RuntimeError("Invalid worker hostname")
    os.umask(0o077)
    with tempfile.TemporaryDirectory() as path:
        if event.get("crypto_wheels"):
            load_crypto(event["crypto_wheels"], Path(path))
        bundles = tls_bundles(secrets or Secrets(), event)
    return {
        "server_tls_secret_arn": event["secrets"]["server"],
        "client_tls_secret_arn": event["secrets"]["client"],
        "tls_revision": tls_revision(bundles),
    }


# Release ---------------------------------------------------------------------


def eks_token(cluster_name, region, session=None):
    """Presigned STS GetCallerIdentity, the token format aws-iam-authenticator accepts."""
    session = session or boto3.session.Session()
    sts = session.client("sts", region_name=region)
    signer = RequestSigner(sts.meta.service_model.service_id, region, "sts", "v4", session.get_credentials(), session.events)
    url = signer.generate_presigned_url(
        {
            "method": "GET",
            "url": f"https://sts.{region}.amazonaws.com/?Action=GetCallerIdentity&Version=2011-06-15",
            "body": {},
            "headers": {"x-k8s-aws-id": cluster_name},
            "context": {},
        },
        region_name=region,
        expires_in=60,
        operation_name="",
    )
    return "k8s-aws-v1." + base64.urlsafe_b64encode(url.encode()).decode().rstrip("=")


class Kube:
    def __init__(self, endpoint, ca_file, token_source):
        self.endpoint = endpoint
        self.context = ssl.create_default_context(cafile=ca_file)
        self.token_source = token_source

    def request(self, path, method="GET", body=None, missing=False):
        deadline = time.monotonic() + 120
        while True:
            request = urllib.request.Request(
                self.endpoint + path,
                data=None if body is None else json.dumps(body).encode(),
                method=method,
                headers={"Authorization": "Bearer " + self.token_source(), "Content-Type": "application/json"},
            )
            try:
                with urllib.request.urlopen(request, timeout=30, context=self.context) as response:
                    return json.load(response)
            except urllib.error.HTTPError as error:
                if error.code == 404 and missing:
                    return None
                # 401 and 403 cover access-entry propagation on a new cluster.
                if error.code not in (401, 403, 429, 500, 502, 503, 504) or time.monotonic() >= deadline:
                    raise RuntimeError(f"Kubernetes API request failed ({error.code} {method} {path})") from None
                time.sleep(5)


def kube_upsert(kube, namespace, name, data):
    path = f"/api/v1/namespaces/{namespace}/secrets/{name}"
    previous = kube.request(path, missing=True)
    metadata = {"name": name, "namespace": namespace}
    if previous:
        for field in ("resourceVersion", "annotations", "labels", "ownerReferences"):
            if field in previous["metadata"]:
                metadata[field] = previous["metadata"][field]
    body = {"apiVersion": "v1", "kind": "Secret", "metadata": metadata, "type": "Opaque",
            "data": {key: base64.b64encode(value.encode()).decode() for key, value in data.items()}}
    if previous:
        kube.request(path, "PUT", body)
    else:
        kube.request(f"/api/v1/namespaces/{namespace}/secrets", "POST", body)


def worker_statefulset_path(namespace):
    return f"/apis/apps/v1/namespaces/{namespace}/statefulsets/{WORKER_STATEFULSET}"


def worker_rollout_observation(kube, namespace):
    path = f"/api/v1/namespaces/{namespace}/configmaps/sandbox-rollout"
    return (kube.request(path, missing=True) or {}).get("data", {})


def rollout_matches_workload(observation, workload):
    revision = workload.get("status", {}).get("updateRevision")
    return (bool(revision)
            and observation.get("workload_uid") == workload["metadata"]["uid"]
            and observation.get("revision") == revision
            and observation.get("replicas") == str(workload["spec"]["replicas"]))


def can_upgrade_async(kube, namespace, node_group):
    workload = kube.request(worker_statefulset_path(namespace), missing=True)
    if workload is None:
        return False
    # A retry can see the new selector while workers still run on the old group.
    selector = workload["spec"]["template"]["spec"].get("nodeSelector", {})
    status = workload.get("status", {})
    return (selector.get("eks.amazonaws.com/nodegroup") == node_group
            and status.get("observedGeneration", 0) >= workload["metadata"]["generation"]
            and rollout_matches_workload(worker_rollout_observation(kube, namespace), workload))


def wait_for_workers(kube, namespace, replicas, deadline, require_rollout=False):
    # Helm skips readiness for OnDelete StatefulSets; the worker controller owns replacement.
    configuration_revision = None
    if require_rollout:
        deployment = kube.request(controller_deployment_path(namespace))
        args = worker_controller_container(deployment).get("args", [])
        configuration_revision = next((arg.partition("=")[2] for arg in args
                                       if arg.startswith("--configuration-revision=")), None)
        if not configuration_revision:
            raise RuntimeError("Sandbox Service worker controller has no configuration revision")
    while True:
        workload = kube.request(worker_statefulset_path(namespace))
        status, desired = workload.get("status", {}), workload["spec"]["replicas"]
        capacity_ready = desired == 0 if replicas == 0 else desired >= replicas
        if (status.get("observedGeneration", 0) >= workload["metadata"]["generation"]
                and capacity_ready
                and all(status.get(field, 0) == desired for field in ("replicas", "updatedReplicas", "readyReplicas"))):
            if configuration_revision is None:
                return
            observation = worker_rollout_observation(kube, namespace)
            if (observation.get("configuration_revision") == configuration_revision
                    and rollout_matches_workload(observation, workload)):
                return
        if time.monotonic() >= deadline:
            raise TimeoutError("Worker replicas did not become ready")
        time.sleep(5)


def helm_binary(config, directory):
    archive = download(config["helm"]["url"], config["helm"]["sha256"])
    with tarfile.open(fileobj=io.BytesIO(archive), mode="r:gz") as tar:
        helm = directory / "helm"
        helm.write_bytes(tar.extractfile("linux-amd64/helm").read())
        helm.chmod(0o700)
    return helm


def helm(binary, kubeconfig, *args):
    result = subprocess.run([str(binary), *args], env={**os.environ, "KUBECONFIG": kubeconfig, "HOME": str(Path(kubeconfig).parent)},
                            capture_output=True, text=True, check=False)
    return result


def worker_revision(config):
    """Token for the chart's tlsRevision value, which annotates the worker pod template.

    Workers read the license into an environment variable at startup, so a
    license-only rotation must change the pod template. The worker controller
    then drains and replaces workers, as it does for TLS and image changes.
    Unchanged inputs give the same token, so re-runs do not roll workers.
    """
    parts = [config["tls_revision"], config.get("license_key_secret_version") or ""]
    return hashlib.sha256(json.dumps(parts).encode()).hexdigest()


def release_values(config):
    values = dict(config["helm_values"])
    values["tlsRevision"] = worker_revision(config)
    return values


ROLLOUT_ERROR = (
    "Sandbox Service workers are not ready yet. Run the apply again to resume waiting."
)

DRAINING_ERROR = (
    "Sandbox Service workers are still draining active sandboxes. Terraform has not deleted the "
    "cluster. Retry the apply once the sandbox-rollout ConfigMap in the {namespace} namespace "
    "reports the drain complete."
)


CONTROLLER_DEPLOYMENT = "sandbox-worker-controller"
CONTROLLER_CONTAINER = "worker-controller"


def controller_deployment_path(namespace):
    return f"/apis/apps/v1/namespaces/{namespace}/deployments/{CONTROLLER_DEPLOYMENT}"


def worker_controller_container(deployment):
    containers = [c for c in deployment["spec"]["template"]["spec"]["containers"] if c["name"] == CONTROLLER_CONTAINER]
    if len(containers) != 1:
        raise RuntimeError("Sandbox Service worker controller container not found")
    return containers[0]


def request_drain(kube, namespace):
    """Set the worker controller's target to zero; it drains workers before removing them.

    Patching the controller avoids downloading the chart during teardown, when
    the S3 endpoint may no longer allow it. The configuration revision stays the
    same, so the chart's pre-delete drain check compares the same revision.
    """
    path = controller_deployment_path(namespace)
    deployment = kube.request(path, missing=True)
    if deployment is None:
        return False
    container = worker_controller_container(deployment)
    args = container.get("args", [])
    if "--replicas=0" in args:
        return True
    if not any(arg.startswith("--replicas=") for arg in args):
        raise RuntimeError("Sandbox Service worker controller has no replica argument")
    container["args"] = ["--replicas=0" if arg.startswith("--replicas=") else arg for arg in args]
    kube.request(path, "PUT", deployment)
    return True


def uninstall(event, kube, binary, kubeconfig):
    """Request a drain, then uninstall. The chart's pre-delete hook refuses while workers are busy."""
    namespace = event["namespace"]
    status = helm(binary, kubeconfig(), "status", RELEASE_NAME, "--namespace", namespace)
    if status.returncode:
        # Only a confirmed missing release is safe to skip; anything else may
        # be a transient API or authentication failure.
        if "release: not found" in status.stderr:
            print("Sandbox Service is not installed", flush=True)
            return {}
        raise RuntimeError(f"Sandbox Service status check failed (exit {status.returncode}): {status.stderr[-2000:]}")
    deadline = time.monotonic() + event["helm_timeout_seconds"]
    print("Requesting a worker drain", flush=True)
    if request_drain(kube, namespace):
        try:
            wait_for_workers(kube, namespace, 0, deadline)
        except TimeoutError:
            raise RuntimeError(DRAINING_ERROR.format(namespace=namespace)) from None
    print("Uninstalling Sandbox Service", flush=True)
    result = helm(binary, kubeconfig(), "uninstall", RELEASE_NAME, "--namespace", namespace,
                  "--wait", "--timeout", f"{max(60, int(deadline - time.monotonic()))}s")
    if result.returncode:
        if "check-drained" in result.stderr or "pre-delete" in result.stderr:
            raise RuntimeError(DRAINING_ERROR.format(namespace=namespace))
        raise RuntimeError(f"Sandbox Service uninstall failed (exit {result.returncode}): {result.stderr[-2000:]}")
    return {}


def suspend_az_rebalance(autoscaling, group):
    # EKS drains a node before AZ rebalancing terminates it, but the worker
    # PodDisruptionBudget refuses the eviction and the instance goes anyway.
    print(f"Suspending AZ rebalancing on {group}", flush=True)
    autoscaling.suspend_processes(AutoScalingGroupName=group, ScalingProcesses=["AZRebalance"])


def release_handler(event, context, secrets=None, eks=None, token_source=None, autoscaling=None):
    os.umask(0o077)
    region = os.environ.get("AWS_REGION", "")
    eks = eks or boto3.client("eks")
    cluster = eks.describe_cluster(name=event["cluster_name"])["cluster"]
    namespace = event["namespace"]
    token_source = token_source or (lambda: eks_token(event["cluster_name"], region))
    with tempfile.TemporaryDirectory() as path:
        directory = Path(path)
        ca_file = private_file(directory / "cluster-ca.pem", base64.b64decode(cluster["certificateAuthority"]["data"]).decode())
        kube = Kube(cluster["endpoint"], ca_file, token_source)
        binary = helm_binary(event, directory)

        def kubeconfig():
            return private_file(directory / "kubeconfig.json", json.dumps({
                "apiVersion": "v1", "kind": "Config", "current-context": "sandbox",
                "clusters": [{"name": "sandbox", "cluster": {"server": cluster["endpoint"], "certificate-authority": ca_file}}],
                "users": [{"name": "installer", "user": {"token": token_source()}}],
                "contexts": [{"name": "sandbox", "context": {"cluster": "sandbox", "user": "installer", "namespace": namespace}}],
            }))

        release_action = action(event)
        if release_action == "delete":
            return uninstall(event, kube, binary, kubeconfig)

        suspend_az_rebalance(autoscaling or boto3.client("autoscaling"), event["worker_autoscaling_group"])
        secrets = secrets or Secrets()
        print("Configuring namespace and credentials", flush=True)
        # This also waits for the installer's access entry to propagate.
        if kube.request(f"/api/v1/namespaces/{namespace}", missing=True) is None:
            kube.request("/api/v1/namespaces", "POST", {"apiVersion": "v1", "kind": "Namespace", "metadata": {"name": namespace}})
        server = json.loads(secrets.read(event["server_tls_secret_arn"]))
        client = json.loads(secrets.read(event["client_tls_secret_arn"]))
        kube_upsert(kube, namespace, "sandbox-client-tls", {"client.pem": client["cert"], "client.key": client["key"], "server-ca.pem": client["ca_cert"]})
        kube_upsert(kube, namespace, "sandbox-tls", {"cert.pem": server["cert"], "key.pem": server["key"], "ca_cert.pem": server["ca_cert"]})
        license_key = secrets.read(event["license_key_secret_arn"], event.get("license_key_secret_version"))
        if license_key is None:
            raise RuntimeError("Brainstore license secret has no value")
        kube_upsert(kube, namespace, "sandbox-telemetry", {"license-key": license_key})

        values = private_file(directory / "values.json", json.dumps(release_values(event)))
        wait_for_readiness = release_action != "update" or not can_upgrade_async(kube, namespace, event["node_group_name"])
        readiness_args = ["--wait", "--atomic"] if wait_for_readiness else []
        print("Applying Sandbox Service chart", flush=True)
        deadline = time.monotonic() + event["helm_timeout_seconds"]
        result = helm(binary, kubeconfig(), "upgrade", "--install", RELEASE_NAME, event["chart"], "--version", event["chart_version"], "--namespace", namespace,
                      "--values", values, *readiness_args, "--timeout", f"{event['helm_timeout_seconds']}s", "--history-max", "5")
        if result.returncode:
            raise RuntimeError(f"Sandbox Service install failed (exit {result.returncode}): {result.stderr[-2000:]}")
        if wait_for_readiness:
            try:
                wait_for_workers(kube, namespace, event["helm_values"].get("replicas", 1), deadline, require_rollout=True)
            except TimeoutError:
                raise RuntimeError(ROLLOUT_ERROR) from None
        print("Sandbox Service chart applied; TLS retained in Secrets Manager", flush=True)
    return {"release": RELEASE_NAME, "namespace": namespace}
