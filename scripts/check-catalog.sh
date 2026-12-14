#!/usr/bin/env bash
# Validate catalog.yaml and copier.yml with yq and enforce 1:1 parity across
# catalog.yaml entries, copier.yml template choices, and templates/* directories.

set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
yq_bin=$(mise -C "$repo_root" which yq)

"$yq_bin" -e '.templates | tag == "!!seq" and length > 0' "$repo_root/catalog.yaml" >/dev/null
"$yq_bin" -e '.templates | all_c((.name | tag == "!!str" and length > 0) and (.kind | tag == "!!str" and length > 0) and (.copier_args | tag == "!!seq" and length > 0))' "$repo_root/catalog.yaml" >/dev/null
"$yq_bin" -e '.template.choices | tag == "!!seq" and length > 0' "$repo_root/copier.yml" >/dev/null

catalog_names=$("$yq_bin" -r '.templates[].name' "$repo_root/catalog.yaml" | LC_ALL=C sort)
catalog_unique=$(printf '%s\n' "$catalog_names" | LC_ALL=C sort -u)
if [ "$catalog_names" != "$catalog_unique" ]; then
  echo "Duplicate template names in catalog.yaml!" >&2
  exit 1
fi

copier_choices=$("$yq_bin" -r '.template.choices[]' "$repo_root/copier.yml" | LC_ALL=C sort)
copier_unique=$(printf '%s\n' "$copier_choices" | LC_ALL=C sort -u)
if [ "$copier_choices" != "$copier_unique" ]; then
  echo "Duplicate template choices in copier.yml!" >&2
  exit 1
fi

template_dirs=$(
  for dir in "$repo_root"/templates/*/; do
    [ -d "$dir" ] || continue
    basename -- "$dir"
  done | LC_ALL=C sort
)

if [ "$catalog_names" != "$copier_choices" ]; then
  echo "catalog.yaml and copier.yml template lists drifted!" >&2
  diff -u <(printf '%s\n' "$catalog_names") <(printf '%s\n' "$copier_choices") >&2 || true
  exit 1
fi

if [ "$catalog_names" != "$template_dirs" ]; then
  echo "catalog.yaml and templates/* directories drifted!" >&2
  diff -u <(printf '%s\n' "$catalog_names") <(printf '%s\n' "$template_dirs") >&2 || true
  exit 1
fi
