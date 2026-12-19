// Run the owning suites. Compatibility is determined by the data they can read and restore.
import { execFileSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'

const root = fileURLToPath(new URL('../', import.meta.url))
for (const file of [
  'test_user_data_rdb.cjs',
  'test_reader_preference_mutation_owner.cjs',
  'test_source_settings_cache.cjs',
  'test_source_install_worker.cjs',
  'test_source_required_offline.cjs',
  'test_tracker_progress_sync.cjs',
  'test_backup_local_storage.cjs',
  'check_backup_settings.cjs',
]) {
  execFileSync(process.execPath, ['scripts/' + file], { cwd: root, stdio: 'inherit' })
}
