import unittest

from vintanium_release import (
    SECRET_NAMES,
    normalize_fingerprint,
    parse_version,
    require_secrets,
    require_unused_tag,
    verify_certificate,
)


class ReleaseValidationTests(unittest.TestCase):
    def test_version_and_android_code(self):
        self.assertEqual(
            parse_version("name: obtainium\nversion: 1.7.6-0.1.0+2365\n"),
            ("1.7.6-0.1.0", "v1.7.6-0.1.0", 3365),
        )
        with self.assertRaises(ValueError):
            parse_version("version: 1.7.6+2365\n")

    def test_missing_secret_names_only(self):
        with self.assertRaisesRegex(ValueError, "KEYSTORE_BASE64"):
            require_secrets({})
        require_secrets({name: "test" for name in SECRET_NAMES})

    def test_fingerprint_must_be_valid_and_match(self):
        expected = "AB" * 32
        self.assertEqual(normalize_fingerprint(":".join(["ab"] * 32)), expected)
        output = "Signer #1 certificate SHA-256 digest: " + expected.lower()
        self.assertEqual(verify_certificate(output, expected), expected)
        with self.assertRaises(ValueError):
            verify_certificate(output, "CD" * 32)
        with self.assertRaises(ValueError):
            normalize_fingerprint("")

    def test_existing_tag_is_rejected(self):
        require_unused_tag("v1.7.6-0.1.0", "")
        with self.assertRaises(ValueError):
            require_unused_tag("v1.7.6-0.1.0", "abc\trefs/tags/v1.7.6-0.1.0\n")


if __name__ == "__main__":
    unittest.main()
