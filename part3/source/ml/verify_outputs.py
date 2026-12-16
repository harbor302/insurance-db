#!/usr/bin/env python3
# Name: Yuhan Ma
# NetID: ym3447
"""Independently recompute stored metrics and verify model and lineage artifacts."""
import argparse, csv, hashlib, json
from pathlib import Path
import joblib
import numpy as np
from sklearn.metrics import mean_absolute_error, mean_squared_error, r2_score

p=argparse.ArgumentParser();p.add_argument('--output',type=Path,required=True);args=p.parse_args();out=args.output
read=lambda name:list(csv.DictReader((out/name).open()))
metrics=json.loads((out/'metrics.json').read_text())
manifest=json.loads((out/'run_manifest.json').read_text())
for name,digest in manifest['output_sha256'].items():assert hashlib.sha256((out/name).read_bytes()).hexdigest()==digest,name
catalog=read('document_catalog.csv');assert len(catalog)==15
assert sum(x['part2_canonical']=='True' for x in catalog)==5
for d in catalog:assert hashlib.sha256((out/d['text_relative_path']).read_bytes()).hexdigest()==d['text_sha256']
text=joblib.load(out/'text_topics.joblib')
assert text['document_ids']==[d['document_id'] for d in catalog]
bodies=[(out/d['text_relative_path']).read_text().split('\n\n',1)[1] for d in catalog]
X=text['vectorizer'].transform(bodies).toarray()
scores=read('document_scores.csv');assert len(scores)==75
W=np.array([[float(next(r['loading'] for r in scores if r['document_id']==d['document_id'] and r['topic_id']==f'T{t+1}')) for t in range(5)] for d in catalog])
error=np.linalg.norm(X-W@text['model'].components_)/np.linalg.norm(X)
assert np.isclose(error,metrics['text']['relative_training_reconstruction_error'],rtol=1e-10)
rows=read('county_predictions.csv');assert len(rows)==len({r['county_fips'] for r in rows})==62
y=np.array([float(r['observed_diabetes_pct']) for r in rows])
for field,name in [('oof_predicted_diabetes_pct','oof_ridge'),('oof_baseline_pct','oof_training_mean_baseline')]:
 pred=np.array([float(r[field]) for r in rows]);expected=metrics['county'][name]
 assert np.isclose(mean_absolute_error(y,pred),expected['mae_percentage_points'])
 assert np.isclose(mean_squared_error(y,pred)**.5,expected['rmse_percentage_points'])
 assert np.isclose(r2_score(y,pred),expected['r2'])
splits=json.loads((out/'cv_splits.json').read_text());seen=[]
for fold in splits:
 assert set(fold['train_county_fips']).isdisjoint(fold['test_county_fips'])
 assert len(fold['train_county_fips'])+len(fold['test_county_fips'])==62
 seen+=fold['test_county_fips']
assert len(seen)==len(set(seen))==62
reg=joblib.load(out/'county_ridge.joblib');assert 'DIABETES' not in reg['features']
features=read('county_features.csv');array=np.array([[float(r[f]) for f in reg['features']] for r in features])
assert np.isfinite(reg['model'].predict(array)).all()
assert len(read('plan_analytics.csv'))==2
print(json.dumps({
    'overall': 'pass',
    'manifest_output_files': len(manifest['output_sha256']),
    'documents': len(catalog),
    'canonical_documents': sum(row['part2_canonical'] == 'True' for row in catalog),
    'document_topic_scores': len(scores),
    'county_predictions': len(rows),
    'oof_metrics_recomputed': True,
    'outer_train_test_disjoint': True,
    'models_reloaded': 2,
}, indent=2))
