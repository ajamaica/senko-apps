import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path


class BundleSigningTests(unittest.TestCase):
    def test_signature_and_certificate_checks(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            key = root / "test.jks"
            env = dict(os.environ, TEST_SIGNING_PASSWORD="test-only-password")

            def run(*args):
                return subprocess.run(
                    args, env=env, capture_output=True, text=True, check=True
                )

            run(
                "keytool",
                "-genkeypair",
                "-keystore",
                str(key),
                "-alias",
                "test",
                "-keyalg",
                "RSA",
                "-keysize",
                "2048",
                "-validity",
                "365",
                "-dname",
                "CN=Signing Test",
                "-storepass:env",
                "TEST_SIGNING_PASSWORD",
            )
            certificate = run(
                "keytool",
                "-J-Duser.language=en",
                "-list",
                "-v",
                "-keystore",
                str(key),
                "-storepass:env",
                "TEST_SIGNING_PASSWORD",
            )
            env["SENKO_UPLOAD_CERT_SHA256"] = re.search(
                r"SHA256: ([0-9A-F:]+)", certificate.stdout
            )[1]
            unsigned = root / "unsigned.aab"
            with zipfile.ZipFile(unsigned, "w") as archive:
                archive.writestr("base/payload.txt", "test data")
            verifier = Path(__file__).with_name("verify_signed_bundle.py")

            def verify(path):
                return subprocess.run(
                    [sys.executable, str(verifier), str(path)],
                    env=env,
                    capture_output=True,
                    text=True,
                    check=False,
                )

            self.assertNotEqual(verify(unsigned).returncode, 0)
            signed = root / "signed.aab"
            run(
                "jarsigner",
                "-keystore",
                str(key),
                "-storepass:env",
                "TEST_SIGNING_PASSWORD",
                "-signedjar",
                str(signed),
                str(unsigned),
                "test",
            )
            self.assertEqual(verify(signed).returncode, 0)
            correct = env["SENKO_UPLOAD_CERT_SHA256"]
            env["SENKO_UPLOAD_CERT_SHA256"] = "00" * 32
            self.assertIn("unexpected certificate", verify(signed).stderr)
            env["SENKO_UPLOAD_CERT_SHA256"] = correct
            tampered = root / "tampered.aab"
            shutil.copyfile(signed, tampered)
            with zipfile.ZipFile(tampered, "a") as archive:
                archive.writestr("base/extra.txt", "unsigned payload")
            self.assertNotEqual(verify(tampered).returncode, 0)


if __name__ == "__main__":
    unittest.main()
