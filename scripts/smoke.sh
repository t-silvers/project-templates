#!/usr/bin/env bash
# Render a project-templates catalog target into a disposable directory and verify all generated checks.

set -euo pipefail

target="${1:-}"
if [ -z "$target" ]; then
  echo "Usage: $0 <python-base|python-pkg|dlt|dbt|report|jax|textual|shell|github>" >&2
  exit 2
fi

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
jactionlint_bin=$(mise -C "$repo_root" which jactionlint)
zizmor_bin=$(mise -C "$repo_root" which zizmor)
yq_bin=$(mise -C "$repo_root" which yq)

# Enforce 1:1 parity between catalog.yaml entries and copier.yml template choices.
catalog_names=$("$yq_bin" -r '.templates[].name' "$repo_root/catalog.yaml" | sort)
copier_choices=$("$yq_bin" -r '.template.choices[]' "$repo_root/copier.yml" | sort)
if [ "$catalog_names" != "$copier_choices" ]; then
  echo "catalog.yaml and copier.yml template lists drifted!" >&2
  diff -u <(printf '%s\n' "$catalog_names") <(printf '%s\n' "$copier_choices") >&2 || true
  exit 1
fi

kind=$(TARGET="$target" "$yq_bin" -r '.templates[] | select(.name == strenv(TARGET)) | .kind' "$repo_root/catalog.yaml")
if [ -z "$kind" ]; then
  echo "Unknown catalog target: $target" >&2
  exit 2
fi

render_from_catalog() {
  local name="$1"
  local out_dir="$2"
  local args=()
  while IFS= read -r arg; do
    args+=("$arg")
  done < <(TARGET="$name" "$yq_bin" -r '.templates[] | select(.name == strenv(TARGET)) | .copier_args[]' "$repo_root/catalog.yaml")
  mise -C "$repo_root" exec -- copier copy --defaults --vcs-ref=HEAD "${args[@]}" "$repo_root" "$out_dir"
}

run_plumb_fail_closed() {
  local name="$1"
  local dir="$2"
  env -u DLT_DATA_DIR -u MISE_ENV mise -C "$repo_root" exec -- plumb mise "$dir"
  case "$name" in
    python-base | python-pkg | jax | textual)
      env -u DLT_DATA_DIR -u MISE_ENV mise -C "$repo_root" exec -- plumb python "$dir"
      ;;
    dlt)
      env -u DLT_DATA_DIR -u MISE_ENV mise -C "$repo_root" exec -- plumb dlt "$dir"
      env -u DLT_DATA_DIR -u MISE_ENV mise -C "$repo_root" exec -- plumb python "$dir"
      ;;
    dbt)
      env -u DLT_DATA_DIR -u MISE_ENV mise -C "$repo_root" exec -- plumb dbt "$dir"
      ;;
    report)
      env -u DLT_DATA_DIR -u MISE_ENV mise -C "$repo_root" exec -- plumb python "$dir"
      env -u DLT_DATA_DIR -u MISE_ENV mise -C "$repo_root" exec -- plumb report "$dir"
      ;;
  esac
}

run_generated_checks() {
  local dir="$1"
  local state_dir="$2"
  local trusted_root="$3"
  (
    cd -- "$dir"
    env -u DLT_DATA_DIR -u MISE_ENV MISE_STATE_DIR="$state_dir" MISE_TRUSTED_CONFIG_PATHS="$trusted_root" mise install
    if [ -f pyproject.toml ]; then
      env -u DLT_DATA_DIR -u MISE_ENV MISE_STATE_DIR="$state_dir" MISE_TRUSTED_CONFIG_PATHS="$trusted_root" mise exec -- uv lock
      env -u DLT_DATA_DIR -u MISE_ENV MISE_STATE_DIR="$state_dir" MISE_TRUSTED_CONFIG_PATHS="$trusted_root" mise exec -- uv sync --locked
    fi
    env -u DLT_DATA_DIR -u MISE_ENV MISE_STATE_DIR="$state_dir" MISE_TRUSTED_CONFIG_PATHS="$trusted_root" mise exec -- task check
  )
}

tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

dest="$tmp/$target"
render_from_catalog "$target" "$dest"

