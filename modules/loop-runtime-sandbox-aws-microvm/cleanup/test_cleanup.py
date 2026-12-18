import importlib.util
import io
import unittest
import urllib.error
from pathlib import Path
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("microvm_cleanup", Path(__file__).with_name("cleanup.py"))
cleanup = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cleanup)

IMAGE = "arn:aws:lambda:us-east-1:111122223333:microvm-image:bt-loop-test"


def api_error(status):
    return cleanup.ApiError("GET", "/microvms", status, '{"message": "error"}')


class FakeApi:
    """MicroVMs move to TERMINATING when terminated and to TERMINATED on the next list."""

    def __init__(self, states, terminate_errors=None, conflicts=()):
        self.states = dict(states)
        self.terminate_errors = dict(terminate_errors or {})
        # MicrovmApi ignores a 409, so the first terminate leaves these unchanged.
        self.conflicts = set(conflicts)
        self.terminated = []
        self.images = []

    def list_microvms(self, image_arn):
        self.images.append(image_arn)
        items = [{"microvmId": id, "state": state} for id, state in self.states.items()]
        for id, state in self.states.items():
            if state == "TERMINATING":
                self.states[id] = "TERMINATED"
        return items

    def terminate_microvm(self, microvm_id):
        self.terminated.append(microvm_id)
        error = self.terminate_errors.pop(microvm_id, None)
        if error:
            raise error
        if microvm_id in self.conflicts:
            self.conflicts.remove(microvm_id)
            return
        self.states[microvm_id] = "TERMINATING"


class Context:
    def __init__(self, remaining_millis=900000):
        self.remaining_millis = remaining_millis

    def get_remaining_time_in_millis(self):
        return self.remaining_millis


def delete_event():
    return {"image_arn": IMAGE, "tf": {"action": "delete", "prev_input": {"image_arn": IMAGE}}}


class HandlerTest(unittest.TestCase):
    def test_create_and_update_do_not_touch_microvms(self):
        api = FakeApi({"vm-1": "RUNNING"})
        for event in ({"image_arn": IMAGE}, {"image_arn": IMAGE, "tf": {"action": "create"}}, {"image_arn": IMAGE, "tf": {"action": "update"}}):
            self.assertEqual(cleanup.handler(event, Context(), api=api), {"terminated": []})
        self.assertEqual(api.images, [])
        self.assertEqual(api.terminated, [])

    def test_delete_terminates_running_and_suspended_microvms_and_waits(self):
        api = FakeApi({"vm-1": "RUNNING", "vm-2": "SUSPENDED", "vm-3": "TERMINATED", "vm-4": "TERMINATING"})
        sleeps = []
        result = cleanup.handler(delete_event(), Context(), api=api, sleep=sleeps.append)
        self.assertEqual(api.terminated, ["vm-1", "vm-2"])
        self.assertEqual(result, {"terminated": ["vm-1", "vm-2", "vm-4"]})
        self.assertEqual(set(api.states.values()), {"TERMINATED"})
        self.assertEqual(set(api.images), {IMAGE})
        self.assertEqual(sleeps, [cleanup.POLL_SECONDS, cleanup.POLL_SECONDS])

    def test_delete_without_microvms_returns_immediately(self):
        api = FakeApi({})
        sleeps = []
        self.assertEqual(cleanup.handler(delete_event(), Context(), api=api, sleep=sleeps.append), {"terminated": []})
        self.assertEqual(sleeps, [])

    def test_delete_retries_a_microvm_that_is_changing_state(self):
        api = FakeApi({"vm-1": "SUSPENDING"}, conflicts={"vm-1"})
        cleanup.handler(delete_event(), Context(), api=api, sleep=lambda _: None)
        self.assertEqual(api.terminated, ["vm-1", "vm-1"])
        self.assertEqual(api.states, {"vm-1": "TERMINATED"})

    def test_delete_fails_when_terminate_is_denied(self):
        api = FakeApi({"vm-1": "RUNNING"}, terminate_errors={"vm-1": api_error(403)})
        with self.assertRaisesRegex(cleanup.ApiError, "HTTP 403"):
            cleanup.handler(delete_event(), Context(), api=api, sleep=lambda _: None)

    def test_delete_fails_before_the_lambda_timeout(self):
        api = FakeApi({"vm-1": "RUNNING"})
        api.terminate_microvm = lambda microvm_id: None
        with self.assertRaisesRegex(TimeoutError, "vm-1.*Run Terraform again"):
            cleanup.handler(delete_event(), Context(remaining_millis=cleanup.RESERVE_MILLIS), api=api, sleep=lambda _: None)


