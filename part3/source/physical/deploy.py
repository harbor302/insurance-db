#!/usr/bin/env python3
# Name: Yuhan Ma | NetID: ym3447
# Team: Yuhan Ma and Harbor Liu
"""Rebuild Part II, deploy physical additions, and record real verification/workload results."""
import argparse
import contextlib
import csv
from datetime import date, datetime, timedelta, timezone
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import shutil
import sqlite3
import statistics
import subprocess
import sys
import tempfile
import time

HERE = Path(__file__).resolve().parent
REFRESH_QUERY = '''SELECT plan_id, source_object_id, measure_id, count(*),
 avg(prevalence_pct), min(prevalence_pct), max(prevalence_pct)
 FROM v_plan_observations GROUP BY plan_id, source_object_id, measure_id'''
WORKLOADS = {
 'county_measure_ranking': ('''SELECT county_fips, source_object_id, prevalence_pct,
 lower_ci_pct, upper_ci_pct FROM LakeObservation WHERE measure_id = ?
 ORDER BY prevalence_pct DESC, county_fips, source_object_id LIMIT 20''', ('DIABETES',)),
 'open_invoice_due': ('''SELECT invoice_id, due_on FROM Invoice
 WHERE billing_account_id = ? AND paid_on IS NULL AND due_on BETWEEN ? AND ?
 ORDER BY due_on, invoice_id''', ('BILL_CORE','2025-06-01','2025-06-30')),
 'open_membership': ('''SELECT membership_id, account_id, valid_from FROM AccountMember
 WHERE customer_id = ? AND valid_to IS NULL ORDER BY account_id, valid_from''', ('CUSTOMER_TEST',)),
}

def digest(blob): return hashlib.sha256(blob).hexdigest()
def module(path, name):
 spec=importlib.util.spec_from_file_location(name,path)
 obj=importlib.util.module_from_spec(spec);spec.loader.exec_module(obj);return obj

def schema(db):
 return {name:sql for name,sql in db.execute("SELECT name,sql FROM sqlite_schema WHERE type='table' AND name NOT LIKE 'sqlite_%'")}
def logical_rows(db, tables):
 return {name:digest(json.dumps(sorted(db.execute('SELECT * FROM "'+name+'"').fetchall(),key=repr),default=str,separators=(',',':')).encode()) for name in tables}

def refresh(db):
 db.execute('BEGIN IMMEDIATE')
 try:
  return _refresh_locked(db)
 except Exception:
  db.rollback();raise

def _refresh_locked(db):
 rows=db.execute('SELECT * FROM v_plan_observations ORDER BY plan_id, source_object_id, county_fips, measure_id').fetchall()
 source_digest=digest(json.dumps(rows,separators=(',',':')).encode())
 stamp=datetime.now(timezone.utc).isoformat()
 run_id='refresh-'+stamp
 with db:
  db.execute('INSERT INTO PhysicalRefreshRun VALUES (?,?,?,?,?)',(run_id,stamp,len(rows),source_digest,'county-unweighted-v1'))
  db.execute('DELETE FROM PlanMeasureSummary')
  db.execute('INSERT INTO PlanMeasureSummary '+REFRESH_QUERY.replace('max(prevalence_pct)','max(prevalence_pct), ?'),(run_id,))
 return run_id, source_digest, len(rows)

def measure(db, query, params, repeats=31):
 # Warm-cache CPU/engine microbenchmark, no concurrent clients. Query fully consumed.
 expected=db.execute(query,params).fetchall()
 for _ in range(5):assert db.execute(query,params).fetchall()==expected
 elapsed=[]
 for _ in range(repeats):
  start=time.perf_counter_ns();observed=db.execute(query,params).fetchall()
  elapsed.append((time.perf_counter_ns()-start)/1e6)
  assert observed==expected
 plan=[r[3] for r in db.execute('EXPLAIN QUERY PLAN '+query,params)]
 return {'median_ms':statistics.median(elapsed),'min_ms':min(elapsed),'max_ms':max(elapsed),
         'repetitions':repeats,'rows':len(expected),'result_sha256':digest(json.dumps(expected).encode()),'query_plan':plan}

