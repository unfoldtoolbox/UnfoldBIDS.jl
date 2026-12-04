# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this package is

UnfoldBIDS.jl is a thin wrapper around [Unfold.jl](https://github.com/unfoldtoolbox/Unfold.jl) that discovers EEG recordings in a BIDS dataset and fits Unfold models for every subject/session/task/run in one go. It works only on BIDS **paths and filenames**; `.json` sidecars are ignored. Requires Julia ≥ 1.11.

## Commands

```julia
# Run full test suite (from repo root)
julia --project -e 'using Pkg; Pkg.test()'

# Format code (style = "default" per .JuliaFormatter.toml)
julia -e 'using JuliaFormatter; format(".")'

# Build docs locally (Literate -> Documenter)
julia --project=docs -e 'using Pkg; Pkg.develop(path="."); Pkg.instantiate(); include("docs/make.jl")'

# Live-preview docs (run from inside docs/)
julia --project=. run_liveserver.jl
```

There is no test-item framework; `test/runtests.jl` is a flat list of `@testset`s. To run a single testset, activate the test environment (`test/Project.toml`) with the package dev'd and `include` / paste the relevant block in a REPL.

Testing notes:
- The `run_unfold` testset downloads the lazy artifact `sample_BIDS` (3 subjects of ERP-CORE P300, hosted on OSF; defined in both `Artifacts.toml` and `test/Artifacts.toml`) and needs PyMNE (Python MNE via PythonCall/CondaPkg), so first runs are slow.
- `test/add_artifact.jl` is a maintenance script for (re)registering the artifact, not part of the test suite.

## Architecture

The public API is a pipeline of DataFrames, where **each row is one recording** keyed by the columns `subject, ses, task, run` (any of which may be `missing`). Every stage preserves these four key columns and adds one payload column:

1. `bids_layout(path; ...)` → `file` (+ `events` = filename of the matching `*_events.tsv`) — `src/load.jl`
2. `load_bids_eeg_data(layout_df)` → `raw` (loaded EEG object) + `events` (DataFrame from the tsv) — `src/load.jl`
3. `run_unfold(data_df, bf_vec)` → `model` (an `UnfoldModel`) — `src/utils.jl`
4. `bids_coeftable(models_df)` → `results`; `bids_effects(models_df, dict)` → tidy effects — `src/utils.jl`
5. `unpack_results` / `unpack_events` flatten the nested per-row DataFrames into one tidy DataFrame with the key columns first.

`save_results` / `load_results` (`src/io.jl`) persist models as `derivatives/<subfolder>/sub-XX/eeg/sub-XX_ses-.._task-.._run-.._unfold.jld2` using Unfold's `save`/`load`, and re-parse metadata from filenames on load.

Key internals:
- `list_all_paths` (`src/utils.jl`) is a recursive file walker built with Continuables.jl's `@cont`; it skips hidden files/dirs, filters by extension (`.set .fif .vhdr .edf`) and by substring patterns (`ses-X`, `task-X`, `run-X`), and supports excluding folder names.
- `extract_subject_id!` parses `sub-/ses-/task-/run-` entities from the filename via regex (each entity must be followed by `_`).
- `bids_layout` defaults to `derivatives=true`, i.e. it searches `<root>/derivatives`; with `derivatives=false` it searches the root and excludes `derivatives`.
- `run_unfold` decides the model type from `bf_vec[1]`: a `BasisFunction` → overlap-corrected continuous-time fit; a `(start, stop)` tuple → mass-univariate fit after `Unfold.epoch` (requires `sfreq` kwarg and only one event type). Its `kwargs` are split: keys in a hard-coded `fit_keys` list go to `Unfold.fit`, everything else to the data-extraction function. By default it strips the time-expanded design matrix to save memory.
- Event/tsv detection failures in `bids_layout` / `load_bids_eeg_data` are caught and downgraded to `@warn` rather than thrown.

### Package extensions (`ext/`)

Optional functionality lives in weak-dependency extensions and is looked up at runtime with `Base.get_extension(UnfoldBIDS, :Name)`:
- **MNEext** (triggered by `using PyMNE`): provides the default EEG loader `_load_with_mne` and the default data extractor `raw_to_data(raw; channels)`. Without PyMNE, users must pass `loading_function` to `load_bids_eeg_data` and `extract_data` to `run_unfold`.
- **UnicodePlotsExt** (triggered by `using UnicodePlots, Term`): implements `inspect_events`. The exported stub in `src/UnfoldBIDS.jl` forwards to the extension or throws if it isn't loaded.

When adding functionality that depends on an optional package, follow the same pattern: weakdep + `[extensions]` entry in `Project.toml`, implementation in `ext/`, and a runtime `get_extension` check in the main module.

`src/deprecated/` is not `include`d anywhere; `dev/` contains exploratory Pluto notebooks.

## Documentation

Docs are written as Literate.jl scripts in `docs/literate/<HowTo|tutorials|reference|explanations>/*.jl`; `docs/make.jl` converts them into `docs/src/generated/` (which is generated — don't edit it). New pages must be added to the `pages` list in `docs/make.jl`. Docs use the `sample_BIDS` artifact via `docs/Artifacts.toml`. CI also runs doctests and triggers a rebuild of the central UnfoldDocs site on pushes to `main`.
