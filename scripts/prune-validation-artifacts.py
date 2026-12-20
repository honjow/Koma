#!/usr/bin/env python3
"""Expire Koma validation builds, finished performance runs and reproducible frame batches."""
import argparse
from collections import Counter
import json
import os
from pathlib import Path
import re
import sqlite3
import stat
import subprocess
import time
import zipfile

ROOT = Path(__file__).resolve().parents[1]
OUTPUTS = ROOT / '.hvigor' / 'outputs'
DAY = 86400
FRAME_BUDGET = 8 * 1024 ** 3
FRAME_NAME = re.compile(r'frame_\d+\.(?:png|webp)')
# Recovery copies are not disposable builds. Keep release and backup directories out of traversal.
PROTECTED = re.compile(r'^(?:release(?:-v?\d.*)?|github-release|published|agc|archives?|backups?|recovery|'
                       r'rollback|restore|original|installed|stock|keep|.*[-_]backup(?:[-_].*)?)$', re.I)
RECOVERY = re.compile(r'original|restore|rollback|backup|recovery|installed|stock|revert|preserve|备份|恢复|原包'
                      r'|^(?:old|baseline|production-current|keep|previous)\.hap$', re.I)


def local_file(path):
    return path.is_file() and path.resolve() == path and path.is_relative_to(OUTPUTS)


def test_package(path):
    if RECOVERY.search(path.name) or not local_file(path):
        return False
    try:
        with zipfile.ZipFile(path) as hap:
            if hap.getinfo('module.json').file_size > 1024 ** 2:
                return False
            return json.loads(hap.read('module.json'))['app']['bundleName'] == 'com.honjow.koma'
    except (OSError, KeyError, ValueError, TypeError, zipfile.BadZipFile, RuntimeError):
        return False


def profiler_database(path):
    # A .db extension or even a trace.db filename cannot identify a disposable database.
    if not local_file(path) or any(Path(str(path) + suffix).exists()
                                   for suffix in ('-wal', '-shm', '-journal')):
        return False
    try:
        db = sqlite3.connect(path.as_uri() + '?mode=ro&immutable=1', uri=True)
        try:
            tables = {row[0] for row in db.execute("SELECT name FROM sqlite_master WHERE type='table'")}
            return {'frame_slice', 'trace_config', 'sched_slice', 'callstack'} <= tables
        finally:
            db.close()
    except sqlite3.Error:
        return False


def performance_files(folder, files, dirs, cutoff, opened):
    metadata = folder / 'run-metadata.json'
    if not local_file(metadata) or metadata.stat().st_mtime >= cutoff:
        return []
    try:
        run = json.loads(metadata.read_bytes())
        if run['status'] != 'completed' or not run['trace']['path'].endswith('.htrace'):
            return []
    except (OSError, KeyError, ValueError, TypeError, AttributeError):
        return []
    # Segment runs can reference their parent trace. Never follow a recorded path to delete it.
    group = [folder / name for name in files if name.endswith('.htrace')]
    for subdir in [folder, *(folder / d for d in dirs)]:
        db = subdir / 'trace.db'
        if db.exists():
            if not profiler_database(db):
                return []
            group.append(db)
            aux = subdir / 'trace.db.ohos.ts'
            if aux.exists():
                group.append(aux)
    if any(not local_file(p) or p in opened or p.stat().st_mtime >= cutoff for p in group):
        return []
    return group


def recording(folder):
    summary = folder / 'summary.txt'
    if not local_file(summary) or not local_file(folder / 'frame-timeline.tsv'):
        return None
    # Previous extractors wrote either input=<path> or "<path> N frames." relative to the run.
    match = re.search(r'^(?:input=(.+\.mp4)$|(.+\.mp4) \d+ frames\.)', summary.read_text(errors='replace'),
                      re.M | re.I)
    if match:
        source = Path(match[1] or match[2])
        for base in (ROOT, folder.parent, folder.parent.parent, folder):
            path = base / source
            if local_file(path) and path.stat().st_size:
                return path
    return None


