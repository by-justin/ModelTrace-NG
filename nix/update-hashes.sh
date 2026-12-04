#!/usr/bin/env bash
# Recompute the dependency hashes in nix/hashes.json from the current
# go.mod/go.sum and web/pnpm-lock.yaml. Each hash is computed from scratch (a
# store path that already exists would hide a stale hash).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
file=nix/hashes.json
fake=sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
set_hash() { jq --arg k "$1" --arg v "$2" '.[$k] = $v' "$file" > "$file.tmp" && mv "$file.tmp" "$file"; }

for entry in api:api.goModules wasm:wasm.goModules site:site.pnpmDeps; do
  key=${entry%%:*} attr=${entry#*:}
  old=$(jq -r ".$key" "$file")
  set_hash "$key" "$fake"
  log=$(nix build --no-link --print-build-logs ".#$attr" 2>&1 || true)
  new=$(sed -n 's/^ *got: *//p' <<<"$log" | tail -1)
  if [ -z "$new" ]; then
    set_hash "$key" "$old"
    echo "$attr: no hash mismatch reported; build output:" >&2
    tail -20 <<<"$log" >&2
    exit 1
  fi
  set_hash "$key" "$new"
  [ "$new" = "$old" ] && echo "$key: unchanged" || echo "$key: $old -> $new"
done
