import tempfile
import unittest
from pathlib import Path

from release_ref import is_release_tag


class ReleaseRefTests(unittest.TestCase):
    def test_release(self):
        with tempfile.TemporaryDirectory() as root:
            config = Path(root) / "Feather.xcconfig"
            config.write_text("FEATHER_PROJECT_VERSION=2.0.6\n")
            self.assertTrue(is_release_tag("refs/tags/v2.0.6", config))
            for branch in ["main", "dr-store-interface-audit", "v2.0.6"]:
                self.assertFalse(is_release_tag("refs/heads/" + branch, config))
            for tag in ["v2.0.5", "v2.0.6-rc", "v2.0.6/extra", "2.0.6"]:
                with self.assertRaises(ValueError):
                    is_release_tag("refs/tags/" + tag, config)
            config.write_text("")
            with self.assertRaises(ValueError):
                is_release_tag("refs/tags/v2.0.6", config)


if __name__ == "__main__":
    unittest.main()
