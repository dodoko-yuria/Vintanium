import unittest

from vintanium_release import (
    SECRET_NAMES,
    parse_version,
    require_secrets,
    require_unused_tag,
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

    def test_existing_tag_is_rejected(self):
        require_unused_tag("v1.7.6-0.1.0", "")
        with self.assertRaises(ValueError):
            require_unused_tag("v1.7.6-0.1.0", "abc\trefs/tags/v1.7.6-0.1.0\n")


if __name__ == "__main__":
    unittest.main()
