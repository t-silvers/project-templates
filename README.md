# `project-templates`

Public, pure static one-shot [Copier](https://copier.readthedocs.io/) scaffolder (`t-silvers/project-templates`) providing minimal, Renovate-maintained **Day-0 greenfield starters** and **zero-collision overlays** under `templates/`, indexed for humans and autonomous agents via [`catalog.yaml`](catalog.yaml).

## Usage

Generate a new project in one shot (no `.copier-answers.yml` and no ongoing `copier update` coupling—post-creation, the project owns its own files):

```sh
copier copy gh:t-silvers/project-templates <dest>
```

Starters (empty directory or `.git/`-only):

```sh
# Lightweight Python app/utility (default)
copier copy --defaults gh:t-silvers/project-templates <dest> -d template=python-base -d project_name="Bus Arrival"

# Publishable typed Python library (py.typed + uv build)
copier copy --defaults gh:t-silvers/project-templates <dest> -d template=python-pkg -d project_name="My Library"

# Standalone OSS dlt extract-load pipeline
copier copy --defaults gh:t-silvers/project-templates <dest> -d template=dlt -d project_name="Xena Extract Load"

# Standalone dbt-duckdb SQL transformation project
copier copy --defaults gh:t-silvers/project-templates <dest> -d template=dbt -d project_name="Warehouse Models"

# Reproducible Quarto manuscript + marimo notebook report
copier copy --defaults gh:t-silvers/project-templates <dest> -d template=report -d project_name="Analysis Report"

# Pure FP64 JAX scientific Python library
copier copy --defaults gh:t-silvers/project-templates <dest> -d template=jax -d project_name="My Solver"

# Typed Textual terminal UI application
copier copy --defaults gh:t-silvers/project-templates <dest> -d template=textual -d project_name="My TUI"

# Python-free Bash utility (Bats + ShellCheck + shfmt)
copier copy --defaults gh:t-silvers/project-templates <dest> -d template=shell -d project_name="My Tool"
```

Zero-collision overlay (safe on any repo lacking `.github/workflows/ci.yml` and `.gitattributes`):

```sh
copier copy --defaults gh:t-silvers/project-templates <repo-dir> -d template=github
```

## Catalog & Questions

See [`catalog.yaml`](catalog.yaml) for machine-readable routing metadata (`kind`, `when_to_use`, `when_not_to_use`, `alternatives`, `copier_args`, `files_created`).

| Question           | Default        | Scope                                         | Description                                                                                                 |
| :----------------- | :------------- | :-------------------------------------------- | :---------------------------------------------------------------------------------------------------------- |
| `template`         | `python-base`  | all                                           | Starters: `python-base`, `python-pkg`, `dlt`, `dbt`, `report`, `jax`, `textual`, `shell`; Overlay: `github` |
| `project_name`     | _(required)_   | starters (`!= github`)                        | Human-readable single-line project name                                                                     |
| `project_slug`     | _(kebab-case)_ | starters (`!= github`)                        | Repository and distribution slug                                                                            |
| `description`      | `""`           | starters (`!= github`)                        | Short single-line project description                                                                       |
| `package_name`     | _(snake_case)_ | `python-base`, `python-pkg`, `jax`, `textual` | Python import package name under `src/` (auto-prefixes digit-leading names with `pkg_`)                     |
| `pipeline_name`    | _(snake_case)_ | `dlt`                                         | Default `dlt` pipeline name                                                                                 |
| `dataset_name`     | `raw`          | `dlt`                                         | Default destination dataset/schema name (must differ from DuckDB stems `warehouse`/`dev`)                   |
| `dbt_project_name` | _(snake_case)_ | `dbt`                                         | Default `dbt` project and profile name                                                                      |

## Day-0 Onboarding Checklist

1. Ensure `<dest>` is empty (or contains only `.git/`), then render the starter: `copier copy --defaults gh:t-silvers/project-templates <dest> -d template=<starter> -d project_name="..."`
2. Optionally compose the `github` overlay if none of its `files_created` exist yet: `copier copy --defaults gh:t-silvers/project-templates <dest> -d template=github`
3. Initialize Git (if needed) and trust/install tools: `cd <dest> && git init && mise trust && mise install`
4. For Python-based starters (`python-base`, `python-pkg`, `dlt`, `dbt`, `report`, `jax`, `textual`), generate `uv.lock` and sync `.venv`: `uv sync` (then `uv sync --locked` in fresh clones)
5. Verify local-equals-CI checks are green before writing feature code: `task check`

> [!NOTE]
> Generated `github` overlay files (`.github/workflows/ci.yml` and `.gitattributes`) reference the public [`t-silvers/github-actions`](https://github.com/t-silvers/github-actions) reusable workflow. Renovate (`renovate.json`) is intentionally omitted from default scaffolding and added opt-in only for repos enrolled in automated dependency updates. Starter `Taskfile.yml` files expose strictly repo-local primitives (`format`, `lint`, `test`, `check`, minimal domain verbs) and remain free of personal binaries (`plumb`) and agent tooling (`AGENTS.md`, `openspec/`, `apm.yml`).

## Layout & Invariants

- [`copier.yml`](copier.yml) — Template selector (`_subdirectory: 'templates/{{ template }}'`) and guarded questions (pure static rendering; zero `_tasks`, `_jinja_extensions`, `_migrations`, or `.copier-answers.yml`).
- [`catalog.yaml`](catalog.yaml) — Machine-readable catalog verified 1:1 against `copier.yml` and executed directly by [`scripts/smoke.sh`](scripts/smoke.sh).
- `templates/{python-base,python-pkg,dlt,dbt,report,jax,textual,shell}/` — Minimal Day-0 starters with plain (non-`.jinja`) `mise.toml` for native Renovate updates.
- `templates/github/` — Zero-collision CI and `.gitattributes` overlay with plain `.github/workflows/ci.yml`.
- [`.github/workflows/ci.yml`](.github/workflows/ci.yml) — Reusable CI plus 9-target smoke matrix (including fail-closed `plumb check`).

## Verification

```sh
# Format tracked files and mise.toml
task format

# Run full offline lint checks
task check

# Smoke-test all catalog targets end-to-end (including plumb check)
task smoke
```
