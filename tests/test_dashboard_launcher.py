"""Exercise the unattended build-and-publish workflow without contacting Cloudflare."""
import os
from pathlib import Path
import shutil
import subprocess

import pytest


@pytest.mark.parametrize(
    "build_status,publish_status,expected_status,should_publish",
    [(0, 0, 0, True), (3, 0, 3, True), (0, 1, 4, True), (1, 0, 1, False)],
)
def test_refresh_publishes_validated_dashboard(tmp_path, build_status, publish_status,
                                              expected_status, should_publish):
    root = Path(__file__).resolve().parents[1]
    shutil.copy2(root / "Dashboard.command", tmp_path)
    deploy = tmp_path / "deploy"
    deploy.mkdir()
    (deploy / "_headers").write_text("sample headers")
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()

    scripts = {
        "git": "exit 1\n",
        "python3": (
            'mkdir -p data\n'
            'printf "fresh dashboard" > data/index.html\n'
            'exit "$BUILD_RESULT"\n'
        ),
        "npx": (
            '[ "$(cat deploy/site/index.html)" = "fresh dashboard" ] || exit 9\n'
            '[ "$*" = "--yes wrangler@4 deploy --config deploy/wrangler.jsonc" ] || exit 9\n'
            'printf "published" > publication-marker\n'
            'exit "$PUBLISH_RESULT"\n'
        ),
    }
    for name, content in scripts.items():
        executable = bin_dir / name
        executable.write_text("#!/bin/sh\n" + content)
        executable.chmod(0o755)

    env = {**os.environ, "PATH": f"{bin_dir}{os.pathsep}{os.environ['PATH']}",
           "BUILD_RESULT": str(build_status), "PUBLISH_RESULT": str(publish_status)}
    result = subprocess.run(["sh", "Dashboard.command", "refresh"], cwd=tmp_path,
                            env=env, capture_output=True, text=True, timeout=10)
    assert result.returncode == expected_status
    assert (tmp_path / "publication-marker").exists() == should_publish
    assert "Starting the local dashboard server" not in result.stdout
    if should_publish and publish_status == 0:
        assert "Dashboard published." in result.stdout
    if publish_status:
        assert "Publishing failed" in result.stderr
