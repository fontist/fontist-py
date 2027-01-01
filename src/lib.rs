//! Python face for Fontist: pyo3 over the fontist-rs kernel
//! (pinned by RS_REV at the repo root, the pattern fontisan-python uses
//! with its ENGINE_REV).
//!
//! Surfaces:
//! - the weights kernel and the formula model: `canonical_weight`,
//!   `pure_weight_name`, `file_weight`, `weights_for`, `declared_weights`,
//!   `formula_families`, `formula_metadata` (formula v6 per-style metadata),
//!   `fontist_rs_version`
//! - manifest locate selection (`fontist/fontist#601`): `manifest_locate`
//! - install planning under a weights request (`fontist/fontist#591`,
//!   `#607`): `plan_install`

use ::fontist::format_spec::{FormatSpec, VariableAxesInput};
use ::fontist::formulas::Formula;
use ::fontist::located::{entries_for_family, LocatedFont};
use ::fontist::manifest;
use ::fontist::plan;
use ::fontist::weights;
use pyo3::exceptions::{PyException, PyTypeError, PyValueError};
use pyo3::prelude::*;
use pyo3::types::{PyBool, PyDict, PyFloat, PyInt, PyList, PyString, PyTuple};
use serde::Serialize;
use serde_json::{Map, Number, Value};

pyo3::create_exception!(fontist, MissingFontError, PyException);

/// Version of the fontist-rs kernel this face is built against.
#[pyfunction]
fn fontist_rs_version() -> &'static str {
    ::fontist::VERSION
}

/// Canonical CSS number for a style name ("Bold Italic" -> 700), or None
/// when the name carries no canonical weight keyword.
#[pyfunction]
#[pyo3(name = "canonical_weight")]
fn canonical_weight_py(style_name: &str) -> Option<i32> {
    weights::canonical_for(style_name)
}

/// Whether a family-name suffix names a weight and nothing else ("Light",
/// "SemiBold Italic" -> True; "Condensed Light" -> False).
#[pyfunction]
#[pyo3(name = "pure_weight_name")]
fn pure_weight_name_py(suffix: &str) -> bool {
    weights::pure_weight_name(suffix)
}

/// OS/2.usWeightClass read from the font file at `path` through
/// fontisan-rs, or None when the file is unreadable or lacks OS/2.
/// `font_index` selects the face inside a font collection.
#[pyfunction]
#[pyo3(name = "file_weight", signature = (path, font_index=None))]
fn file_weight_py(path: &str, font_index: Option<i64>) -> Option<i32> {
    let index = match font_index {
        Some(index) => Some(usize::try_from(index).ok()?),
        None => None,
    };
    weights::file_weight(path, index)
}

/// The declared weight per [family_name, type] of a v5 formula, lowercase
/// both sides, in formula order, as a list of (family, type, weight) tuples.
#[pyfunction]
#[pyo3(name = "declared_weights")]
fn declared_weights_py(yaml: &str) -> PyResult<Vec<(String, String, i32)>> {
    Ok(parse(yaml)?
        .declared()
        .entries()
        .iter()
        .map(|(family, style_type, weight)| (family.clone(), style_type.clone(), *weight))
        .collect())
}

/// The family names a v5/v6 formula declares, in order.
#[pyfunction]
#[pyo3(name = "formula_families")]
fn formula_families_py(yaml: &str) -> PyResult<Vec<String>> {
    Ok(parse(yaml)?
        .fonts
        .into_iter()
        .map(|family| family.name)
        .collect())
}

/// The formula metadata projection (`Fontist::Formula#metadata`,
/// fontist/formulas#364, schema/formula-v6.schema.json): `schema_version`,
/// `v5_compatible`, `has_metadata` and the metadata-bearing styles in
/// `all_fonts` order with the schema's snake_case keys and absent/empty
/// fields omitted. v4/v5 formulas parse unchanged and report empty styles
/// when they carry no metadata.
#[pyfunction]
#[pyo3(name = "formula_metadata")]
fn formula_metadata_py(py: Python<'_>, yaml: &str) -> PyResult<Py<PyAny>> {
    let metadata = parse(yaml)?.metadata();
    to_python(py, &metadata)
}

fn parse(yaml: &str) -> PyResult<Formula> {
    Formula::from_yaml_str(yaml)
        .map_err(|e| PyValueError::new_err(format!("invalid formula: {e}")))
}

