import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from validate_release import (
    validate_api_base_url,
    validate_api_origins,
    validate_version,
)


class ReleaseValidationTests(unittest.TestCase):
    def test_apk_verifier_output_and_security_cases(self):
        script = Path(__file__).with_name("test_verify_apk.sh").resolve()
        result = subprocess.run(["bash", str(script)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_matching_tag(self):
        self.assertEqual(validate_version("v1.2.3+42", "name: belog\nversion: 1.2.3+42\n"), ("1.2.3", "42"))

    def test_invalid_or_mismatched_versions(self):
        for tag in ("v1.2.3", "v01.2.3+42", "v1.2.3+0", "v1.2.3+2100000001", "v1.2.4+42", "v1.2.3+42\n"):
            with self.subTest(tag=tag), self.assertRaises(ValueError):
                validate_version(tag, "version: 1.2.3+42\n")

    def test_real_https_url_required(self):
        validate_api_base_url("https://api.example-real.com")
        for url in ("https://example.invalid", "http://api.example-real.com", "https://localhost", "https://user:pass@host.example", "https://site.test", "https://127.0.0.1", "https://example.com", ""):
            with self.subTest(url=url), self.assertRaises(ValueError):
                validate_api_base_url(url)

    def test_the_runtime_switch_allowlist_is_checked_like_an_origin(self):
        self.assertEqual(
            validate_api_origins(
                "https://api.example-real.com,https://api-staging.example-real.com",
                "https://api.example-real.com",
            ),
            ["https://api.example-real.com", "https://api-staging.example-real.com"],
        )
        # An absent list means one origin, which is always valid.
        self.assertEqual(validate_api_origins("", "https://api.example-real.com"), [])
        for value in (
            "https://api.example-real.com,http://api.example-real.com",
            "https://api.example-real.com,not-a-url",
            "https://api.example-real.com,https://example.invalid",
        ):
            with self.subTest(value=value), self.assertRaises(ValueError):
                validate_api_origins(value, "https://api.example-real.com")
        # The launch's own origin has to be among them.
        with self.assertRaises(ValueError):
            validate_api_origins(
                "https://api-staging.example-real.com",
                "https://api.example-real.com",
            )

    def test_main_fails_closed_and_writes_private_fixture(self):
        script = Path(__file__).with_name("validate_release.py").resolve()
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "pubspec.yaml").write_text("version: 1.2.3+42\n")
            env = {
                "GITHUB_REF_NAME": "v1.2.3+42",
                "GITHUB_OUTPUT": str(root / "output"),
                "RUNNER_TEMP": str(root),
                "ANDROID_APPLICATION_ID_APPROVED": "com.nodeman24.nowave",
                "ANDROID_RELEASE_CERT_SHA256": "a" * 64,
                "ANDROID_KEYSTORE_BASE64": "test-only-keystore",
                "ANDROID_KEYSTORE_PASSWORD": "test-only-store-password",
                "ANDROID_KEY_ALIAS": "test-only-alias",
                "ANDROID_KEY_PASSWORD": "test-only-key-password",
                "API_BASE_URL": "https://api.example-real.com",
            }
            for missing in ("ANDROID_KEYSTORE_BASE64", "ANDROID_KEY_PASSWORD", "ANDROID_APPLICATION_ID_APPROVED", "ANDROID_RELEASE_CERT_SHA256", "API_BASE_URL"):
                result = subprocess.run([sys.executable, str(script)], cwd=root, env={**env, missing: ""}, capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0, missing)
                self.assertNotIn("test-only", result.stderr)
                self.assertFalse((root / "belog-release-env.json").exists())
            result = subprocess.run([sys.executable, str(script)], cwd=root, env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            config = root / "belog-release-env.json"
            self.assertEqual(config.stat().st_mode & 0o777, 0o600)
            self.assertEqual(json.loads(config.read_text())["API_BASE_URL"], env["API_BASE_URL"])
            self.assertIn("build_number=42", (root / "output").read_text())

    def test_the_release_fixture_carries_the_switch_allowlist(self):
        script = Path(__file__).with_name("validate_release.py").resolve()
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "pubspec.yaml").write_text("version: 1.2.3+42\n")
            env = {
                "GITHUB_REF_NAME": "v1.2.3+42",
                "GITHUB_OUTPUT": str(root / "output"),
                "RUNNER_TEMP": str(root),
                "ANDROID_APPLICATION_ID_APPROVED": "com.nodeman24.nowave",
                "ANDROID_RELEASE_CERT_SHA256": "a" * 64,
                "ANDROID_KEYSTORE_BASE64": "test-only-keystore",
                "ANDROID_KEYSTORE_PASSWORD": "test-only-store-password",
                "ANDROID_KEY_ALIAS": "test-only-alias",
                "ANDROID_KEY_PASSWORD": "test-only-key-password",
                "API_BASE_URL": "https://api.example-real.com",
                "API_ORIGINS": "https://api.example-real.com,https://api-staging.example-real.com",
            }
            result = subprocess.run([sys.executable, str(script)], cwd=root, env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            written = json.loads((root / "belog-release-env.json").read_text())
            self.assertEqual(
                written["API_ORIGINS"],
                "https://api.example-real.com,https://api-staging.example-real.com",
            )
            # An allowlist that does not name the launch's own origin is a
            # configuration mistake, and the release must not be built.
            bad = subprocess.run(
                [sys.executable, str(script)],
                cwd=root,
                env={**env, "API_ORIGINS": "https://api-staging.example-real.com"},
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(bad.returncode, 0)


if __name__ == "__main__":
    unittest.main()
