import fontist_py


def test_canonical_weight():
    assert fontist_py.canonical_weight("Bold Italic") == 700
    assert fontist_py.canonical_weight("SemiBold") == 600
    assert fontist_py.canonical_weight("ExtraBold") == 800
    assert fontist_py.canonical_weight("Book") is None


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
