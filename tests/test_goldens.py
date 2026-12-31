"""Replay the Ruby-tier goldens through the Python face.

The goldens in ``tests/goldens/decisions.json`` are generated from the
Ruby tier (``scripts/generate_goldens.rb``) over the fixture fonts in
``tests/fixtures/fonts``; the fontist-rs kernel tests replay the same file.
Paths in the goldens use the ``@fixture:`` token so either repository can
resolve them against its own copy of the fixture fonts.
"""

import copy
import json
from pathlib import Path

import pytest

import fontist_py

FIXTURES = Path(__file__).resolve().parent / "fixtures" / "fonts"
GOLDENS = Path(__file__).resolve().parent / "goldens" / "decisions.json"
TOKEN = "@fixture:"


def load_goldens():
    with GOLDENS.open(encoding="utf-8") as handle:
        return json.load(handle)


def resolve_located(located):
    resolved = []
    for raw in located:
        entry = copy.deepcopy(raw)
        path = entry["path"]
        if path.startswith(TOKEN):
            entry["path"] = str(FIXTURES / path[len(TOKEN):])
        resolved.append(entry)
    return resolved


def tokenize(value):
    if isinstance(value, str):
        try:
            path = Path(value)
            if path.is_absolute():
                relative = path.resolve().relative_to(FIXTURES.resolve())
                return TOKEN + relative.as_posix()
        except ValueError:
            pass
        return value
    if isinstance(value, dict):
        return {key: tokenize(item) for key, item in value.items()}
    if isinstance(value, list):
        return [tokenize(item) for item in value]
    return value


def test_weights_for_goldens():
    cases = load_goldens()["weights_for"]
    assert cases, "no weights_for goldens"
    for case in cases:
        actual = fontist_py.weights_for(
            case["family"],
            resolve_located(case["located"]),
            case.get("formula_yaml"),
        )
        assert tokenize(actual) == case["expected"], case["name"]


def test_manifest_locate_goldens():
    cases = load_goldens()["manifest_locate"]
    assert cases, "no manifest_locate goldens"
    for case in cases:
        if case.get("error"):
            with pytest.raises(getattr(fontist_py, case["error"])):
                fontist_py.manifest_locate(
                    case["manifest"],
                    resolve_located(case["located"]),
                    locations=case["locations"],
                )
            continue
        actual = fontist_py.manifest_locate(
            case["manifest"],
            resolve_located(case["located"]),
            locations=case["locations"],
        )
        assert tokenize(actual) == case["expected"], case["name"]


def test_plan_install_goldens():
    cases = load_goldens()["plan_install"]
    assert cases, "no plan_install goldens"
    for case in cases:
        actual = fontist_py.plan_install(
            case["formula_yaml"],
            case["family"],
            case["weights"],
            present_weights=case["present_weights"],
        )
        assert actual == case["expected"], case["name"]
