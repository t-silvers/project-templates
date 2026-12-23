#!/usr/bin/env bash
# Render a project-templates catalog target into a disposable directory and verify all generated checks.

set -euo pipefail

target="${1:-}"
if [ -z "$target" ]; then
  echo "Usage: $0 <python-base|python-pkg|dlt|dbt|report|jax|textual|shell|rust|go|github>" >&2
  exit 2
fi

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
arbitre_bin=$(mise -C "$repo_root" which arbitre)
yq_bin=$(mise -C "$repo_root" which yq)

# Enforce 1:1 parity across catalog.yaml, copier.yml choices, and templates/* directories.
"$repo_root/scripts/check-catalog.sh"

kind=$(TARGET="$target" "$yq_bin" -r '.templates[] | select(.name == strenv(TARGET)) | .kind' "$repo_root/catalog.yaml")
if [ -z "$kind" ]; then
  echo "Unknown catalog target: $target" >&2
  exit 2
fi

render_from_catalog() {
  local name="$1"
  local out_dir="$2"
  shift 2
  local args=()
  while IFS= read -r arg; do
    args+=("$arg")
  done < <(TARGET="$name" "$yq_bin" -r '.templates[] | select(.name == strenv(TARGET)) | .copier_args[]' "$repo_root/catalog.yaml")
  mise -C "$repo_root" exec -- copier copy --defaults --vcs-ref=HEAD "${args[@]}" "$@" "$repo_root" "$out_dir"
}

run_plumb_fail_closed() {
  local name="$1"
  local dir="$2"
  env -u DLT_DATA_DIR -u MISE_ENV mise -C "$repo_root" exec -- plumb mise "$dir"
  env -u DLT_DATA_DIR -u MISE_ENV mise -C "$repo_root" exec -- plumb taskfile "$dir"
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

# Run mise inside a generated project without inheriting host global config or parent mise.toml files.
# MISE_DATA_DIR and MISE_CACHE_DIR stay shared with the host/CI runner so pre-installed tools (including
# uv for `mise lock` on pypi: tools) and download caches are reused across checks.
run_isolated_mise() {
  local state_dir="$1"
  shift
  env -u DLT_DATA_DIR -u MISE_ENV \
    CI=1 \
    MISE_CEILING_PATHS="$tmp" \
    MISE_CONFIG_DIR="$mise_config_dir" \
    MISE_GLOBAL_CONFIG_FILE="$mise_global_config" \
    MISE_STATE_DIR="$state_dir" \
    MISE_TRUSTED_CONFIG_PATHS="$tmp" \
    mise "$@"
}

run_generated_checks() {
  local dir="$1"
  local state_dir="$2"
  local mode="${3:-install}"
  (
    cd -- "$dir"
    if [ "$mode" = "lock" ]; then
      run_isolated_mise "$state_dir" lock --platform linux-x64,macos-arm64
      run_isolated_mise "$state_dir" install --locked
    else
      run_isolated_mise "$state_dir" install
    fi
    if [ -f pyproject.toml ]; then
      run_isolated_mise "$state_dir" exec -- uv lock
      run_isolated_mise "$state_dir" exec -- uv sync --locked
    fi
    run_isolated_mise "$state_dir" exec -- task check
  )
}

tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mise_config_dir="$tmp/mise-config"
mise_global_config="$tmp/mise-global.toml"
mkdir -p "$mise_config_dir"
: >"$mise_global_config"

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

  # Verify github overlay composes cleanly onto rendered python-base, shell, rust, and go starters.
  for base in python-base shell rust go; do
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
    run_generated_checks "$combo" "$tmp/mise-state-$base" lock
    (
      cd -- "$combo"
      test ! -e renovate.json
      test -f mise.lock
      if [ "$base" = "python-base" ]; then
        test -d .mise/locks/pypi-check-jsonschema
        grep -qx '.*: text: unset' < <(git check-attr text .mise/locks/pypi-check-jsonschema/x/uv.lock)
      else
        test ! -e .mise/locks
      fi
      "$arbitre_bin" -c "$repo_root/.github/arbitre.yaml"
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
    test ! -e "$dest/src/smoke_base/cli.py"
    test ! -e "$dest/tests/test_cli.py"
    if grep -q '^\[project\.scripts\]' "$dest/pyproject.toml"; then
      echo "python-base default (is_cli=false) must not emit [project.scripts]" >&2
      exit 1
    fi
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
  rust)
    test -f "$dest/mise.toml"
    test -f "$dest/Cargo.toml"
    test -f "$dest/deny.toml"
    test -f "$dest/Taskfile.yml"
    test -f "$dest/src/main.rs"
    test ! -e "$dest/src/lib.rs"
    grep -qx 'resolver = "3"' "$dest/Cargo.toml"
    grep -qx 'publish = false' "$dest/Cargo.toml"
    grep -qx '\[profile\.dist\]' "$dest/Cargo.toml"
    if grep -Eq 'python|uv|pypi:' "$dest/mise.toml"; then
      echo "rust starter mise.toml must remain Python-free" >&2
      exit 1
    fi
    if grep -qx '/Cargo\.lock' "$dest/.gitignore"; then
      echo "rust bin starter .gitignore must not ignore /Cargo.lock" >&2
      exit 1
    fi
    ;;
  go)
    test -f "$dest/mise.toml"
    test -f "$dest/go.mod"
    test -f "$dest/Taskfile.yml"
    test -f "$dest/main.go"
    test -f "$dest/main_test.go"
    grep -qx 'module smoke-go' "$dest/go.mod"
    if grep -Eq 'python|uv|pypi:' "$dest/mise.toml"; then
      echo "go starter mise.toml must remain Python-free" >&2
      exit 1
    fi
    ;;
