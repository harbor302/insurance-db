#!/usr/bin/env python3
# Name: Yuhan Ma | NetID: ym3447
# Team: Yuhan Ma and Harbor Liu
"""Regression checks on temporary database copies; the delivered artifact is read only."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import tempfile
from deploy import refresh
from refresh_summary import check_summary


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('database', type=Path)
    ap.add_argument('--part2', type=Path, required=True)
    ap.add_argument('--output', type=Path, required=True)
    args = ap.parse_args()
    source_hash = hashlib.sha256(args.database.read_bytes()).hexdigest()
    checks = {}
    with tempfile.TemporaryDirectory(prefix='p3-refresh-regression-') as tmp:
        root = Path(tmp)
        database = root / 'copy.sqlite'
        shutil.copyfile(args.database, database)
        db = sqlite3.connect(database)
        db.execute('PRAGMA foreign_keys=ON')
        checks['delivered_snapshot_is_fresh'] = check_summary(db)['fresh']
        original = db.execute('SELECT * FROM PlanMeasureSummary ORDER BY 1,2,3').fetchall()
        # A still-in-range altered aggregate used to pass the digest-only check.
        db.execute('SAVEPOINT tamper')
        db.execute('UPDATE PlanMeasureSummary SET mean_county_prevalence_pct = '
                   '(minimum_county_prevalence_pct + mean_county_prevalence_pct)/2 '
                   'WHERE measure_id=\'DIABETES\'')
        try:
            check_summary(db)
        except ValueError:
            checks['altered_summary_value_rejected'] = True
        else:
            raise AssertionError('Altered summary was accepted')
        db.execute('ROLLBACK TO tamper'); db.execute('RELEASE tamper')
        assert db.execute('SELECT * FROM PlanMeasureSummary ORDER BY 1,2,3').fetchall() == original
        # A source mutation must fail before refresh and pass after it.
        with db:
            db.execute('DELETE FROM PlanEvidenceScope')
        try:
            check_summary(db)
        except ValueError:
            checks['changed_scope_rejected_before_refresh'] = True
        else:
            raise AssertionError('Changed scope was accepted')
        refresh(db)
        result = check_summary(db)
        assert result['fresh'] and result['summary_rows'] == result['source_rows'] == 0
        checks['empty_scope_valid_after_refresh'] = True
        db.close()
        before = hashlib.sha256(database.read_bytes()).hexdigest()
        script = Path(__file__).with_name('refresh_summary.py')
        run = subprocess.run([sys.executable, '-B', str(script), str(database), '--check-only'], capture_output=True, text=True)
        assert run.returncode == 0, run.stderr
        assert hashlib.sha256(database.read_bytes()).hexdigest() == before
        checks['check_only_database_bytes_unchanged'] = True
        missing = root / 'missing.sqlite'
        run = subprocess.run([sys.executable, '-B', str(script), str(missing), '--check-only'], capture_output=True, text=True)
        assert run.returncode != 0 and not missing.exists()
        checks['missing_database_not_created'] = True
        # Direct deploy misuse must be rejected before creating directories/input files.
        guarded = args.part2.resolve() / 'SHOULD_NOT_EXIST_PHYSICAL_OUTPUT'
        assert not guarded.exists()
        run = subprocess.run([sys.executable, '-B', str(Path(__file__).with_name('deploy.py')),
                              '--part2', str(args.part2), '--output', str(guarded),
                              '--evidence', str(root / 'evidence')], capture_output=True, text=True)
        assert run.returncode != 0 and not guarded.exists()
        checks['deploy_refuses_output_inside_inputs'] = True
        # Fail after staging the inherited database: the previous published artifact must survive.
        broken_source = root / 'broken-deployer'
        broken_source.mkdir()
        shutil.copyfile(Path(__file__).with_name('deploy.py'), broken_source / 'deploy.py')
        sql = Path(__file__).with_name('physical.sql').read_text()
        (broken_source / 'physical.sql').write_text(sql + '\nSELECT missing_physical_test_column;\n')
        publish_dir = root / 'published'
        publish_dir.mkdir()
        published = publish_dir / 'insurance_part3.sqlite'
        shutil.copyfile(args.database, published)
        retained_hash = hashlib.sha256(published.read_bytes()).hexdigest()
        run = subprocess.run([sys.executable, '-B', str(broken_source / 'deploy.py'),
                              '--part2', str(args.part2.resolve()), '--output', str(publish_dir),
                              '--evidence', str(root / 'failed-evidence')], capture_output=True, text=True)
        assert run.returncode != 0 and 'missing_physical_test_column' in run.stderr
        assert hashlib.sha256(published.read_bytes()).hexdigest() == retained_hash
        assert not list(publish_dir.glob('part2-rebuild-*'))
        checks['failed_physical_build_preserves_previous_database'] = True
    assert hashlib.sha256(args.database.read_bytes()).hexdigest() == source_hash
    result = {'status': 'pass', 'database_sha256': source_hash, 'database_unchanged': True,
              'temporary_copies_removed': True, 'checks': checks}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(result, indent=2) + '\n')
    print(json.dumps(result, indent=2))


if __name__ == '__main__':
    main()