/// Resolve the installed font weights of `family` (`Fontist::Font.weights_for`):
/// one entry per located static style, `{family, style, path, weight}`;
/// variable files are rejected and folded named-instance cuts report their
/// typographic subfamily label. `formula_yaml` supplies the formula's
/// declared weights (Layer 2); the file's OS/2 weight (Tier 1) and the
/// canonical CSS name mapping (Tier 2) complete the resolution.
#[pyfunction]
#[pyo3(name = "weights_for", signature = (family, located, formula_yaml=None))]
fn weights_for_py(
    py: Python<'_>,
    family: &str,
    located: &Bound<'_, PyAny>,
    formula_yaml: Option<&str>,
) -> PyResult<Py<PyAny>> {
    let located = located_from_py(located)?;
    let declared = formula_yaml
        .map(parse)
        .transpose()?
        .map(|formula| formula.declared());
    let cuts = weights::weights_for(family, &located, declared.as_ref());
    to_python(py, &cuts)
}

/// The manifest locate contract (`ManifestFont#group_paths` /
/// `select_located`, fontist/fontist#601): per-label static preference,
/// fontist-managed file first (the input order), variable-only fallback,
/// `variable:` / `variable_axes` / `prefer_variable` preference,
/// `all_variants` passthrough and per-[style label, weight] cut grouping.
///
/// `manifest` is a mapping `{family: styles | null | {styles, variable,
/// variable_axes, prefer_variable, all_variants, ...}}` or the equivalent
/// YAML text. Returns `{family: [{type, full_name, weight, paths}]}` in
/// manifest order. With `locations=True`, a requested style with no
/// located font raises `MissingFontError`.
#[pyfunction]
#[pyo3(name = "manifest_locate", signature = (manifest, located, locations=false))]
fn manifest_locate_py(
    py: Python<'_>,
    manifest: &Bound<'_, PyAny>,
    located: &Bound<'_, PyAny>,
    locations: bool,
) -> PyResult<Py<PyAny>> {
    let manifest_value = if let Ok(text) = manifest.downcast::<PyString>() {
        serde_yaml::from_str::<Value>(&text.to_cow()?)
            .map_err(|e| PyValueError::new_err(format!("invalid manifest: {e}")))?
    } else {
        py_to_json(manifest)?
    };
    let located = located_from_py(located)?;
    let entries = manifest_entries(&manifest_value)?;

    let mut response = Map::new();
    for entry in entries {
        if locations {
            let requested: Vec<Option<&str>> = if entry.styles.is_empty() {
                vec![None]
            } else {
                entry.styles.iter().map(|style| Some(style.as_str())).collect()
            };
            for style in requested {
                if entries_for_family(&located, &entry.name, style).is_empty() {
                    let name = match style {
                        Some(style) => format!("'{}' '{}'", entry.name, style),
                        None => format!("'{}'", entry.name),
                    };
                    return Err(MissingFontError::new_err(format!(
                        "{name} font is missing, please run `fontist install '{}'` to download the font.",
                        entry.name
                    )));
                }
            }
        }
        let cuts = manifest::locate(&entry.name, &entry.styles, &located, &entry.spec);
        let value = serde_json::to_value(&cuts)
            .map_err(|e| PyValueError::new_err(format!("cannot encode locate response: {e}")))?;
        response.insert(entry.name, value);
    }

    to_python_map(py, &Value::Object(response))
}

/// Plan the install for a weights request (`FontInstaller#satisfy_requested_weights`,
/// fontist/fontist#591, #607): the static named-instance and sibling cuts
/// to install, the variable instancing requests for weights no static
/// satisfies, and the requested weights the formula cannot reach.
///
/// Returns `{styles: [...], instances: [...], unreachable: [...]}` where
/// each style entry carries `{family_name, type, font, source_font, weight}`.
#[pyfunction]
#[pyo3(name = "plan_install", signature = (formula_yaml, family, weights, present_weights=None))]
fn plan_install_py(
    py: Python<'_>,
    formula_yaml: &str,
    family: &str,
    weights: Vec<i32>,
    present_weights: Option<Vec<i32>>,
) -> PyResult<Py<PyAny>> {
    let formula = parse(formula_yaml)?;
    let present = present_weights.unwrap_or_default();
    let plan = plan::plan_install(&formula, family, &weights, &present);
    to_python(py, &plan)
}

