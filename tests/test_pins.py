"""The kernel pin is one revision: RS_REV, Cargo.toml and Cargo.lock agree."""

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def test_rs_rev_matches_the_cargo_dependency():
    rev = (ROOT / "RS_REV").read_text(encoding="utf-8").strip()
    assert re.fullmatch(r"[0-9a-f]{40}", rev)

    cargo = (ROOT / "Cargo.toml").read_text(encoding="utf-8")
    match = re.search(
        r'fontist\s*=\s*\{[^}]*rev\s*=\s*"([0-9a-f]+)"', cargo)
    assert match, "Cargo.toml must pin fontist by rev"
    assert match.group(1) == rev

    lock = (ROOT / "Cargo.lock").read_text(encoding="utf-8")
    assert rev in lock, "Cargo.lock must resolve the pinned revision"
