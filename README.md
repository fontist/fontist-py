# fontist-py

Python face for Fontist: [pyo3](https://github.com/PyO3/pyo3) over the
[`fontist/fontist-rs`](https://github.com/fontist/fontist-rs) kernel.

Mirrors the structure of [`fontisan-python`](https://github.com/fontist/fontisan-python)
(engine face) at the product level: the kernel is pinned by `RS_REV` at
the repo root, and the Cargo git dependency reads the same revision —
bump both together.

## Status

Bootstrap. The native module exposes the first two kernels of
fontist-rs:

```python
import fontist_py

fontist_py.canonical_weight("Bold Italic")   # 700
fontist_py.formula_families(yaml)            # ["Nacelle", "Nacelle SemiBold"]
fontist_py.declared_weights(yaml)            # [("Nacelle", "Regular", 400), ...]
fontist_py.fontist_rs_version()              # the pinned kernel's version
```

## Wheels

Precompiled abi3 (Python >= 3.9) wheels are built for every supported
platform: manylinux2014 (x86_64, i686, aarch64, armv7l, ppc64le, s390x),
musllinux_1_2 (x86_64, i686, aarch64, armv7l), macOS universal2
(x86_64 + arm64), and win32/win_amd64/win_arm64. `.github/workflows/wheels.yml`
builds and smokes them; `publish.yml` is the owner-gated PyPI
trusted-publishing workflow.

## Development

```bash
pip install maturin pytest
maturin develop
pytest -q
```

## Roadmap

Tracked in fontist/fontist#608 (cross-language roadmap): the manifest
format spec, the static/variable selection contract
(fontist/fontist#601) and install planning follow fontist-rs as they
land, so Python renders with the same cuts the Ruby gem serves.