esac

git init -q "$dest"
git -C "$dest" add -A
git -C "$dest" -c user.name=smoke -c user.email=smoke@example.com commit -q -m "init"
run_generated_checks "$dest" "$tmp/mise-state"

(
  cd -- "$dest"
  case "$target" in
    python-pkg)
      run_isolated_mise "$tmp/mise-state" exec -- task build
      test -n "$(find dist -name '*.whl' -print -quit)"
      test -n "$(find dist -name '*.tar.gz' -print -quit)"
      ;;
    dlt)
      run_isolated_mise "$tmp/mise-state" -E dev exec -- python -c '
import os
assert os.environ["DLT_DATA_DIR"].endswith("/data/scratch"), os.environ["DLT_DATA_DIR"]
assert os.environ["DLT_LOCAL_DIR"].endswith("/data/scratch"), os.environ["DLT_LOCAL_DIR"]
assert os.environ["PIPELINES__SMOKE_DLT__REFRESH"] == "drop_sources"
'
      ;;
    dbt)
      run_isolated_mise "$tmp/mise-state" -E dev exec -- python -c '
import os
assert os.environ["DBT_DUCKDB_PATH"].endswith("/data/scratch/dev.duckdb"), os.environ["DBT_DUCKDB_PATH"]
assert os.environ["DBT_TARGET"] == "dev"
'
      ;;
    report)
      run_isolated_mise "$tmp/mise-state" exec -- task notebook:export
      test -f build/report.html
      test -f build/manuscript.md
      test -f build/manuscript.tex
      test -f build/manuscript.pdf
      run_isolated_mise "$tmp/mise-state" exec -- task paper:clean
      test ! -e build/manuscript.pdf
      test ! -e build/manuscript.tex
      test ! -e build/manuscript.md
      test -f build/report.html
      ;;
    jax)
      run_isolated_mise "$tmp/mise-state" exec -- task build
      test -n "$(find dist -name '*.whl' -print -quit)"
      test -n "$(find dist -name '*.tar.gz' -print -quit)"
      run_isolated_mise "$tmp/mise-state" exec -- python -c '
import os
assert os.environ["JAX_ENABLE_X64"] == "true", os.environ["JAX_ENABLE_X64"]
assert os.environ["JAX_COMPILATION_CACHE_DIR"].endswith("/.local/jax-cache")
'
      ;;
    textual)
      test -x .venv/bin/smoke-textual
      ;;
    rust)
      test -f Cargo.lock
      pkg_files=$(run_isolated_mise "$tmp/mise-state" exec -- cargo package --list --allow-dirty --offline)
      grep -qx 'Cargo.toml' <<<"$pkg_files"
      grep -qx 'Cargo.lock' <<<"$pkg_files"
      grep -qx 'README.md' <<<"$pkg_files"
      grep -qx 'src/main.rs' <<<"$pkg_files"
      if grep -Eq '^(Taskfile\.yml|mise\.toml|deny\.toml)$' <<<"$pkg_files"; then
        echo "rust bin cargo package must exclude Taskfile.yml, mise.toml, and deny.toml" >&2
        exit 1
      fi
      ;;
    go)
      run_isolated_mise "$tmp/mise-state" exec -- go build .
      test -x ./smoke-go
      ;;
  esac
  # Ensure generated build/test/cache artifacts are fully covered by .gitignore.
  case "$target" in
    rust)
      dirty=$(git status --porcelain | grep -v '^?? Cargo\.lock$' || true)
      ;;
    go | shell)
      dirty=$(git status --porcelain || true)
      ;;
    *)
      dirty=$(git status --porcelain | grep -v '^?? uv\.lock$' || true)
      ;;
  esac
  if [ -n "$dirty" ]; then
    echo "Unexpected untracked or modified files after checks in $target:" >&2
    printf '%s\n' "$dirty" >&2
    exit 1
  fi
)

