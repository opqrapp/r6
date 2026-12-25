"""Exercise the credential boundary without touching the user's keychain."""
import base64
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "script/desktop"))
import apple_credentials as apple


class AppleCredentials(unittest.TestCase):
    def setUp(self):
        self.temp = Path(self.enterContext(tempfile.TemporaryDirectory(prefix="credentials test ")))
        self.team = "A123456789"
        self.env = {
            "RUNNER_TEMP": str(self.temp),
            "APPLE_TEAM_ID": self.team,
            "APPLE_CERTIFICATE_PASSWORD": "test-only",
            "APPLE_API_KEY_P8_BASE64": base64.b64encode(b"-----BEGIN PRIVATE KEY-----\nfixture").decode(),
            "APPLE_APPLICATION_P12_BASE64": base64.b64encode(b"application").decode(),
            "APPLE_INSTALLER_P12_BASE64": base64.b64encode(b"installer").decode(),
        }
        self.enterContext(patch.dict(os.environ, self.env, clear=True))
        self.chain = None
        self.calls = []
        self.enterContext(patch.object(apple, "security", self.security))
        self.enterContext(patch.object(apple, "protected_command", self.setup_keychain))

    def setup_keychain(self, command, *args):
        self.calls.append(command)
        if command == "create-keychain":
            self.chain = args[-1]
            self.chain.touch()
        if command == "import":
            self.assertEqual(args[0].read_bytes(), args[0].stem.lower().encode())

    def security(self, command, *args):
        self.calls.append(command)
        if command == "find-identity":
            return "\n".join(f'1) ABC "Developer ID {kind}: Test ({self.team})"'
                             for kind in ("Installer", "Application"))
        if command == "delete-keychain":
            self.assertEqual(args[0], self.chain)
            self.chain.unlink()
        return '"/unrelated/login.keychain-db"'

    def test_cleanup_even_if_signing_fails(self):
        with self.assertRaisesRegex(RuntimeError, "signing"):
            with apple.signing_environment() as env:
                for key in self.env:
                    if key.endswith(("BASE64", "PASSWORD")):
                        self.assertNotIn(key, env)
                self.assertTrue(Path(env["APPLE_API_KEY_FILE"]).is_file())
                self.assertFalse(list(self.chain.parent.glob("*.p12")))
                self.assertEqual(self.calls.count("import"), 2)
                raise RuntimeError("signing")
        self.assertEqual(self.calls[-1], "delete-keychain")
        self.assertEqual(list(self.temp.iterdir()), [])

    def test_wrong_team_cleans_up_before_signing(self):
        os.environ["APPLE_TEAM_ID"] = "OTHER12345"
        with self.assertRaises(SystemExit):
            with apple.signing_environment():
                self.fail("unexpected handoff to signer")
        self.assertEqual(self.calls[-1], "delete-keychain")
        self.assertEqual(list(self.temp.iterdir()), [])

    def test_no_ambiguous_identity(self):
        name = f'"Developer ID Application: Test ({self.team})"'
        with self.assertRaises(SystemExit):
            apple.identity(name + "\n" + name, "Application", self.team)
