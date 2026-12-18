#!/usr/bin/env python3
"""Generate the existing three-target project with an optional explicit signing-team overlay."""

import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def main():
    generator = shutil.which("xcodegen")
    if not generator:
        local = Path.home() / ".local/bin/xcodegen"
        if local.is_file():
            generator = str(local)
    if not generator:
        raise SystemExit("XcodeGen is missing. Install xcodegen before generating the iOS project.")
    team = os.environ.get("IOS_TEAM", "")
    if not team:
        subprocess.run([generator, "generate"], cwd=ROOT / "ios", check=True)
        return
    if not re.fullmatch(r"[A-Z0-9]{10}", team):
        raise SystemExit("IOS_TEAM must be the 10-character team ID that owns the existing bundle IDs.")
    overlay = {"include": ["project.yml"], "settings": {"base": {"DEVELOPMENT_TEAM": team}}}
    with tempfile.NamedTemporaryFile(mode="w", suffix=".json", prefix=".project-team-", dir=ROOT / "ios", delete=False) as file:
        json.dump(overlay, file)
        name = file.name
    try:
        subprocess.run([generator, "generate", "--spec", name], cwd=ROOT / "ios", check=True)
    finally:
        Path(name).unlink(missing_ok=True)


if __name__ == "__main__":
    try:
        main()
    except (OSError, subprocess.CalledProcessError) as error:
        print(f"iOS project generation: {error}", file=sys.stderr)
        sys.exit(1)