test ! -e "$dest/.copier-answers.yml"
test ! -e "$dest/AGENTS.md"
test ! -e "$dest/openspec"
test ! -e "$dest/apm.yml"
test ! -e "$dest/biome.json"
test ! -e "$dest/docs"
test ! -e "$dest/ARCHITECTURE.md"

if [ "$kind" = "overlay" ]; then
  # Verify overlay renders standalone with zero extra -d args and matches catalog files_created.
  while IFS= read -r f; do
    test -f "$dest/$f"
  done < <(TARGET="$target" "$yq_bin" -r '.templates[] | select(.name == strenv(TARGET)) | .files_created[]' "$repo_root/catalog.yaml")

  # Verify github overlay composes cleanly onto rendered python-base and shell starters.
  for base in python-base shell; do
    combo="$tmp/combo-$base"
    render_from_catalog "$base" "$combo"
    while IFS= read -r f; do
      test ! -e "$combo/$f"
    done < <(TARGET="$target" "$yq_bin" -r '.templates[] | select(.name == strenv(TARGET)) | .files_created[]' "$repo_root/catalog.yaml")
    render_from_catalog "$target" "$combo"
    while IFS= read -r f; do
      test -f "$combo/$f"
    done < <(TARGET="$target" "$yq_bin" -r '.templates[] | select(.name == strenv(TARGET)) | .files_created[]' "$repo_root/catalog.yaml")
    git init -q "$combo"
    run_generated_checks "$combo" "$tmp/mise-state-$base" "$tmp"
    (
      cd -- "$combo"
      test ! -e renovate.json
      "$jactionlint_bin"
      "$zizmor_bin" --offline .
    )
    run_plumb_fail_closed "$base" "$combo"
  done
  exit 0
fi

# Starter-specific layout assertions.
test ! -e "$dest/renovate.json"
test ! -e "$dest/.github"
test ! -e "$dest/.gitattributes"
test ! -e "$dest/mise.local.toml"

case "$target" in
  python-base)
    test -f "$dest/mise.toml"
    test -f "$dest/pyproject.toml"
    test -f "$dest/Taskfile.yml"
    ;;
  python-pkg)
    test -f "$dest/mise.toml"
    test -f "$dest/pyproject.toml"
    test -f "$dest/Taskfile.yml"
    test -f "$dest/src/smoke_pkg/py.typed"
    ;;
  dlt)
    test ! -e "$dest/__init__.py"
    test ! -e "$dest/.dlt/secrets.toml"
    test -f "$dest/.dlt/config.toml"
    test -f "$dest/.dlt/secrets.toml.example"
    test -f "$dest/mise.toml"
    test -f "$dest/mise.dev.toml"
    test -f "$dest/pipeline.py"
    test -f "$dest/sources/__init__.py"
    ;;
  dbt)
    test -f "$dest/mise.toml"
    test -f "$dest/mise.dev.toml"
    test -f "$dest/dbt_project.yml"
    test -f "$dest/profiles.yml"
    test -f "$dest/models/example/smoke_model.sql"
    test -f "$dest/models/example/schema.yml"
    ;;
  report)
    test -f "$dest/mise.toml"
    test -f "$dest/pyproject.toml"
    test -f "$dest/Taskfile.yml"
    test -f "$dest/notebooks/report.py"
    test -f "$dest/paper/_quarto.yml"
    test -f "$dest/paper/manuscript.qmd"
    test -f "$dest/paper/references.bib"
    ;;
  jax)
    test -f "$dest/mise.toml"
    test -f "$dest/pyproject.toml"
    test -f "$dest/Taskfile.yml"
    test -f "$dest/src/smoke_jax/core.py"
    test -f "$dest/src/smoke_jax/py.typed"
    ;;
  textual)
    test -f "$dest/mise.toml"
    test -f "$dest/pyproject.toml"
    test -f "$dest/Taskfile.yml"
    test -f "$dest/src/smoke_textual/app.py"
    ;;
  shell)
    test -f "$dest/mise.toml"
    test -x "$dest/bin/smoke-shell"
    test -f "$dest/tests/smoke.bats"
    if grep -Eq 'python|uv|pypi:' "$dest/mise.toml"; then
      echo "shell starter mise.toml must remain Python-free" >&2
      exit 1
    fi
    ;;