const FONT_OPTIONS: &[&str] = &[
    "format",
    "variable_axes",
    "prefer_variable",
    "variable",
    "all_variants",
    "transcode_path",
    "keep_original",
    "collection_index",
    "subset_unicodes",
    "subset_text",
    "fallback_to_original",
    "instance",
    "weights",
];

struct ManifestEntry {
    name: String,
    styles: Vec<String>,
    spec: FormatSpec,
}

fn manifest_entries(value: &Value) -> PyResult<Vec<ManifestEntry>> {
    let Some(object) = value.as_object() else {
        return Err(PyValueError::new_err(
            "manifest must be a mapping of family to styles or options",
        ));
    };

    let mut entries = Vec::new();
    for (name, raw) in object {
        let mut styles = Vec::new();
        let mut spec = FormatSpec::default();
        match raw {
            Value::Null => {}
            Value::Array(values) => {
                for value in values {
                    let style = value.as_str().ok_or_else(|| {
                        PyValueError::new_err(format!(
                            "styles for '{name}' must be strings"
                        ))
                    })?;
                    styles.push(style.to_string());
                }
            }
            Value::Object(options) => {
                let unknown: Vec<&str> = options
                    .keys()
                    .map(String::as_str)
                    .filter(|key| *key != "styles" && !FONT_OPTIONS.contains(key))
                    .collect();
                if !unknown.is_empty() {
                    return Err(PyValueError::new_err(format!(
                        "Unknown option(s) for '{name}': {}",
                        unknown.join(", ")
                    )));
                }
                if let Some(value) = options.get("styles") {
                    match value {
                        Value::Null => {}
                        Value::Array(values) => {
                            for value in values {
                                let style = value.as_str().ok_or_else(|| {
                                    PyValueError::new_err(format!(
                                        "styles for '{name}' must be strings"
                                    ))
                                })?;
                                styles.push(style.to_string());
                            }
                        }
                        _ => {
                            return Err(PyValueError::new_err(format!(
                                "styles for '{name}' must be a list of strings"
                            )))
                        }
                    }
                }
                if let Some(value) = options.get("variable") {
                    spec.variable = option_bool(value, name, "variable")?;
                }
                if let Some(value) = options.get("prefer_variable") {
                    spec.prefer_variable =
                        option_bool(value, name, "prefer_variable")?.unwrap_or(false);
                }
                if let Some(value) = options.get("all_variants") {
                    spec.all_variants =
                        option_bool(value, name, "all_variants")?.unwrap_or(false);
                }
                if let Some(value) = options.get("variable_axes") {
                    let input = match value {
                        Value::Null => None,
                        Value::Array(values) => Some(VariableAxesInput::List(
                            values
                                .iter()
                                .map(|value| {
                                    value
                                        .as_str()
                                        .map(str::to_string)
                                        .ok_or_else(|| {
                                            PyValueError::new_err(format!(
                                                "variable_axes for '{name}' must be strings"
                                            ))
                                        })
                                })
                                .collect::<PyResult<Vec<String>>>()?,
                        )),
                        Value::String(text) => Some(VariableAxesInput::Text(text.clone())),
                        _ => {
                            return Err(PyValueError::new_err(format!(
                                "variable_axes for '{name}' must be a list or a comma-separated string"
                            )))
                        }
                    };
                    spec.variable_axes = FormatSpec::parse_variable_axes(input);
                }
            }
            _ => {
                return Err(PyValueError::new_err(format!(
                    "manifest entry '{name}' must be a list of styles or an options mapping"
                )))
            }
        }
        entries.push(ManifestEntry {
            name: name.clone(),
            styles,
            spec,
        });
    }
    Ok(entries)
}

fn option_bool(value: &Value, name: &str, option: &str) -> PyResult<Option<bool>> {
    match value {
        Value::Null => Ok(None),
        Value::Bool(value) => Ok(Some(*value)),
        _ => Err(PyValueError::new_err(format!(
            "option '{option}' for '{name}' must be a boolean"
        ))),
    }
}

fn located_from_py(obj: &Bound<'_, PyAny>) -> PyResult<Vec<LocatedFont>> {
    if let Ok(text) = obj.downcast::<PyString>() {
        return serde_json::from_str::<Vec<LocatedFont>>(&text.to_cow()?)
            .map_err(|e| PyValueError::new_err(format!("invalid located font entry: {e}")));
    }
    let value = py_to_json(obj)?;
    serde_json::from_value(value)
        .map_err(|e| PyValueError::new_err(format!("invalid located font entry: {e}")))
}

