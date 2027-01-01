"""Replay the formula v6 metadata Ruby-tier goldens through the Python face.

The `formula_metadata` cases in ``tests/goldens/decisions.json`` are
generated from the Ruby gem (``scripts/generate_goldens.rb``) over the
v4/v5/v6 fixtures in ``tests/fixtures/formulas``. The Python face consumes
the fontist-rs v6 metadata API and must project the same catalog shape.
"""

import json
from pathlib import Path

import pytest

import fontist

ROOT = Path(__file__).resolve().parent
FIXTURES = ROOT / "fixtures" / "formulas"
GOLDENS = ROOT / "goldens" / "decisions.json"


def load_cases():
    with GOLDENS.open(encoding="utf-8") as handle:
        return json.load(handle)["formula_metadata"]


def test_formula_metadata_goldens():
    cases = load_cases()
    assert {case["name"] for case in cases} >= {
        "v4_legacy",
        "v5_legacy",
        "v6_example",
    }
    for case in cases:
        actual = fontist.formula_metadata(case["formula_yaml"])
        assert actual == case["expected"], case["name"]


def test_v6_metadata_full_shape():
    yaml = (FIXTURES / "v6_example.yml").read_text(encoding="utf-8")
    metadata = fontist.formula_metadata(yaml)

    assert metadata["schema_version"] == 6
    assert metadata["v5_compatible"] is True
    assert metadata["has_metadata"] is True
    assert [style["family_name"] for style in metadata["styles"]] == [
        "V6 Example",
        "V6 Example Collection",
    ]

    regular = metadata["styles"][0]
    assert regular["type"] == "Regular"
    assert regular["font"] == "V6Example-Regular.ttf"
    assert regular["formats"] == ["ttf"]
    assert regular["variable_font"] is True
    assert regular["variable_axes"] == ["wght", "opsz"]
    assert regular["weight"] == 400
    assert regular["unicode"] == {
        "total_codepoints": 191,
        "ranges": ["U+0020-007E", "U+00A0-00FF"],
        "blocks": ["Basic Latin", "Latin-1 Supplement"],
        "scripts": ["Latin"],
    }
    assert regular["opentype_features"] == ["calt", "kern", "liga"]
    assert regular["color_formats"] == ["colr_v1", "cpal"]
    assert regular["axes"] == [
        {"tag": "wght", "name": "Weight", "min": 100.0, "default": 400.0, "max": 900.0},
        {"tag": "opsz", "name": "Optical Size", "min": 8.0, "default": 14.0, "max": 144.0},
    ]
    assert regular["named_instances"][0] == {
        "name": "Regular",
        "postscript_name": "V6Example-Regular",
        "coordinates": {"wght": 400.0, "opsz": 14.0},
    }
    assert regular["fs_type"] == 8
    assert regular["embedding"] == ["editable"]

    collection = metadata["styles"][1]
    assert collection == {
        "family_name": "V6 Example Collection",
        "type": "Regular",
        "font": "V6Example.ttc",
        "unicode": {"total_codepoints": 2, "ranges": ["U+0041-0042"]},
        "color_formats": ["svg"],
        "fs_type": 0,
    }


def test_v5_and_v4_stay_compatible():
    v5_yaml = (FIXTURES / "v5_legacy.yml").read_text(encoding="utf-8")
    v5 = fontist.formula_metadata(v5_yaml)
    assert v5["schema_version"] == 5
    assert v5["v5_compatible"] is True
    assert v5["has_metadata"] is True
    assert v5["styles"] == [
        {
            "family_name": "V5 Legacy",
            "type": "Regular",
            "font": "V5Legacy-Regular.ttf",
            "formats": ["ttf"],
            "weight": 400,
            "embedding": ["restricted-license"],
        }
    ]
    # The v5-compatible model functions keep working over a v6 formula.
    v6_yaml = (FIXTURES / "v6_example.yml").read_text(encoding="utf-8")
    assert fontist.formula_families(v6_yaml) == ["V6 Example"]
    assert set(fontist.declared_weights(v6_yaml)) == {
        ("v6 example", "regular", 400),
    }

    v4_yaml = (FIXTURES / "v4_legacy.yml").read_text(encoding="utf-8")
    v4 = fontist.formula_metadata(v4_yaml)
    assert "schema_version" not in v4
    assert v4 == {
        "v5_compatible": False,
        "has_metadata": False,
        "styles": [],
    }


def test_invalid_formula_raises_value_error():
    with pytest.raises(ValueError):
        fontist.formula_metadata("- not: a formula\n")
