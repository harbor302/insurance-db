#!/usr/bin/env python3
# Name: Yuhan Ma | NetID: ym3447
# Team: Yuhan Ma and Harbor Liu
"""Reproduce the submitted database, ML outputs and integration without network access."""
from argparse import ArgumentParser
from datetime import datetime, timezone
from importlib import metadata
from pathlib import Path
import hashlib
import json
import platform
import sqlite3
import subprocess
import sys

ROOT = Path(__file__).resolve().parent
REQUIRED = {'numpy': '2.3.5', 'scipy': '1.16.3', 'scikit-learn': '1.7.2',
            'matplotlib': '3.10.7', 'joblib': '1.5.2'}


def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()


def snapshot(root):
    return {p.relative_to(root).as_posix(): sha(p) for p in sorted(root.rglob('*')) if p.is_file()}


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('--input', type=Path, default=ROOT / 'input/part2', help='Immutable extracted Part II input directory')
    parser.add_argument('--output', type=Path, default=ROOT / 'reproduced', help='Directory for regenerated files only')
    parser.add_argument('--check-only', action='store_true', help='Validate packaged paths and dependencies without running computations')
    args = parser.parse_args()
    source, output = args.input.resolve(), args.output.resolve()
    if sys.version_info < (3, 11): parser.error('Python 3.11 or later is required by the pinned ML dependencies.')
    if sqlite3.sqlite_version_info < (3, 37, 0): parser.error('SQLite 3.37 or later is required for STRICT tables.')
    if output == ROOT or output == source or output in source.parents or source in output.parents:
        parser.error('Output must be a separate directory outside the immutable Part II input.')
    sources = ROOT / 'source'
    for name in ['source','input','database','ml','physical','cloud','design','report-assets','validation']:
        protected=(ROOT/name).resolve()
        if output==protected or protected in output.parents or output in protected.parents:
            parser.error('Output overlaps delivered files: '+name+'. Choose a separate reproduction directory.')
    needed = [sources / 'physical/deploy.py', sources / 'physical/physical.sql', sources / 'physical/refresh_summary.py',
              sources / 'ml/run_pipeline.py', sources / 'ml/verify_outputs.py', sources / 'ml/strict_audit.py',
              sources / 'ml/plan_scope.csv',
              sources / 'integrate_analytics.py', source / 'insurance.sqlite', source / 'build_database.py',
              source / 'model/verify_core.py', source / 'lake/collect_lake.py']
    missing = [str(p.relative_to(ROOT)) if p.is_relative_to(ROOT) else str(p) for p in needed if not p.is_file()]
    if missing: parser.error('Missing packaged inputs: ' + ', '.join(missing))
    installed = {}
    problems = []
    for package, expected in REQUIRED.items():
        try: installed[package] = metadata.version(package)
        except metadata.PackageNotFoundError:
            problems.append(f'{package} is missing'); continue
        if installed[package] != expected: problems.append(f'{package}: found {installed[package]}, expected {expected}')
    if problems:
        parser.error('; '.join(problems) + '. Install source/ml/requirements.txt into the selected environment before running. No packages were installed.')
    before = snapshot(source)
    check = {'status': 'preflight_pass', 'python': platform.python_version(), 'sqlite': sqlite3.sqlite_version,
             'packages': installed, 'input_files': len(before)}
    if args.check_only:
        print(json.dumps(check, indent=2)); return
    output.mkdir(parents=True, exist_ok=True)
    evidence = output / 'evidence'; evidence.mkdir(exist_ok=True)
    physical, ml, integrated = output / 'physical', output / 'ml', output / 'integrated'
    steps = [
        ('physical', sources / 'physical/deploy.py', ['--part2', source, '--output', physical, '--evidence', evidence / 'physical']),
        ('ml-training', sources / 'ml/run_pipeline.py', ['--input', source, '--output', ml]),
        ('ml-verification', sources / 'ml/verify_outputs.py', ['--output', ml]),
        ('strict-ml-audit', sources / 'ml/strict_audit.py',
         ['--input', source, '--ml', ml, '--output', evidence / 'ml/strict-audit']),
        ('integration', sources / 'integrate_analytics.py', ['--database', physical / 'insurance_part3.sqlite', '--ml', ml, '--output', integrated]),
        ('materialization-check', sources / 'physical/refresh_summary.py', [integrated / 'insurance_part3.sqlite', '--check-only']),
    ]
    status = {'status': 'running', 'started_utc': datetime.now(timezone.utc).isoformat(), 'preflight': check,
              'input_sha256': before, 'source_sha256': snapshot(sources), 'steps': []}
    manifest = evidence / 'reproduction.json'
    try:
        for name, script, flags in steps:
            print(f'Running {name}...', flush=True)
            command = [sys.executable, '-B', str(script), *map(str, flags)]
            log_path = evidence / (name + '.log')
            with log_path.open('w') as log:
                result = subprocess.run(command, cwd=ROOT, stdout=log, stderr=subprocess.STDOUT)
            status['steps'].append({'step': name, 'returncode': result.returncode, 'log': str(log_path.relative_to(output))})
            if result.returncode: raise RuntimeError(f'{name} failed; inspect {log_path}')
        assert before == snapshot(source), 'Part II input bytes or membership changed.'
        stats = json.loads((integrated / 'integration_validation.json').read_text())
        metrics = json.loads((ml / 'metrics.json').read_text())
        assert stats['status'] == 'pass' and stats['foreign_key_violations'] == 0
        assert metrics['text']['documents'] == 15 and metrics['county']['county_count'] == 62
        reference=ROOT/'ml/metrics.json'
        if reference.exists():
            expected=json.loads(reference.read_text())
            comparisons={
                'nmf_reconstruction':(metrics['text']['relative_training_reconstruction_error'],expected['text']['relative_training_reconstruction_error']),
                **{key:(metrics['county']['oof_ridge'][key],expected['county']['oof_ridge'][key])
                   for key in ['mae_percentage_points','rmse_percentage_points','r2']}}
            assert all(abs(actual-target)<=1e-9 for actual,target in comparisons.values()), 'Regenerated statistical metrics differ from submitted results.'
            status['reference_metrics_match_tolerance']=1e-9
        status.update({'status': 'pass', 'input_unchanged': True, 'integrated_tables': stats['tables'],
                       'metrics': metrics, 'integrated_database_sha256': sha(integrated / 'insurance_part3.sqlite')})
    except Exception as error:
        status.update({'status': 'failed', 'error': str(error), 'input_unchanged': before == snapshot(source)})
        raise
    finally:
        status['finished_utc'] = datetime.now(timezone.utc).isoformat()
        manifest.write_text(json.dumps(status, indent=2) + '\n')
    print(f'Reproduction passed. Database: {integrated / "insurance_part3.sqlite"}')
    print(f'Models and results: {ml}')
    print(f'Evidence: {manifest}')


if __name__ == '__main__': main()
