#!/usr/bin/env python3
# Name: Yuhan Ma | NetID: ym3447
# Team: Yuhan Ma and Harbor Liu
"""Publish model outputs with source lineage into a copy of the physical database."""
import argparse, csv, hashlib, json, os, sqlite3, tempfile
from contextlib import closing
from pathlib import Path

def sha(p): return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def rows(p):
    with Path(p).open(newline='') as f:return list(csv.DictReader(f))

def build(a):
    """Build and validate in a private staging directory before publishing."""
    target=a.output/'insurance_part3.sqlite';assert target.resolve()!=a.database.resolve()
    db=sqlite3.connect(target)
    try:
        # SQLite backup includes committed WAL pages; a raw file copy does not.
        with closing(sqlite3.connect(a.database.as_uri()+'?mode=ro',uri=True)) as source:
            source.backup(db)
        source_snapshot_sha256=sha(target)
        db.execute('PRAGMA foreign_keys=ON')
        db.execute('PRAGMA journal_mode=WAL')
        db.execute('PRAGMA synchronous=FULL')
        db.executescript('''
    CREATE TABLE AnalyticsRun(
     run_id TEXT PRIMARY KEY, model_kind TEXT NOT NULL CHECK(model_kind IN ('text_topics','county_ridge')),
     completed_utc TEXT NOT NULL, artifact_path TEXT NOT NULL, artifact_sha256 TEXT NOT NULL CHECK(length(artifact_sha256)=64),
     script_sha256 TEXT NOT NULL CHECK(length(script_sha256)=64), inputs_sha256 TEXT NOT NULL CHECK(length(inputs_sha256)=64),
     evaluation_scope TEXT NOT NULL
    ) STRICT;
    CREATE TABLE AnalyticsDocument(
     document_id TEXT PRIMARY KEY, title TEXT NOT NULL, source_url TEXT NOT NULL,
     raw_object_id TEXT NOT NULL REFERENCES LakeObject(object_id), raw_sha256 TEXT NOT NULL,
     text_path TEXT NOT NULL, text_sha256 TEXT NOT NULL,
     canonical_document_id TEXT REFERENCES LakeDocument(document_id)
    ) STRICT;
    CREATE TABLE AnalyticsTopic(
     run_id TEXT NOT NULL REFERENCES AnalyticsRun(run_id), topic_id TEXT NOT NULL,
     PRIMARY KEY(run_id,topic_id)
    ) STRICT, WITHOUT ROWID;
    CREATE TABLE AnalyticsTopicTerm(
     run_id TEXT NOT NULL, topic_id TEXT NOT NULL, rank INTEGER NOT NULL CHECK(rank>0),
     term TEXT NOT NULL, weight REAL NOT NULL CHECK(weight>=0),
     PRIMARY KEY(run_id,topic_id,rank), FOREIGN KEY(run_id,topic_id) REFERENCES AnalyticsTopic(run_id,topic_id)
    ) STRICT, WITHOUT ROWID;
    CREATE TABLE AnalyticsDocumentTopic(
     run_id TEXT NOT NULL, document_id TEXT NOT NULL REFERENCES AnalyticsDocument(document_id), topic_id TEXT NOT NULL,
     loading REAL NOT NULL CHECK(loading>=0), normalized_loading REAL NOT NULL CHECK(normalized_loading BETWEEN 0 AND 1),
     PRIMARY KEY(run_id,document_id,topic_id), FOREIGN KEY(run_id,topic_id) REFERENCES AnalyticsTopic(run_id,topic_id)
    ) STRICT, WITHOUT ROWID;
    CREATE TABLE CountyModelEvaluation(
     run_id TEXT NOT NULL REFERENCES AnalyticsRun(run_id), source_object_id TEXT NOT NULL, county_fips TEXT NOT NULL,
     measure_id TEXT NOT NULL CHECK(measure_id='DIABETES'), outer_fold INTEGER NOT NULL CHECK(outer_fold BETWEEN 1 AND 5),
     observed_pct REAL NOT NULL, oof_prediction_pct REAL NOT NULL, oof_baseline_pct REAL NOT NULL,
     PRIMARY KEY(run_id,county_fips),
     FOREIGN KEY(source_object_id,county_fips,measure_id) REFERENCES LakeObservation(source_object_id,county_fips,measure_id)
    ) STRICT, WITHOUT ROWID;
    CREATE VIEW v_plan_topic_evidence AS
     SELECT pm.plan_id,pm.measure_id,d.document_id,d.title,d.source_url,d.raw_object_id,
     s.run_id,s.topic_id,s.normalized_loading
     FROM PlanEvidenceMeasure pm JOIN LakeDocumentMeasure lm USING(measure_id)
     JOIN AnalyticsDocument d ON d.canonical_document_id=lm.document_id
     JOIN AnalyticsDocumentTopic s USING(document_id);
    CREATE VIEW v_plan_county_model_evaluation AS
     SELECT ps.plan_id,e.*,o.lower_ci_pct,o.upper_ci_pct
     FROM PlanEvidenceScope ps JOIN CountyModelEvaluation e USING(county_fips)
     JOIN LakeObservation o USING(source_object_id,county_fips,measure_id);
    ''')
        manifest=json.loads((a.ml/'run_manifest.json').read_text());metrics=json.loads((a.ml/'metrics.json').read_text())
        input_digest=hashlib.sha256(json.dumps(manifest['input_sha256'],sort_keys=True).encode()).hexdigest()
        runs={'text_topics':'text-nmf-v1','county_ridge':'county-ridge-v1'}
        for kind,name in runs.items():
            artifact=a.ml/(kind+'.joblib');scope=metrics['text' if kind=='text_topics' else 'county']['evaluation_scope']
            db.execute('INSERT INTO AnalyticsRun VALUES (?,?,?,?,?,?,?,?)',(name,kind,manifest['completed_utc'],'ml/'+artifact.name,sha(artifact),manifest['source_script_sha256'],input_digest,scope))
        for r in rows(a.ml/'document_catalog.csv'):
            obj=db.execute('SELECT object_id,sha256 FROM LakeObject WHERE relative_path=?',(r['raw_relative_path'],)).fetchone()
            assert obj and obj[1]==r['raw_sha256']
            assert sha(a.ml/r['text_relative_path'])==r['text_sha256']
            canonical=r['document_id'] if r['part2_canonical'].lower()=='true' else None
            db.execute('INSERT INTO AnalyticsDocument VALUES (?,?,?,?,?,?,?,?)',(r['document_id'],r['title'],r['source_url'],obj[0],obj[1],'ml/'+r['text_relative_path'],r['text_sha256'],canonical))
        topics=rows(a.ml/'topics.csv')
        for tid in sorted({r['topic_id'] for r in topics}):db.execute('INSERT INTO AnalyticsTopic VALUES (?,?)',(runs['text_topics'],tid))
        db.executemany('INSERT INTO AnalyticsTopicTerm VALUES (?,?,?,?,?)',[(runs['text_topics'],r['topic_id'],int(r['rank']),r['term'],float(r['weight'])) for r in topics])
        db.executemany('INSERT INTO AnalyticsDocumentTopic VALUES (?,?,?,?,?)',[(runs['text_topics'],r['document_id'],r['topic_id'],float(r['loading']),float(r['normalized_loading'])) for r in rows(a.ml/'document_scores.csv')])
        db.executemany('INSERT INTO CountyModelEvaluation VALUES (?,?,?,?,?,?,?,?)',[(runs['county_ridge'],r['source_object_id'],r['county_fips'],'DIABETES',int(r['outer_fold']),float(r['observed_diabetes_pct']),float(r['oof_predicted_diabetes_pct']),float(r['oof_baseline_pct'])) for r in rows(a.ml/'county_predictions.csv')])
        db.commit();assert not db.execute('PRAGMA foreign_key_check').fetchall()
        assert db.execute('PRAGMA integrity_check').fetchone()[0]=='ok'
        assert db.execute('SELECT count(*) FROM vCoreBusinessViolation').fetchone()[0]==0
        assert db.execute('SELECT count(*) FROM AnalyticsDocument WHERE canonical_document_id IS NOT NULL').fetchone()[0]==5
        assert db.execute('SELECT count(*) FROM v_plan_county_model_evaluation').fetchone()[0]==2
        assert db.execute('SELECT count(*) FROM v_plan_topic_evidence').fetchone()[0]==25
        assert db.execute('SELECT count(*) FROM CountyModelEvaluation e JOIN LakeObservation o USING(source_object_id,county_fips,measure_id) WHERE e.observed_pct != o.prevalence_pct').fetchone()[0]==0
        for doc,total in db.execute('SELECT document_id,sum(normalized_loading) FROM AnalyticsDocumentTopic GROUP BY document_id'):assert abs(total-1)<1e-8,(doc,total)
        for view in ['v_plan_county_model_evaluation','v_plan_topic_evidence']:
            cur=db.execute('SELECT * FROM '+view+' ORDER BY 1,2,3')
            with (a.output/(view+'.csv')).open('w',newline='') as f:
                w=csv.writer(f);w.writerow([d[0] for d in cur.description]);w.writerows(cur.fetchall())
        schema=db.execute("SELECT sql FROM sqlite_schema WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite_%' ORDER BY type DESC,name").fetchall()
        (a.output/'complete_physical_schema.sql').write_text('-- Name: Yuhan Ma | NetID: ym3447\n-- Full integrated deployed model, including original Part II and Part III additions.\n'+'\n\n'.join(r[0]+';' for r in schema)+'\n')
        tables=[r[0] for r in db.execute("SELECT name FROM sqlite_schema WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name")]
        counts={t:db.execute('SELECT count(*) FROM "'+t+'"').fetchone()[0] for t in tables}
        with (a.output/'table_inventory.csv').open('w',newline='') as f:
            w=csv.writer(f);w.writerow(['table','rows']);w.writerows(counts.items())
        db.execute('PRAGMA wal_checkpoint(TRUNCATE)');db.close()
        result={'status':'pass','tables':len(tables),'analytics_rows':{k:v for k,v in counts.items() if k.startswith('Analytics') or k=='CountyModelEvaluation'},'plan_topic_rows':25,'plan_county_rows':2,'foreign_key_violations':0,'core_business_violations':0,'physical_stage_database_sha256':sha(a.database),'source_snapshot_sha256':source_snapshot_sha256,'source_snapshot_method':'SQLite online backup','integrated_database_sha256':sha(target),'model_artifact_hashes':{k:sha(a.ml/(k+'.joblib')) for k in runs},'manifest_output_files_verified':len(manifest['output_sha256'])}
        (a.output/'integration_validation.json').write_text(json.dumps(result,indent=2)+'\n')
        return result
    finally:
        db.close()

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--database',type=Path,required=True)
    ap.add_argument('--ml',type=Path,required=True)
    ap.add_argument('--output',type=Path,required=True)
    a=ap.parse_args()
    a.database,a.ml,a.output=a.database.resolve(),a.ml.resolve(),a.output.resolve()
    if not a.database.is_file():ap.error('The source database must already exist.')
    for protected in [a.database.parent,a.ml]:
        if a.output==protected or protected in a.output.parents or a.output in protected.parents:
            ap.error('Output must be separate from the source database and ML input directories.')
    manifest=json.loads((a.ml/'run_manifest.json').read_text())
    for name,expected in manifest['output_sha256'].items():
        path=(a.ml/name).resolve()
        if not path.is_relative_to(a.ml) or not path.is_file() or sha(path)!=expected:
            raise ValueError('ML output checksum mismatch: '+name)
    a.output.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='.integration-',dir=a.output.parent) as temporary:
        staged=Path(temporary)
        result=build(argparse.Namespace(database=a.database,ml=a.ml,output=staged))
        a.output.mkdir(parents=True,exist_ok=True)
        # Publish the validated database after its companion exports, then its receipt.
        for p in sorted(staged.iterdir()):
            if p.is_file() and p.name not in ['insurance_part3.sqlite','integration_validation.json'] and not p.name.endswith(('-wal','-shm')):
                os.replace(p,a.output/p.name)
        os.replace(staged/'insurance_part3.sqlite',a.output/'insurance_part3.sqlite')
        os.replace(staged/'integration_validation.json',a.output/'integration_validation.json')
    print(json.dumps(result,indent=2))
if __name__=='__main__': main()