def candidates(now, days, opened, budget):
    cutoff = now - 2 * DAY
    batches = []
    for parent, dirs, files in os.walk(OUTPUTS):
        folder = Path(parent)
        dirs[:] = [d for d in dirs if not PROTECTED.fullmatch(d)]
        if folder.name == 'frames':
            video = recording(folder.parent)
            if not video:
                continue
            paths = [folder / n for n in files if FRAME_NAME.fullmatch(n)]
            info = [p.lstat() for p in paths]
            if not paths or any(not stat.S_ISREG(s.st_mode) or s.st_nlink != 1 for s in info):
                continue
            last = max(s.st_mtime for s in info)
            size = sum(s.st_blocks * 512 for s in info)
            # A current review can have the movie or just one frame open. Keep the whole sequence.
            busy = video in opened or not opened.isdisjoint(paths) or last >= now - 2 * 3600
            batches.append((last, folder, size, busy, paths))
            continue
        if 'run-metadata.json' in files and ('profiler' in dirs or any(n.endswith('.htrace') for n in files)):
            for path in performance_files(folder, files, dirs, cutoff, opened):
                yield 'trace' if path.suffix == '.htrace' else 'profiler', path
        for name in files:
            if name.lower().endswith('.hap'):
                path = folder / name
                if path not in opened and path.lstat().st_mtime < cutoff and test_package(path):
                    yield 'hap', path

    used = sum(batch[2] for batch in batches)
    for last, folder, size, busy, paths in sorted(batches):
        if not busy and (last < now - days * DAY or used > budget):
            used -= size
            for path in paths:
                yield 'frames', path


def prune(apply, days, opened, budget=FRAME_BUDGET, listing=False):
    if OUTPUTS.resolve() != OUTPUTS:
        raise SystemExit('Refusing a redirected output directory')
    planned = [(kind, p, p.lstat()) for kind, p in candidates(time.time(), days, opened, budget)]
    # HTrace segments sometimes share an inode. Only remove links if all are expired candidates.
    links = Counter((s.st_dev, s.st_ino) for _, _, s in planned)
    by_type = {}
    counted = set()
    last_parent = None
    for kind, path, info in planned:
        key = info.st_dev, info.st_ino
        if info.st_nlink != links[key]:
            continue
        if apply:
            current = path.lstat()
            if (not os.path.samestat(info, current) or not stat.S_ISREG(current.st_mode)
                    or info.st_mtime_ns != current.st_mtime_ns
                    or (path.parent != last_parent and path.parent.resolve() != path.parent)):
                raise SystemExit(f'File changed during cleanup: {path}')
            last_parent = path.parent
            path.unlink()
        if listing:
            print(kind, path.relative_to(OUTPUTS), sep='\t')
        entry = by_type.setdefault(kind, {'files': 0, 'allocatedBytes': 0})
        entry['files'] += 1
        if key not in counted:
            entry['allocatedBytes'] += info.st_blocks * 512
            if info.st_nlink > 1:
                counted.add(key)
    return {'applied': apply, 'files': sum(x['files'] for x in by_type.values()),
            'allocatedBytes': sum(x['allocatedBytes'] for x in by_type.values()), 'byType': by_type}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--days', type=int, default=14, help='maximum age of exported frame batches')
    parser.add_argument('--apply', action='store_true')
    parser.add_argument('--list', action='store_true', help='list each selected file before totals')
    args = parser.parse_args()
    if args.days < 0:
        parser.error('--days must be nonnegative')
    result = subprocess.run(['/usr/sbin/lsof', '-nP', '-Fn'], capture_output=True, text=True, errors='replace')
    if result.returncode or not result.stdout:
        raise SystemExit('Unable to list open files, cleanup skipped')
    opened = {Path(line[1:]) for line in result.stdout.splitlines() if line.startswith('n' + str(OUTPUTS) + '/')}
    print(json.dumps(prune(args.apply, args.days, opened, listing=args.list)))


if __name__ == '__main__':
    main()
