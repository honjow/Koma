"""Exercise retention against real files in a disposable repository root."""
import importlib.util
import json
import os
from pathlib import Path
import sqlite3
import tempfile
import time
import unittest
import zipfile

spec = importlib.util.spec_from_file_location('retention', Path(__file__).with_name('prune-validation-artifacts.py'))
retention = importlib.util.module_from_spec(spec)
spec.loader.exec_module(retention)


class RetentionTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        retention.ROOT = Path(temp.name).resolve()
        retention.OUTPUTS = self.output = retention.ROOT / '.hvigor' / 'outputs'

    def file(self, name, content=b'data'):
        path = self.output / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)
        return path

    def age(self, path, days=3):
        old = time.time() - days * retention.DAY
        os.utime(path, (old, old))
        return path

    def test_only_finished_performance_data_and_expired_app_builds(self):
        for name in ['old-test.hap', 'fresh.hap', 'rollback.hap', 'release-v1/app.hap', 'open.hap']:
            path = self.file(name)
            with zipfile.ZipFile(path, 'w') as package:
                package.writestr('module.json', '{"app":{"bundleName":"com.honjow.koma"}}')
            if name != 'fresh.hap':
                self.age(path)
        self.age(self.file('koma-user-data.db'))
        for folder, status in [('ok', 'completed'), ('incomplete', 'failed'), ('busy', 'completed')]:
            manifest = {'status': status, 'trace': {'path': 'trace.htrace'}}
            self.age(self.file(f'{folder}/run-metadata.json', json.dumps(manifest).encode()))
            self.age(self.file(f'{folder}/trace.htrace'))
        trace = self.output / 'ok/trace.htrace'
        trace_link = trace.with_name('trace-b1.htrace')
        os.link(trace, trace_link)
        self.age(self.file('busy/trace.db', b'not profiler data'))
        db = self.file('ok/profiler/trace.db', b'')
        conn = sqlite3.connect(db)
        for name in ['frame_slice', 'trace_config', 'sched_slice', 'callstack']:
            conn.execute(f'CREATE TABLE {name}(id INTEGER)')
        conn.close()
        self.age(db)
        expected = [trace, trace_link, db, self.output / 'old-test.hap']
        before = {p for p in self.output.rglob('*') if p.is_file()}
        opened = {self.output / 'open.hap'}
        preview = retention.prune(False, 14, opened)
        self.assertTrue(all(p.exists() for p in expected))
        self.assertEqual(preview['byType']['trace']['allocatedBytes'], trace.stat().st_blocks * 512)
        result = retention.prune(True, 14, opened)
        self.assertEqual(preview['byType'], result['byType'])
        self.assertEqual({p for p in before if not p.exists()}, set(expected))
        self.assertEqual(retention.prune(True, 14, opened)['files'], 0)

    def test_budget_evicts_whole_oldest_batches_only_with_local_source(self):
        def batch(name, ext, age):
            self.file(name + '/movie.mp4')
            self.file(name + '/decoded/summary.txt', b'input=movie.mp4\n')
            self.file(name + '/decoded/frame-timeline.tsv')
            return [self.age(self.file(f'{name}/decoded/frames/frame_{i:06}.{ext}', b'a' * 8192), age)
                    for i in range(2)]
        oldest = batch('old', 'png', 15)
        excess = batch('extra', 'webp', 7)
        recent = batch('recent', 'webp', 1)
        busy = batch('active', 'png', 10)
        orphan = batch('orphan', 'png', 16)
        (self.output / 'orphan/movie.mp4').unlink()
        external = retention.ROOT / 'external.mp4'
        external.write_bytes(b'video')
        (self.output / 'orphan/movie.mp4').symlink_to(external)
        limit = sum(p.stat().st_blocks * 512 for p in busy + recent)
        retention.prune(True, 14, {busy[1]}, limit)
        self.assertTrue(all(not p.exists() for p in oldest + excess))
        self.assertTrue(all(p.exists() for p in recent + busy + orphan))
        self.assertTrue((self.output / 'extra/movie.mp4').exists())
        self.assertTrue((self.output / 'extra/decoded/frame-timeline.tsv').exists())


if __name__ == '__main__':
    unittest.main()
