"""Only the exact configured version can prepare a DR Store draft."""
import re
from pathlib import Path


def is_release_tag(ref, config=Path("Feather.xcconfig")):
    if not ref.startswith("refs/tags/"):
        return False
    versions = re.findall(r"^FEATHER_PROJECT_VERSION\s*=\s*(\d+\.\d+\.\d+)\s*$",
                          config.read_text(), re.MULTILINE)
    if len(versions) != 1 or ref != "refs/tags/v" + versions[0]:
        raise ValueError("Release tag must match v<FEATHER_PROJECT_VERSION> in Feather.xcconfig")
    return True
