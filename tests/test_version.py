import json
import tomllib
from pathlib import Path

from app.main import app

ROOT = Path(__file__).parent.parent


def test_version_is_the_same_everywhere():
    """The web UI shows the version from frontend/package.json, the API docs the one from the app."""
    expected = tomllib.loads((ROOT / "pyproject.toml").read_text())["project"]["version"]
    package = json.loads((ROOT / "frontend/package.json").read_text())
    lock = json.loads((ROOT / "frontend/package-lock.json").read_text())

    assert app.version == expected
    assert package["version"] == expected
    assert lock["version"] == lock["packages"][""]["version"] == expected