def benchmark(base_path, out, evidence, sql):
 with tempfile.TemporaryDirectory(prefix='physical-benchmark-') as td:
  p=Path(td)/'synthetic.sqlite';shutil.copyfile(base_path,p)
  db=sqlite3.connect(p);db.execute('PRAGMA foreign_keys=ON')
  # Same constrained schema. Simulation data is never copied to the submission DB.
  invoices=[]
  accounts=['BILL_CORE','BILL_FSA','BILL_LIFE']
  for i in range(120000):
   issued=date(2024,1,1)+timedelta(days=(i//3)%730)
   invoices.append((f'BENCH_{i:06}',f'B{i:06}',accounts[i%3],issued.isoformat(),(issued+timedelta(days=30)).isoformat(),None if (i//3)%5==0 else (issued+timedelta(days=20)).isoformat()))
  db.executemany('INSERT INTO Invoice(invoice_id,invoice_number,billing_account_id,issued_on,due_on,paid_on) VALUES (?,?,?,?,?,?)', invoices)
  original=db.execute("SELECT * FROM LakeObservation WHERE source_object_id='cdc-places-ny-2025'").fetchall()
  populations=db.execute("SELECT county_fips,population_total,population_adults FROM LakePopulation WHERE source_object_id='cdc-places-ny-2025'").fetchall()
  measures=[r[0] for r in db.execute('SELECT measure_id FROM LakeMeasure')]
  for year in range(2000,2100):
   if year==2025:continue
   oid=f'SYNTHETIC-{year}'
   db.execute('INSERT INTO LakeObject VALUES (?,?,?,?,?,?,?,?)',(oid,f'synthetic/{year}.csv','text/csv','https://example.invalid/synthetic',str(year),'2026-12-03T00:00:00+00:00',1,'0'*64))
   db.execute('INSERT INTO LakeExtract VALUES (?,?,?,?)',(oid,'NY',year,'CrdPrv'))
   db.executemany('INSERT INTO LakeExtractMeasure VALUES (?,?,?)',[(oid,m,year) for m in measures])
   db.executemany('INSERT INTO LakePopulation VALUES (?,?,?,?)',[(oid,*r) for r in populations])
   db.executemany('INSERT INTO LakeObservation VALUES (?,?,?,?,?,?)',[(oid,*r[1:]) for r in original])
  db.commit();assert not db.execute('PRAGMA foreign_key_check').fetchall()
  db.execute('ANALYZE');db.commit()
  before_bytes=p.stat().st_size
  results={name:{'sql':q,'parameters':params,'before':measure(db,q,params)} for name,(q,params) in WORKLOADS.items() if name!='open_membership'}
  # Only physical indexes, so materialization rows cannot affect comparison.
  for statement in sql.split(';'):
   if 'CREATE INDEX' in statement:db.execute(statement)
  db.execute('ANALYZE');db.commit()
  for name,(q,params) in WORKLOADS.items():
   if name not in results:continue
   after=measure(db,q,params);before=results[name]['before']
   assert before['result_sha256']==after['result_sha256']
   results[name]['after']=after
   results[name]['observed_median_ratio_before_over_after']=before['median_ms']/after['median_ms']
  info={'dataset':'Synthetic scale experiment; 120000 added invoices; 99 duplicated/relabeled synthetic releases plus original snapshot; not historical observations.',
        'invoices_total':db.execute('SELECT count(*) FROM Invoice').fetchone()[0],
        'observations_total':db.execute('SELECT count(*) FROM LakeObservation').fetchone()[0],
        'before_bytes':before_bytes,'after_bytes':p.stat().st_size,
        'protocol':'Same connection and data, ANALYZE both stages, 5 warmups, 31 fully fetched runs, median elapsed wall time; no concurrent clients; not a production SLA.',
        'results':results,'foreign_key_check':'pass'}
  db.close()
 return info

def main():
 ap=argparse.ArgumentParser(description=__doc__)
 ap.add_argument('--part2',type=Path,default=HERE.parent.parent/'input/part2')
 ap.add_argument('--output',type=Path,default=HERE.parent.parent/'reproduced/physical')
 ap.add_argument('--evidence',type=Path,default=HERE.parent.parent/'reproduced/evidence/physical')
 args=ap.parse_args();source=args.part2.resolve();out=args.output.resolve();evidence=args.evidence.resolve()
 if not (source/'insurance.sqlite').is_file():raise SystemExit('Part II source directory must contain insurance.sqlite')
 for destination in (out,evidence):
  if destination==source or destination.is_relative_to(source):
   raise SystemExit('Output and evidence directories must be outside immutable Part II inputs')
 out.mkdir(parents=True,exist_ok=True);evidence.mkdir(parents=True,exist_ok=True)
 started=datetime.now(timezone.utc).isoformat()
 input_hashes={str(p.relative_to(source)):digest(p.read_bytes()) for p in source.rglob('*') if p.is_file()}
 validations={}
 for name,cmd in [('core',[sys.executable,'-B',str(source/'model/verify_core.py')]),('lake',[sys.executable,'-B',str(source/'lake/collect_lake.py'),'verify'])]:
  run=subprocess.run(cmd,text=True,capture_output=True,cwd=source)
  (evidence/f'part2-{name}-validation.log').write_text(run.stdout+run.stderr)
  if run.returncode:raise RuntimeError(run.stdout+run.stderr)
  validations[name]=run.stdout
 with tempfile.TemporaryDirectory(prefix='part2-rebuild-',dir=out) as td:
  base=Path(td)/'baseline.sqlite'
  run=subprocess.run([sys.executable,'-B',str(source/'build_database.py'),'--output',str(base)],text=True,capture_output=True)
  (evidence/'part2-rebuild.log').write_text(run.stdout+run.stderr)
  if run.returncode:raise RuntimeError(run.stdout+run.stderr)
  c=sqlite3.connect(base);original_schema=schema(c);original_rows=logical_rows(c,original_schema)
  supplied=sqlite3.connect((source/'insurance.sqlite').as_uri()+'?mode=ro&immutable=1',uri=True)
  assert schema(supplied)==original_schema
  assert logical_rows(supplied,original_schema)==original_rows
  supplied.close();c.close()
  sql=(HERE/'physical.sql').read_text()
  bench=benchmark(base,out,evidence,sql)
  published=out/'insurance_part3.sqlite';target=Path(td)/'insurance_part3.sqlite';shutil.copyfile(base,target)
  db=sqlite3.connect(target);db.execute('PRAGMA foreign_keys=ON')
  db.execute('PRAGMA journal_mode=WAL');db.execute('PRAGMA synchronous=FULL')
  baseline_plans={name:measure(db,q,params) for name,(q,params) in WORKLOADS.items() if name!='open_membership'}
  db.executescript(sql);run_id,source_digest,source_count=refresh(db)
  db.execute('ANALYZE');db.commit()
  assert {k:schema(db)[k] for k in original_schema}==original_schema
  assert logical_rows(db,original_schema)==original_rows
  actual=db.execute('SELECT plan_id,source_object_id,measure_id,county_count,mean_county_prevalence_pct,minimum_county_prevalence_pct,maximum_county_prevalence_pct FROM PlanMeasureSummary ORDER BY 1,2,3').fetchall()
  expected=db.execute(REFRESH_QUERY+' ORDER BY 1,2,3').fetchall();assert actual==expected
  # Force a failed insert after DELETE to verify the entire refresh rolls back.
  before_runs=db.execute('SELECT count(*) FROM PhysicalRefreshRun').fetchone()[0]
  db.execute("CREATE TEMP TRIGGER test_refresh_failure BEFORE INSERT ON PlanMeasureSummary BEGIN SELECT RAISE(ABORT, 'injected refresh failure'); END")
  try:refresh(db)
  except sqlite3.IntegrityError:pass
  else:raise AssertionError('Refresh failure injection was not rejected')
  db.execute('DROP TRIGGER test_refresh_failure')
  assert db.execute('SELECT count(*) FROM PhysicalRefreshRun').fetchone()[0]==before_runs
  assert db.execute('SELECT plan_id,source_object_id,measure_id,county_count,mean_county_prevalence_pct,minimum_county_prevalence_pct,maximum_county_prevalence_pct FROM PlanMeasureSummary ORDER BY 1,2,3').fetchall()==actual
  verify=module(source/'model/verify_core.py','part2_verify');capture=io.StringIO()
  with contextlib.redirect_stdout(capture):verify.verify_fixture(db)
  build=module(source/'build_database.py','part2_build')
  with contextlib.redirect_stdout(capture):build.verify(db)
  (evidence/'deployed-validation.log').write_text(capture.getvalue())
  # Refresh failure does not expose a partial snapshot; explicit stale-source detection.
  old=source_digest
  with db:
   db.execute('SAVEPOINT freshness_test')
   db.execute("UPDATE PlanEvidenceScope SET county_fips='36001' WHERE plan_id='PLAN_AH' AND county_fips='36061'")
   changed=db.execute('SELECT * FROM v_plan_observations ORDER BY plan_id, source_object_id, county_fips, measure_id').fetchall()
   assert digest(json.dumps(changed,separators=(',',':')).encode())!=old
   db.execute('ROLLBACK TO freshness_test');db.execute('RELEASE freshness_test')
  # Actual output snapshot retains real county data only.
  assert db.execute('SELECT count(*) FROM LakeObservation').fetchone()[0]==310
  assert not db.execute('PRAGMA foreign_key_check').fetchall()
  assert db.execute('PRAGMA integrity_check').fetchone()[0]=='ok'
  table_rows=[]
  for table in sorted(schema(db)):
   cols=db.execute('SELECT * FROM pragma_table_info(?)',(table,)).fetchall()
   fks=db.execute('SELECT * FROM pragma_foreign_key_list(?)',(table,)).fetchall()
   indexes=db.execute('SELECT * FROM pragma_index_list(?)',(table,)).fetchall()
   table_rows.append({'table':table,'columns':len(cols),'rows':db.execute('SELECT count(*) FROM "'+table+'"').fetchone()[0],
                     'primary_key':', '.join(c[1] for c in sorted(cols,key=lambda x:x[5]) if c[5]),
                     'fk_columns':len(fks),'indexes':'; '.join(i[1] for i in indexes)})
  with (out/'schema_inventory.csv').open('w',newline='') as f:
   writer=csv.DictWriter(f,fieldnames=list(table_rows[0]));writer.writeheader();writer.writerows(table_rows)
  (out/'physical_schema.sql').write_text('-- Name: Yuhan Ma | NetID: ym3447\n-- Executed schema including inherited Part II constraints.\n'+ '\n\n'.join(r[0]+';' for r in db.execute("SELECT sql FROM sqlite_schema WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite_%' ORDER BY type DESC,name")))
  current_plans={name:measure(db,q,params) for name,(q,params) in WORKLOADS.items() if name!='open_membership'}
  counts={'inherited_tables':len(original_schema),'deployed_tables':len(schema(db)),'added_indexes':3,
          'summary_rows':len(actual),'source_observations':310,'counties':62,'text_documents':5,
          'fixture_cases':37,'negative_ddl_checks':10,'diagnostic_mutations':3}
  runtime_settings={k:db.execute('PRAGMA '+k).fetchone()[0] for k in ('foreign_keys','journal_mode','synchronous')}
  assert runtime_settings=={'foreign_keys':1,'journal_mode':'wal','synchronous':2}
  db.execute('PRAGMA wal_checkpoint(TRUNCATE)');db.close()
  # Part II remains byte-for-byte immutable.
  assert input_hashes=={str(p.relative_to(source)):digest(p.read_bytes()) for p in source.rglob('*') if p.is_file() and '__pycache__' not in p.parts}
  # Publish only after all integrity, fixture and source-preservation checks pass.
  target.replace(published)
  result={'status':'pass','started_utc':started,'finished_utc':datetime.now(timezone.utc).isoformat(),'database_engine':'SQLite','sqlite_version':sqlite3.sqlite_version,
          'deployment':'Local file-based relational database; WAL, synchronous FULL; foreign_keys enabled per connection.',
          'runtime_settings':runtime_settings,'atomic_database_publication':True,
          'counts':counts,'part2_reproduced_logically':True,'part2_inputs_unchanged':True,
          'integrity_check':'ok','foreign_key_check':0,'core_business_violations':0,
          'materialization':{'run_id':run_id,'input_sha256':source_digest,'source_rows':source_count,'rows':actual,'equality_check':'pass','staleness_digest_test':'pass','injected_refresh_rollback_test':'pass'},
          'bundled_workload':{'before':baseline_plans,'after':current_plans},'scale_benchmark':bench,
          'database_sha256':digest(published.read_bytes())}
  (out/'results.json').write_text(json.dumps(result,indent=2)+'\n')
  print(json.dumps({'status':result['status'],'counts':counts,'benchmark':bench['results']},indent=2))

if __name__=='__main__':main()
