//! Python face for Fontist: pyo3 over the fontist-rs kernel
//! (pinned by RS_REV at the repo root, the pattern fontisan-python uses
//! with its ENGINE_REV).
//!
//! Bootstrap surface: the weights kernel and the v5 formula model. The
//! manifest/install machinery follows fontist-rs as it lands.

use fontist::formulas::Formula;
use fontist::weights;
use pyo3::exceptions::PyValueError;
use pyo3::prelude::*;
use std::collections::HashMap;

/// Version of the fontist-rs kernel this face is built against.
#[pyfunction]
fn fontist_rs_version() -> &'static str {
    fontist::VERSION
}

/// Canonical CSS number for a style name ("Bold Italic" -> 700), or None
/// when the name carries no canonical weight keyword.
#[pyfunction]
#[pyo3(name = "canonical_weight")]
fn canonical_weight_py(style_name: &str) -> Option<i32> {
    weights::canonical_for(style_name)
}

/// The declared weight per [family_name, type] of a v5 formula, lowercase
/// both sides, as a list of (family, type, weight) tuples.
#[pyfunction]
#[pyo3(name = "declared_weights")]
fn declared_weights_py(yaml: &str) -> PyResult<Vec<(String, String, i32)>> {
    parse(yaml)?
        .declared_weights()
        .into_iter()
        .map(|((family, style_type), weight)| Ok((family, style_type, weight)))
        .collect()
}

/// The family names a v5 formula declares, in order.
#[pyfunction]
#[pyo3(name = "formula_families")]
fn formula_families_py(yaml: &str) -> PyResult<Vec<String>> {
    Ok(parse(yaml)?
        .fonts
        .into_iter()
        .map(|family| family.name)
        .collect())
}

fn parse(yaml: &str) -> PyResult<Formula> {
    Formula::from_yaml_str(yaml)
        .map_err(|e| PyValueError::new_err(format!("invalid formula: {e}")))
}

/// Keep the map type in scope for the docs; the Python surface returns
/// tuples.
#[allow(dead_code)]
type Declared = HashMap<(String, String), i32>;

#[pymodule]
fn fontist_py(m: &Bound<'_, PyModule>) -> PyResult<()> {
    m.add_function(wrap_pyfunction!(fontist_rs_version, m)?)?;
    m.add_function(wrap_pyfunction!(canonical_weight_py, m)?)?;
    m.add_function(wrap_pyfunction!(declared_weights_py, m)?)?;
    m.add_function(wrap_pyfunction!(formula_families_py, m)?)?;
    Ok(())
}
