from pathlib import Path

import pytest

import fontist_py

FIXTURES = Path(__file__).resolve().parent / "fixtures" / "fonts"


def test_canonical_weight():
    assert fontist_py.canonical_weight("Bold Italic") == 700
    assert fontist_py.canonical_weight("SemiBold") == 600
    assert fontist_py.canonical_weight("ExtraBold") == 800
    assert fontist_py.canonical_weight("Book") is None


def test_pure_weight_name_rejects_width_tokens():
    assert fontist_py.pure_weight_name("Light") is True
    assert fontist_py.pure_weight_name("SemiBold Italic") is True
    assert fontist_py.pure_weight_name("Condensed Light") is False


def test_file_weight_reads_os2_and_collection_faces():
    regular = str(FIXTURES / "overpass-regular.otf")
    heavy = str(FIXTURES / "Lato-Heavy.ttf")
    collection = str(FIXTURES / "NotoSansOriya.ttc")
    assert fontist_py.file_weight(regular) == 400
    assert fontist_py.file_weight(heavy) == 800
    assert fontist_py.file_weight(collection) == 400
    assert fontist_py.file_weight(collection, font_index=1) == 700
    assert fontist_py.file_weight(str(FIXTURES / "missing.ttf")) is None


def test_weights_for_reports_static_cuts_and_rejects_variable_files():
    regular = str(FIXTURES / "overpass-regular.otf")
    located = [
        {"path": regular, "family_name": "Overpass", "type": "Regular",
         "full_name": "Overpass Regular", "variable_font": False},
        {"path": str(FIXTURES / "overpass-mono-regular.otf"),
         "family_name": "Overpass", "type": "Regular",
         "full_name": "Overpass Regular", "variable_font": True},
    ]
    assert fontist_py.weights_for("Overpass", located) == [
        {"family": "Overpass", "style": "Regular", "path": regular, "weight": 400},
    ]
    assert fontist_py.weights_for("No Such Family", located) == []


def test_manifest_locate_prefers_the_static_cut_per_label():
    regular = str(FIXTURES / "overpass-regular.otf")
    variable = str(FIXTURES / "overpass-mono-regular.otf")
    located = [
        {"path": regular, "family_name": "Inter", "type": "Regular",
         "full_name": "Inter Regular", "variable_font": False},
        {"path": variable, "family_name": "Inter", "type": "Regular",
         "full_name": "Inter Regular", "variable_font": True},
    ]
    assert fontist_py.manifest_locate({"Inter": None}, located) == {
        "Inter": [
            {"type": "Regular", "full_name": "Inter Regular",
             "weight": 400, "paths": [regular]},
        ],
    }
    all_variants = fontist_py.manifest_locate(
        {"Inter": {"all_variants": True}}, located)
    assert all_variants["Inter"][0]["paths"] == [regular, variable]
    with pytest.raises(fontist_py.MissingFontError):
        fontist_py.manifest_locate({"Nope": None}, located, locations=True)


def test_plan_install_selects_named_instance_styles():
    plan = fontist_py.plan_install(_source_sans(), "Source Sans 3", [400, 600])
    assert plan["unreachable"] == []
    assert plan["instances"] == []
    assert [style["font"] for style in plan["styles"]] == [
        "SourceSans3-Regular.ttf",
        "SourceSans3-SemiBold.ttf",
    ]
    partial = fontist_py.plan_install(
        _source_sans(), "Source Sans 3", [400, 600], present_weights=[400])
    assert [style["font"] for style in partial["styles"]] == [
        "SourceSans3-SemiBold.ttf",
    ]


def _source_sans():
    return """---
name: source_sans_3
schema_version: 5
fonts:
- name: Source Sans 3
  styles:
  - family_name: Source Sans 3
    type: Regular
    font: SourceSans3-Regular.ttf
    weight: 400
- name: Source Sans 3 SemiBold
  styles:
  - family_name: Source Sans 3 SemiBold
    type: Regular
    font: SourceSans3-SemiBold.ttf
    weight: 600
"""


def test_formula_families():
    yaml = _nacelle()
    assert fontist_py.formula_families(yaml) == ["Nacelle", "Nacelle SemiBold"]


def test_declared_weights_are_keyed_by_family_and_type():
    # fontist/formulas#327: the base family keeps its own declaration
    # instead of the last family's; keys are lowercase, as the Ruby gem's
    # declaration_key lowercases both sides.
    declared = fontist_py.declared_weights(_nacelle())
    assert sorted(declared) == [("nacelle", "regular", 400),
                                ("nacelle semibold", "regular", 600)]


def test_rs_version_is_pinned():
    assert fontist_py.fontist_rs_version()


def _nacelle():
    return """---
schema_version: 5
fonts:
- name: Nacelle
  styles:
  - family_name: Nacelle
    type: Regular
    weight: 400
    font: Nacelle-Regular.otf
    formats:
    - otf
- name: Nacelle SemiBold
  styles:
  - family_name: Nacelle SemiBold
    type: Regular
    weight: 600
    font: Nacelle-SemiBold.otf
    formats:
    - otf
"""
