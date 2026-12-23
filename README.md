# `project-templates`

Minimal, one-shot project templates for [Copier](https://copier.readthedocs.io/). Each template sets up a clean starting layout with `mise`, `Taskfile.yml`, linting, and tests, with no `.copier-answers.yml` or ongoing template coupling. Once copied, the generated project owns all of its files.

## Quick start

Run Copier interactively and choose a template from the prompts:

```sh
copier copy gh:t-silvers/project-templates <dest>
```

Or pass flags to scaffold non-interactively into an empty directory (or a repo that only contains `.git/`):

```sh
# Lightweight Python app or utility (add `-d is_cli=true` for a CLI entrypoint)
copier copy --defaults gh:t-silvers/project-templates <dest> -d template=python-base -d project_name="My App"

# Publishable typed Python library (`py.typed` and `uv build`)
copier copy --defaults gh:t-silvers/project-templates <dest> -d template=python-pkg -d project_name="My Library"

# Standalone dlt extract-load pipeline
copier copy --defaults gh:t-silvers/project-templates <dest> -d template=dlt -d project_name="My Pipeline"

# Standalone dbt + DuckDB SQL project
copier copy --defaults gh:t-silvers/project-templates <dest> -d template=dbt -d project_name="Warehouse Models"

# Reproducible Quarto manuscript + marimo notebook report
copier copy --defaults gh:t-silvers/project-templates <dest> -d template=report -d project_name="Analysis Report"

# Pure FP64 JAX scientific Python library
copier copy --defaults gh:t-silvers/project-templates <dest> -d template=jax -d project_name="My Solver"

# Typed Textual terminal UI app
copier copy --defaults gh:t-silvers/project-templates <dest> -d template=textual -d project_name="My TUI"

# Bash CLI or script (Bats, ShellCheck, and shfmt; no Python required)
copier copy --defaults gh:t-silvers/project-templates <dest> -d template=shell -d project_name="My Tool"

# Rust binary or library (Edition 2024; add `-d crate_kind=lib` for a library)
copier copy --defaults gh:t-silvers/project-templates <dest> -d template=rust -d project_name="My Crate"

# Go CLI or module (`go_module` defaults to `project_slug`)
copier copy --defaults gh:t-silvers/project-templates <dest> -d template=go -d project_name="My Service"
```

### Adding GitHub Actions CI

The `github` template is an optional overlay that adds `.github/workflows/ci.yml` (backed by [`t-silvers/github-actions`](https://github.com/t-silvers/github-actions)) and `.gitattributes`. It is safe to apply on top of any starter or existing repo that doesn't already have those two files:

```sh
copier copy --defaults gh:t-silvers/project-templates <repo-dir> -d template=github
```

## First steps in a new project

1. Scaffold into an empty directory (or one containing only `.git/`):

   ```sh
   copier copy --defaults gh:t-silvers/project-templates <dest> -d template=<starter> -d project_name="My Project"
   ```
2. Optionally add GitHub Actions CI if the repo doesn't have `.github/workflows/ci.yml` or `.gitattributes` yet:

   ```sh
   copier copy --defaults gh:t-silvers/project-templates <dest> -d template=github
   ```
3. Initialize Git (if needed), trust the project's `mise.toml`, and install tools:

   ```sh
   cd <dest> && git init && mise trust && mise install
   ```

   If the repo uses CI (such as the `github` overlay) or should pin exact cross-platform tool versions and checksums, generate and commit `mise.lock` (and `.mise/locks/` for Python starters):

   ```sh
   mise lock --platform linux-x64,macos-arm64
   ```

   (Once `mise.lock` is committed, `mise install` honors it automatically and `jdx/mise-action` enforces `mise install --locked` in CI.)
4. For Python starters (`python-base`, `python-pkg`, `dlt`, `dbt`, `report`, `jax`, `textual`), create the virtualenv and lockfile:

   ```sh
   uv sync
   ```

   (Use `uv sync --locked` in fresh clones.)
5. Run the baseline checks before writing code:

   ```sh
   task check
   ```

> [!NOTE]
> Starters are intentionally minimal and self-contained. They stick to standard project tasks (`format`, `lint`, `test`, `check`, plus a few template-specific commands) and leave out `renovate.json`, personal CLI tools, and AI agent config files so you can opt into those separately when you need them.

## Template options

For full guidance on choosing between templates (including structured metadata for scripts and agents), see [`catalog.yaml`](catalog.yaml).

| Option             | Default        | Applies to                                    | What it controls                                                                                                           |
| :----------------- | :------------- | :-------------------------------------------- | :------------------------------------------------------------------------------------------------------------------------- |
| `template`         | `python-base`  | all                                           | Starter (`python-base`, `python-pkg`, `dlt`, `dbt`, `report`, `jax`, `textual`, `shell`, `rust`, `go`) or `github` overlay |
| `project_name`     | _(required)_   | all starters                                  | Human-readable single-line project name                                                                                    |
| `project_slug`     | _(kebab-case)_ | all starters                                  | Repo, package, or crate slug (must start with a letter for `rust`)                                                         |
| `description`      | `""`           | all starters                                  | Short single-line summary                                                                                                  |
| `package_name`     | _(snake_case)_ | `python-base`, `python-pkg`, `jax`, `textual` | Python import name under `src/` (digit-leading names are prefixed with `pkg_`)                                             |
| `pipeline_name`    | _(snake_case)_ | `dlt`                                         | Default `dlt` pipeline name                                                                                                |
| `dataset_name`     | `raw`          | `dlt`                                         | Default destination schema name (cannot be `warehouse`, `dev`, or equal to `pipeline_name`)                                |
| `dbt_project_name` | _(snake_case)_ | `dbt`                                         | Default `dbt` project and profile name                                                                                     |
| `is_cli`           | `false`        | `python-base`                                 | Adds `[project.scripts]`, a typed `src/<package_name>/cli.py`, and a CLI smoke test                                        |
| `crate_kind`       | `bin`          | `rust`                                        | `bin` (`src/main.rs`, commits `Cargo.lock`) or `lib` (`src/lib.rs`, gitignores `/Cargo.lock`)                              |
| `go_module`        | `project_slug` | `go`                                          | Module path written to `go.mod` (for example `github.com/owner/repo`)                                                      |

## Repository layout

- [`copier.yml`](copier.yml): Template choices and prompt validation. Templates use pure static Jinja (no post-copy `_tasks` or custom extensions), so `copier --trust` is never required.
- [`catalog.yaml`](catalog.yaml): Template index kept in sync with `copier.yml` and `templates/`, and used directly by [`scripts/smoke.sh`](scripts/smoke.sh).
- `templates/`: Individual starters (`python-base`, `python-pkg`, `dlt`, `dbt`, `report`, `jax`, `textual`, `shell`, `rust`, `go`) and the `github` overlay. Each starter keeps a plain `mise.toml` (not `.jinja`) with portable version intent (`"latest"` for dev CLIs, minor selectors for core runtimes); generated projects commit `mise.lock` (and `.mise/locks/` where applicable) for deterministic locked installs.
- [`.github/workflows/ci.yml`](.github/workflows/ci.yml): Runs repo lint checks plus an 11-target smoke test matrix across every template.

## Developing this repository

```sh
# Format tracked files and mise.toml
task format

# Run offline lint, schema, catalog, and workflow checks
task check

# End-to-end smoke tests for every template (including plumb checks)
task smoke
```