/// Convert a Python value (dict/list/str/bool/int/float/None) to a JSON
/// value; mapping order is preserved by serde_json's `preserve_order`.
fn py_to_json(obj: &Bound<'_, PyAny>) -> PyResult<Value> {
    if obj.is_none() {
        return Ok(Value::Null);
    }
    if let Ok(value) = obj.downcast::<PyBool>() {
        return Ok(Value::Bool(value.is_true()));
    }
    if let Ok(value) = obj.downcast::<PyString>() {
        return Ok(Value::String(value.to_cow()?.into_owned()));
    }
    if let Ok(value) = obj.downcast::<PyInt>() {
        return Ok(Value::Number(Number::from(value.extract::<i64>()?)));
    }
    if let Ok(value) = obj.downcast::<PyFloat>() {
        let number = value.extract::<f64>()?;
        return Ok(Number::from_f64(number)
            .map(Value::Number)
            .unwrap_or(Value::Null));
    }
    if let Ok(values) = obj.downcast::<PyList>() {
        let mut out = Vec::with_capacity(values.len());
        for value in values.iter() {
            out.push(py_to_json(&value)?);
        }
        return Ok(Value::Array(out));
    }
    if let Ok(values) = obj.downcast::<PyTuple>() {
        let mut out = Vec::with_capacity(values.len());
        for value in values.iter() {
            out.push(py_to_json(&value)?);
        }
        return Ok(Value::Array(out));
    }
    if let Ok(dict) = obj.downcast::<PyDict>() {
        let mut out = Map::new();
        for (key, value) in dict.iter() {
            out.insert(key.extract::<String>()?, py_to_json(&value)?);
        }
        return Ok(Value::Object(out));
    }
    Err(PyTypeError::new_err(
        "unsupported Python value in fontist input",
    ))
}

fn to_python<T: Serialize>(py: Python<'_>, value: &T) -> PyResult<Py<PyAny>> {
    let value = serde_json::to_value(value)
        .map_err(|e| PyValueError::new_err(format!("cannot encode response: {e}")))?;
    json_to_python(py, &value)
}

fn to_python_map(py: Python<'_>, value: &Value) -> PyResult<Py<PyAny>> {
    json_to_python(py, value)
}

fn json_to_python(py: Python<'_>, value: &Value) -> PyResult<Py<PyAny>> {
    match value {
        Value::Null => Ok(py.None()),
        Value::Bool(value) => Ok(value.into_py(py)),
        Value::Number(number) => {
            if let Some(value) = number.as_i64() {
                Ok(value.into_py(py))
            } else if let Some(value) = number.as_u64() {
                Ok(value.into_py(py))
            } else if let Some(value) = number.as_f64() {
                Ok(value.into_py(py))
            } else {
                Ok(py.None())
            }
        }
        Value::String(value) => Ok(value.into_py(py)),
        Value::Array(values) => {
            let list = PyList::empty_bound(py);
            for value in values {
                list.append(json_to_python(py, value)?)?;
            }
            Ok(list.into_py(py))
        }
        Value::Object(values) => {
            let dict = PyDict::new_bound(py);
            for (key, value) in values {
                dict.set_item(key, json_to_python(py, value)?)?;
            }
            Ok(dict.into_py(py))
        }
    }
}

/// Keep the map type in scope for the docs; the Python surface returns
/// tuples.
#[allow(dead_code)]
type Declared = std::collections::HashMap<(String, String), i32>;

#[pymodule]
fn fontist(m: &Bound<'_, PyModule>) -> PyResult<()> {
    m.add_function(wrap_pyfunction!(fontist_rs_version, m)?)?;
    m.add_function(wrap_pyfunction!(canonical_weight_py, m)?)?;
    m.add_function(wrap_pyfunction!(pure_weight_name_py, m)?)?;
    m.add_function(wrap_pyfunction!(file_weight_py, m)?)?;
    m.add_function(wrap_pyfunction!(declared_weights_py, m)?)?;
    m.add_function(wrap_pyfunction!(formula_families_py, m)?)?;
    m.add_function(wrap_pyfunction!(formula_metadata_py, m)?)?;
    m.add_function(wrap_pyfunction!(weights_for_py, m)?)?;
    m.add_function(wrap_pyfunction!(manifest_locate_py, m)?)?;
    m.add_function(wrap_pyfunction!(plan_install_py, m)?)?;
    m.add("MissingFontError", m.py().get_type_bound::<MissingFontError>())?;
    Ok(())
}