class MicrovmApiTest(unittest.TestCase):
    def api(self, responses):
        api = cleanup.MicrovmApi.__new__(cleanup.MicrovmApi)
        calls = []

        def call(method, path, query=None):
            calls.append((method, path, dict(query or {})))
            response = responses.pop(0)
            if isinstance(response, Exception):
                raise response
            return response

        api.call = call
        return api, calls

    def test_list_reads_every_page_for_the_image(self):
        api, calls = self.api([
            {"items": [{"microvmId": "vm-1", "state": "RUNNING"}], "nextToken": "page-2"},
            {"items": [{"microvmId": "vm-2", "state": "SUSPENDED"}]},
        ])
        self.assertEqual([m["microvmId"] for m in api.list_microvms(IMAGE)], ["vm-1", "vm-2"])
        self.assertEqual(calls, [
            ("GET", "/microvms", {"imageIdentifier": IMAGE, "maxResults": "50"}),
            ("GET", "/microvms", {"imageIdentifier": IMAGE, "maxResults": "50", "nextToken": "page-2"}),
        ])

    def test_list_of_a_missing_image_is_empty(self):
        api, _ = self.api([api_error(404)])
        self.assertEqual(api.list_microvms(IMAGE), [])

    def test_terminate_ignores_gone_and_conflict(self):
        api, calls = self.api([api_error(404), api_error(409), {}])
        api.terminate_microvm("vm-1")
        api.terminate_microvm("vm-1")
        api.terminate_microvm("vm/2")
        self.assertEqual([c[1] for c in calls], ["/microvms/vm-1", "/microvms/vm-1", "/microvms/vm%2F2"])

    def test_terminate_raises_other_errors(self):
        api, _ = self.api([api_error(500)])
        with self.assertRaises(cleanup.ApiError):
            api.terminate_microvm("vm-1")

    def test_call_signs_requests_for_the_lambda_service(self):
        import botocore.session
        session = botocore.session.get_session()
        session.set_credentials("AKIDEXAMPLE", "secret")

        class Session:
            region_name = "us-east-1"

            def client(self, name):
                return session.create_client(name, region_name="us-east-1")

            def get_credentials(self):
                return session.get_credentials()

        api = cleanup.MicrovmApi(Session())
        seen = {}

        class Response(io.BytesIO):
            def __enter__(self):
                return self

            def __exit__(self, *args):
                return False

        def urlopen(request, timeout):
            seen["url"], seen["method"], seen["headers"] = request.full_url, request.get_method(), dict(request.header_items())
            return Response(b'{"items": []}')

        with patch.object(cleanup.urllib.request, "urlopen", urlopen):
            self.assertEqual(api.call("GET", "/microvms", {"imageIdentifier": IMAGE}), {"items": []})
        self.assertEqual(seen["method"], "GET")
        self.assertEqual(seen["url"], "https://lambda.us-east-1.amazonaws.com/2025-09-09/microvms?imageIdentifier=arn%3Aaws%3Alambda%3Aus-east-1%3A111122223333%3Amicrovm-image%3Abt-loop-test")
        self.assertIn("/us-east-1/lambda/aws4_request", seen["headers"]["Authorization"])

    def test_call_reports_the_error_body(self):
        api = cleanup.MicrovmApi.__new__(cleanup.MicrovmApi)
        api.endpoint, api.region = "https://lambda.us-east-1.amazonaws.com", "us-east-1"

        class Credentials:
            def get_frozen_credentials(self):
                from botocore.credentials import ReadOnlyCredentials
                return ReadOnlyCredentials("AKIDEXAMPLE", "secret", None)

        class Session:
            def get_credentials(self):
                return Credentials()

        api.session = Session()

        def urlopen(request, timeout):
            raise urllib.error.HTTPError(request.full_url, 403, "Forbidden", {}, io.BytesIO(b'{"message": "not authorized to perform: lambda:ListMicrovms"}'))

        with patch.object(cleanup.urllib.request, "urlopen", urlopen):
            with self.assertRaisesRegex(cleanup.ApiError, "GET /microvms returned HTTP 403: .*lambda:ListMicrovms"):
                api.call("GET", "/microvms")


if __name__ == "__main__":
    unittest.main()
