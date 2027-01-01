#!/usr/bin/env bash
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

bash scripts/check-public-build-profile.sh --head
python3 scripts/check_release_notes.py
python3 scripts/check_i18n_duplicates.py

if [[ -z "${KOMA_TYPESCRIPT_PATH:-}" && -n "${COMMANDLINE_TOOLS_HOME:-}" ]]; then
  compiler_package="$(find "$COMMANDLINE_TOOLS_HOME" -path '*/node_modules/typescript/package.json' -print -quit)"
  if [[ -z "$compiler_package" ]]; then
    echo 'release preflight: TypeScript was not found in COMMANDLINE_TOOLS_HOME' >&2
    exit 1
  fi
  export KOMA_TYPESCRIPT_PATH="$(dirname "$compiler_package")"
fi

node scripts/check_source_specialization.cjs
node --test scripts/test_source_settings_cache.cjs scripts/test_source_settings_v2.cjs

# Each group owns its temporary stores. Wait for every group and propagate
# failures even when another process finishes successfully afterwards.
node --test scripts/test_backup_local_storage.cjs &
files_pid=$!
node --test scripts/test_device_sync.cjs scripts/test_device_sync_journal.cjs scripts/test_library_modern_dock.cjs &
sync_pid=$!
(
  node scripts/check_backup_settings.cjs
  node --test scripts/test_backup_parity_gate.cjs
) &
settings_pid=$!
(
  node scripts/check_backup_roundtrip_parity.cjs
  node scripts/test_backup_task_state.cjs
) &
parity_pid=$!
result=0
for pid in "$files_pid" "$sync_pid" "$settings_pid" "$parity_pid"; do
  wait "$pid" || result=1
done
exit "$result"
