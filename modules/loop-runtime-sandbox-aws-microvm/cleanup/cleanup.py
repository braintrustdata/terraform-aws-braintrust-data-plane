"""Terminate Loop runtime MicroVMs before Terraform deletes their image.

Terraform invokes this handler through aws_lambda_invocation with
lifecycle_scope = "CRUD". Create and update do nothing. Delete terminates every
MicroVM that runs the image and waits until all of them have terminated. A
running or suspended MicroVM blocks deletion of its image.
"""
import json
import time
import urllib.error
import urllib.parse
import urllib.request

import boto3
from botocore.auth import SigV4Auth
from botocore.awsrequest import AWSRequest

API_VERSION = "2025-09-09"
POLL_SECONDS = 10
# Stop with time to report the error before the Lambda timeout.
RESERVE_MILLIS = 30000


class ApiError(Exception):
    def __init__(self, method, path, status, body):
        super().__init__(f"{method} {path} returned HTTP {status}: {body[:500]}")
        self.status = status


def action(event):
    return event.get("tf", {}).get("action", "create")


class MicrovmApi:
    """Signs Lambda MicroVM REST calls. The Lambda Python runtime's boto3 has
    no lambda-microvms client yet."""

    def __init__(self, session=None):
        self.session = session or boto3.Session()
        self.region = self.session.region_name
        self.endpoint = self.session.client("lambda").meta.endpoint_url

    def call(self, method, path, query=None):
        url = f"{self.endpoint}/{API_VERSION}{path}"
        if query:
            url += "?" + urllib.parse.urlencode(query)
        request = AWSRequest(method=method, url=url)
        credentials = self.session.get_credentials().get_frozen_credentials()
        SigV4Auth(credentials, "lambda", self.region).add_auth(request)
        signed = urllib.request.Request(url, method=method, headers=dict(request.headers))
        try:
            with urllib.request.urlopen(signed, timeout=30) as response:
                body = response.read()
        except urllib.error.HTTPError as error:
            raise ApiError(method, path, error.code, error.read().decode(errors="replace")) from None
        return json.loads(body) if body else {}

    def list_microvms(self, image_arn):
        """Return every MicroVM of the image, or none if the image is gone."""
        microvms = []
        query = {"imageIdentifier": image_arn, "maxResults": "50"}
        while True:
            try:
                page = self.call("GET", "/microvms", query)
            except ApiError as error:
                if error.status == 404:
                    return []
                raise
            microvms += page["items"]
            if not page.get("nextToken"):
                return microvms
            query["nextToken"] = page["nextToken"]

    def terminate_microvm(self, microvm_id):
        try:
            self.call("DELETE", "/microvms/" + urllib.parse.quote(microvm_id, safe=""))
        except ApiError as error:
            # 404: already gone. 409: changing state; the next pass retries.
            if error.status not in (404, 409):
                raise


def terminate_image_microvms(api, image_arn, context, sleep=time.sleep):
    terminated = set()
    while True:
        remaining = [m for m in api.list_microvms(image_arn) if m["state"] != "TERMINATED"]
        if not remaining:
            print(f"No MicroVMs remain for {image_arn}", flush=True)
            return sorted(terminated)
        for microvm in remaining:
            if microvm["state"] != "TERMINATING":
                print(f"Terminating MicroVM {microvm['microvmId']} ({microvm['state']})", flush=True)
                api.terminate_microvm(microvm["microvmId"])
            terminated.add(microvm["microvmId"])
        if context.get_remaining_time_in_millis() < RESERVE_MILLIS + POLL_SECONDS * 1000:
            ids = ", ".join(m["microvmId"] for m in remaining)
            raise TimeoutError(f"MicroVMs of {image_arn} did not terminate in time: {ids}. Run Terraform again to retry.")
        sleep(POLL_SECONDS)


def handler(event, context, api=None, sleep=time.sleep):
    if action(event) != "delete":
        return {"terminated": []}
    api = api or MicrovmApi()
    return {"terminated": terminate_image_microvms(api, event["image_arn"], context, sleep)}