esac

git init -q "$dest"
git -C "$dest" add -A
git -C "$dest" -c user.name=smoke -c user.email=smoke@example.com commit -q -m "init"
run_generated_checks "$dest" "$tmp/mise-state" "$tmp"

(
  cd -- "$dest"
  case "$target" in
    python-pkg)
      env MISE_STATE_DIR="$tmp/mise-state" MISE_TRUSTED_CONFIG_PATHS="$tmp" mise exec -- task build
      test -n "$(find dist -name '*.whl' -print -quit)"
      test -n "$(find dist -name '*.tar.gz' -print -quit)"
      ;;
    dlt)
      env MISE_STATE_DIR="$tmp/mise-state" MISE_TRUSTED_CONFIG_PATHS="$tmp" mise -E dev exec -- python -c '
import os
assert os.environ["DLT_DATA_DIR"].endswith("/data/scratch"), os.environ["DLT_DATA_DIR"]
assert os.environ["DLT_LOCAL_DIR"].endswith("/data/scratch"), os.environ["DLT_LOCAL_DIR"]
assert os.environ["PIPELINES__SMOKE_DLT__REFRESH"] == "drop_sources"
'
      ;;
    dbt)
      env MISE_STATE_DIR="$tmp/mise-state" MISE_TRUSTED_CONFIG_PATHS="$tmp" mise -E dev exec -- python -c '
import os
assert os.environ["DBT_DUCKDB_PATH"].endswith("/data/scratch/dev.duckdb"), os.environ["DBT_DUCKDB_PATH"]
assert os.environ["DBT_TARGET"] == "dev"
'
      ;;
    report)
      env MISE_STATE_DIR="$tmp/mise-state" MISE_TRUSTED_CONFIG_PATHS="$tmp" mise exec -- task notebook:export
      test -f build/report.html
      test -f build/manuscript.md
      test -f build/manuscript.tex
      test -f build/manuscript.pdf
      env MISE_STATE_DIR="$tmp/mise-state" MISE_TRUSTED_CONFIG_PATHS="$tmp" mise exec -- task paper:clean
      test ! -e build/manuscript.pdf
      test ! -e build/manuscript.tex
      test ! -e build/manuscript.md
      test -f build/report.html
      ;;
    jax)
      env MISE_STATE_DIR="$tmp/mise-state" MISE_TRUSTED_CONFIG_PATHS="$tmp" mise exec -- task build
      test -n "$(find dist -name '*.whl' -print -quit)"
      test -n "$(find dist -name '*.tar.gz' -print -quit)"
      env MISE_STATE_DIR="$tmp/mise-state" MISE_TRUSTED_CONFIG_PATHS="$tmp" mise exec -- python -c '
import os
assert os.environ["JAX_ENABLE_X64"] == "true", os.environ["JAX_ENABLE_X64"]
assert os.environ["JAX_COMPILATION_CACHE_DIR"].endswith("/.local/jax-cache")
'
      ;;
    textual)
      test -x .venv/bin/smoke-textual
      ;;
  esac
  # Ensure generated build/test/cache artifacts are fully covered by .gitignore (only uv.lock may be untracked).
  dirty=$(git status --porcelain | grep -v '^?? uv\.lock$' || true)
  if [ -n "$dirty" ]; then
    echo "Unexpected untracked or modified files after checks in $target:" >&2
    printf '%s\n' "$dirty" >&2
    exit 1
  fi
)

# Verify special-character escaping (quotes, LaTeX metacharacters) on report and textual starters.
if [ "$target" = "report" ] || [ "$target" = "textual" ]; then
  edge="$tmp/$target-edge"
  # shellcheck disable=SC2016
  mise -C "$repo_root" exec -- copier copy --defaults --vcs-ref=HEAD \
    -d "template=$target" \
    -d 'project_name=R&D_2026 "Quoted" Bob'\''s 95% #1 ~^ {v2}' \
    -d 'description=Edge $10 & 50% #2 _test_ \path {ok}' \
    "$repo_root" "$edge"
  git init -q "$edge"
  run_generated_checks "$edge" "$tmp/mise-state-$target-edge" "$tmp"
fi

run_plumb_fail_closed "$target" "$dest"
