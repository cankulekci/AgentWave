#!/bin/sh
# Renders every CodexWave plugin template and syntax-checks the result:
# TypeScript through `bun build --no-bundle` (transpile only; type-only imports
# are erased, nothing is resolved), Python through `python3 -m py_compile`,
# JSON/YAML through python3. Exits 0 and prints "skipped" for any tool that is
# missing, so CI without bun or python still passes.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
out=$(mktemp -d "${TMPDIR:-/tmp}/codexwave-templates.XXXXXX")
trap 'rm -rf "$out"' EXIT

echo "Rendering templates into $out"
(
  cd "$root"
  CODEXWAVE_RENDER_TEMPLATES_DIR="$out" swift test --jobs 2 \
    --filter 'PluginBridgeTests/testRenderTemplatesForSyntaxCheck' >"$out/swift-test.log" 2>&1 \
    || { cat "$out/swift-test.log"; echo "rendering failed"; exit 1; }
)

status=0

if command -v bun >/dev/null 2>&1; then
  for file in "$out"/*.ts; do
    [ -e "$file" ] || continue
    if bun build --no-bundle --target=node "$file" >"$out/bun.log" 2>&1; then
      echo "ok       $(basename "$file")"
    else
      echo "FAILED   $(basename "$file")"; cat "$out/bun.log"; status=1
    fi
  done
else
  echo "skipped  TypeScript templates (bun not installed)"
fi

if command -v python3 >/dev/null 2>&1; then
  for file in "$out"/*.py; do
    [ -e "$file" ] || continue
    if python3 -m py_compile "$file" >"$out/py.log" 2>&1; then
      echo "ok       $(basename "$file")"
    else
      echo "FAILED   $(basename "$file")"; cat "$out/py.log"; status=1
    fi
  done
  for file in "$out"/*.json; do
    [ -e "$file" ] || continue
    if python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$file" >"$out/json.log" 2>&1; then
      echo "ok       $(basename "$file")"
    else
      echo "FAILED   $(basename "$file")"; cat "$out/json.log"; status=1
    fi
  done
  for file in "$out"/*.yaml; do
    [ -e "$file" ] || continue
    if python3 -c 'import sys
try:
    import yaml
except ImportError:
    print("skipped  (PyYAML not installed)"); sys.exit(0)
yaml.safe_load(open(sys.argv[1]))' "$file" >"$out/yaml.log" 2>&1; then
      echo "ok       $(basename "$file") $(cat "$out/yaml.log")"
    else
      echo "FAILED   $(basename "$file")"; cat "$out/yaml.log"; status=1
    fi
  done
else
  echo "skipped  Python/JSON/YAML templates (python3 not installed)"
fi

exit $status
