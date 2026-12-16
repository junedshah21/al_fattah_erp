#!/usr/bin/env python3
"""Build an offline QA candidate, never a validated production release."""
import argparse
import hashlib
import json
import re
import tempfile
import zipfile
from pathlib import Path

APP = Path('apex/aferp-configuration')
DB = Path('src/database')
REQUIRED = {0, 1, 1000, 9100, 9101, 9102, 9103, 9104, 9105, 9110,
            9111, 9112, 9113, 9130, 9200, 9210, 9300, 9900, 9999,
            8000, *range(1010, 1580, 10), *range(8010, 8210, 10)}
STAGES = ('generated', 'install', 'packages', 'seed', 'tests')


def build(root, output):
    root, output = Path(root).resolve(), Path(output).resolve()
    if output.exists():
        raise ValueError('Output already exists; use a new candidate directory.')
    app = root / APP
    if not (app / 'application.apx').is_file():
        raise ValueError('Application source missing; regenerate first.')
    ids = []
    for p in (app / 'pages').glob('*.apx'):
        m = re.fullmatch(r'p(\d{5})-.+\.apx', p.name)
        if m:
            ids.append(int(m[1]))
    if len(set(ids)) != len(ids):
        raise ValueError('Duplicate APEX page IDs.')
    if REQUIRED - set(ids):
        raise ValueError(f'Missing generated pages: {sorted(REQUIRED - set(ids))}')
    files = []
    for stage in STAGES:
        sql = sorted((root / DB / stage).glob('*.sql'))
        if not sql:
            raise ValueError(f'Missing SQL stage: {stage}')
        files.extend((p, str(p.relative_to(root / DB))) for p in sql)
    app_files = sorted(p for p in app.rglob('*') if p.is_file())
    for p in [*(p for p, _ in files), *app_files]:
        if p.is_symlink() or not p.resolve().is_relative_to(root):
            raise ValueError('Unsafe source path.')
    output.mkdir(parents=True)
    zip_path = output / 'AL_FATTAH_ERP_CONFIGURATION_QA_CANDIDATE.zip'
    with zipfile.ZipFile(zip_path, 'w', compression=zipfile.ZIP_DEFLATED) as z:
        for p in app_files:
            z.writestr(str(p.relative_to(app)).replace('\\', '/'), p.read_bytes())
    for p, name in files:
        dest = output / 'database' / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(p.read_bytes())
    manifest = {
        'status': 'QA_CANDIDATE_UNVALIDATED',
        'page_count': len(ids),
        'configuration_entry_pages': 57,
        'platform_range_pages': sum(8000 <= i < 9000 for i in ids),
        'warnings': [
            'Source packaging only; SQLcl validation, ZIP import and Oracle runtime tests are required.',
            'SQL files are grouped source files, not an executable installation sequence.',
            'Contains development test APIs and scripts; do not install in production.',
            'Use an isolated disposable schema; never overwrite the existing ERP.',
            'No real emails, payments, paid AI or destructive jobs may be enabled.'
        ],
        'sha256': {str(p.relative_to(output)): hashlib.sha256(p.read_bytes()).hexdigest()
                   for p in sorted(output.rglob('*')) if p.is_file()}
    }
    (output / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
    return manifest


def self_test():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / 'repo'
        app = root / APP
        (app / 'pages').mkdir(parents=True)
        (app / 'application.apx').write_text('fixture')
        for i in REQUIRED:
            (app / 'pages' / f'p{i:05d}-fixture.apx').write_text('fixture')
        for stage in STAGES:
            p = root / DB / stage / 'fixture.sql'
            p.parent.mkdir(parents=True)
            p.write_text('-- fixture')
        out = Path(tmp) / 'out'
        m = build(root, out)
        assert m['page_count'] == len(REQUIRED)
        with zipfile.ZipFile(out / 'AL_FATTAH_ERP_CONFIGURATION_QA_CANDIDATE.zip') as z:
            assert 'application.apx' in z.namelist() and z.testzip() is None
        assert all(hashlib.sha256((out / p).read_bytes()).hexdigest() == h
                   for p, h in m['sha256'].items())
        try:
            build(root, out)
        except ValueError:
            pass
        else:
            raise AssertionError('Existing output not rejected')
        (app / 'pages/p08000-fixture.apx').unlink()
        try:
            build(root, Path(tmp) / 'missing')
        except ValueError:
            pass
        else:
            raise AssertionError('Missing dashboard not rejected')
    print('5 QA packaging fixture checks passed')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=Path('.'))
    parser.add_argument('--output', type=Path)
    parser.add_argument('--self-test', action='store_true')
    args = parser.parse_args()
    if args.self_test:
        self_test()
    elif args.output:
        print(json.dumps(build(args.root, args.output), indent=2))
    else:
        parser.error('--output is required unless --self-test is used')