# Verify structural toggle variants on python-base (is_cli=true), rust (crate_kind=lib), and go (custom go_module).
if [ "$target" = "python-base" ]; then
  cli_dest="$tmp/python-base-cli"
  render_from_catalog python-base "$cli_dest" -d is_cli=true
  test -f "$cli_dest/src/smoke_base/cli.py"
  test -f "$cli_dest/tests/test_cli.py"
  grep -q '^\[project\.scripts\]' "$cli_dest/pyproject.toml"
  grep -qx 'smoke-base = "smoke_base.cli:main"' "$cli_dest/pyproject.toml"
  git init -q "$cli_dest"
  git -C "$cli_dest" add -A
  git -C "$cli_dest" -c user.name=smoke -c user.email=smoke@example.com commit -q -m "init"
  run_generated_checks "$cli_dest" "$tmp/mise-state-python-base-cli"
  (
    cd -- "$cli_dest"
    test -x .venv/bin/smoke-base
    .venv/bin/smoke-base
    UV_OFFLINE=1 run_isolated_mise "$tmp/mise-state-python-base-cli" exec -- task test
    dirty=$(git status --porcelain | grep -v '^?? uv\.lock$' || true)
    if [ -n "$dirty" ]; then
      echo "Unexpected untracked or modified files after checks in python-base (is_cli=true):" >&2
      printf '%s\n' "$dirty" >&2
      exit 1
    fi
  )
  run_plumb_fail_closed python-base "$cli_dest"
fi

if [ "$target" = "rust" ]; then
  lib_dest="$tmp/rust-lib"
  render_from_catalog rust "$lib_dest" -d crate_kind=lib -d 'description=Edge "Quoted" \path'
  test -f "$lib_dest/Cargo.toml"
  test -f "$lib_dest/deny.toml"
  test -f "$lib_dest/src/lib.rs"
  test ! -e "$lib_dest/src/main.rs"
  grep -qx 'resolver = "3"' "$lib_dest/Cargo.toml"
  grep -qx 'publish = false' "$lib_dest/Cargo.toml"
  if grep -qx '\[profile\.dist\]' "$lib_dest/Cargo.toml"; then
    echo "rust lib Cargo.toml must not emit [profile.dist]" >&2
    exit 1
  fi
  grep -qx '/Cargo\.lock' "$lib_dest/.gitignore"
  git init -q "$lib_dest"
  git -C "$lib_dest" add -A
  git -C "$lib_dest" -c user.name=smoke -c user.email=smoke@example.com commit -q -m "init"
  run_generated_checks "$lib_dest" "$tmp/mise-state-rust-lib"
  (
    cd -- "$lib_dest"
    pkg_files=$(run_isolated_mise "$tmp/mise-state-rust-lib" exec -- cargo package --list --allow-dirty --offline)
    grep -qx 'Cargo.toml' <<<"$pkg_files"
    grep -qx 'README.md' <<<"$pkg_files"
    grep -qx 'src/lib.rs' <<<"$pkg_files"
    if grep -Eq '^(Taskfile\.yml|mise\.toml|deny\.toml)$' <<<"$pkg_files"; then
      echo "rust lib cargo package must exclude Taskfile.yml, mise.toml, and deny.toml" >&2
      exit 1
    fi
    dirty=$(git status --porcelain || true)
    if [ -n "$dirty" ]; then
      echo "Unexpected untracked or modified files after checks in rust (crate_kind=lib):" >&2
      printf '%s\n' "$dirty" >&2
      exit 1
    fi
  )
  run_plumb_fail_closed rust "$lib_dest"
fi

if [ "$target" = "go" ]; then
  mod_dest="$tmp/go-mod"
  render_from_catalog go "$mod_dest" -d go_module=github.com/example/custom-go
  grep -qx 'module github.com/example/custom-go' "$mod_dest/go.mod"
  git init -q "$mod_dest"
  git -C "$mod_dest" add -A
  git -C "$mod_dest" -c user.name=smoke -c user.email=smoke@example.com commit -q -m "init"
  run_generated_checks "$mod_dest" "$tmp/mise-state-go-mod"
  (
    cd -- "$mod_dest"
    run_isolated_mise "$tmp/mise-state-go-mod" exec -- go build .
    test -x ./custom-go
    dirty=$(git status --porcelain || true)
    if [ -n "$dirty" ]; then
      echo "Unexpected untracked or modified files after checks in go (custom go_module):" >&2
      printf '%s\n' "$dirty" >&2
      exit 1
    fi
  )
  run_plumb_fail_closed go "$mod_dest"
fi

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
  run_generated_checks "$edge" "$tmp/mise-state-$target-edge"
fi

run_plumb_fail_closed "$target" "$dest"
