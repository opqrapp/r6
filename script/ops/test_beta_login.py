"""Local-loopback smoke checks imported by test_ops.py."""
import base64
import hashlib
from http.client import HTTPConnection
import json
import unittest
from unittest.mock import patch
from urllib.parse import parse_qs, urlsplit

import httpx

import beta_login


class ExerciseLogin(unittest.TestCase):
    def test_browser_callback_and_disposal_on_failure(self):
        started = {}
        requests = []
        callbacks = []

        def handle(request):
            requests.append(request.url.path)
            if request.method == "DELETE":
                self.assertEqual(request.headers["Authorization"], "Bearer temporary-session")
                return httpx.Response(204)
            self.assertNotIn("Authorization", request.headers)
            body = json.loads(request.content)
            if request.url.path == "/v1/auth/google/start":
                started.update(body)
                return httpx.Response(200, json={"clientID": "test", "nonce": "nonce", "attemptID": "attempt"})
            self.assertEqual((body["attemptID"], body["code"]), ("attempt", "test-code"))
            digest = hashlib.sha256(body["verifier"].encode()).digest()
            self.assertEqual(base64.urlsafe_b64encode(digest).decode().rstrip("="), started["codeChallenge"])
            return httpx.Response(200, json={"sessionToken": "temporary-session"})

        def browser(url):
            params = parse_qs(urlsplit(url).query)
            self.assertEqual(params["code_challenge"], [started["codeChallenge"]])
            redirect = urlsplit(started["redirectURI"])
            self.assertEqual(redirect.hostname, "127.0.0.1")
            for state in ("wrong", params["state"][0]):
                connection = HTTPConnection("127.0.0.1", redirect.port, timeout=3)
                self.addCleanup(connection.close)
                connection.request("GET", redirect.path + "?code=test-code&state=" + state)
                callbacks.append(connection)
            return True

        with (patch.object(beta_login.webbrowser, "open", side_effect=browser),
              httpx.Client(transport=httpx.MockTransport(handle), base_url="https://r6-beta.exe.xyz") as client):
            client.headers["Authorization"] = "Bearer probe"
            with self.assertRaisesRegex(RuntimeError, "transfer"):
                with beta_login.exercise_session(client):
                    self.assertEqual([c.getresponse().status for c in callbacks], [400, 200])
                    raise RuntimeError("transfer")
            self.assertNotIn("Authorization", client.headers)
        self.assertEqual(requests, ["/v1/auth/google/start", "/v1/auth/google/finish", "/v1/session"])

    def test_cancel_never_redeems_a_code(self):
        def browser(url):
            params = parse_qs(urlsplit(url).query)
            endpoint = urlsplit(params["redirect_uri"][0])
            client = HTTPConnection("127.0.0.1", endpoint.port, timeout=3)
            self.addCleanup(client.close)
            client.request("GET", endpoint.path + "?error=access_denied&state=" + params["state"][0])
            return True

        def handle(request):
            self.assertEqual(request.url.path, "/v1/auth/google/start")
            return httpx.Response(200, json={"clientID": "test", "nonce": "nonce", "attemptID": "attempt"})

        with (patch.object(beta_login.webbrowser, "open", side_effect=browser),
              httpx.Client(transport=httpx.MockTransport(handle), base_url="https://r6-beta.exe.xyz") as client,
              self.assertRaisesRegex(SystemExit, "취소"),
              beta_login.exercise_session(client)):
            self.fail("cancelled login started the exercise")
