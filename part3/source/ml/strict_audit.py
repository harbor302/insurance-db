#!/usr/bin/env python3
# Name: Yuhan Ma
# NetID: ym3447
"""Audit frozen model artifacts and demonstrate traceable evidence retrieval.

No estimator is trained or changed. Outputs are written to a separate directory.
"""
from argparse import ArgumentParser
from datetime import datetime, timezone
from importlib.metadata import version
from pathlib import Path
import csv
import hashlib
import json
import sqlite3
import warnings


QUERIES = [
    ('Q1', 'blood sugar insulin glucose'),
    ('Q2', 'quit smoking tobacco nicotine'),
    ('Q3', 'physical activity exercise fitness'),
    ('Q4', 'blood pressure arteries'),
    ('Q5', 'body weight obesity food'),
]


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def rows(path):
    with Path(path).open(newline='', encoding='utf-8') as handle:
        return list(csv.DictReader(handle))


def write_json(path, data):
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + '\n')


def write_csv(path, data):
    with path.open('w', newline='', encoding='utf-8') as handle:
        writer = csv.DictWriter(handle, fieldnames=list(data[0]))
        writer.writeheader()
        writer.writerows(data)


def check(condition, message):
    if not condition:
        raise ValueError(message)


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('--input', type=Path, required=True, help='Frozen Part II directory')
    parser.add_argument('--ml', type=Path, required=True, help='Frozen fitted model outputs')
    parser.add_argument('--output', type=Path, required=True, help='Separate audit output directory')
    args = parser.parse_args()
    source, ml, output = args.input.resolve(), args.ml.resolve(), args.output.resolve()
    check(source != output and source not in output.parents and output not in source.parents,
          'Audit output must be separate from the immutable Part II snapshot')
    check(ml != output and ml not in output.parents and output not in ml.parents,
          'Audit output must be separate from the frozen ML outputs')
    output.mkdir(parents=True, exist_ok=True)
    before = {p.relative_to(source).as_posix(): sha(p) for p in sorted(source.rglob('*')) if p.is_file()}
    manifest = json.loads((ml / 'run_manifest.json').read_text())
    for name, digest in manifest['output_sha256'].items():
        check(sha(ml / name) == digest, f'Manifest output mismatch: {name}')
    for name, digest in manifest['input_sha256'].items():
        check(sha(source / name) == digest, f'Manifest input mismatch: {name}')
    code = Path(__file__).resolve().parent
    check(sha(code / 'run_pipeline.py') == manifest['source_script_sha256'], 'Pipeline source changed')
    versions = {name: version(name) for name in manifest['packages']}
    check(versions == manifest['packages'], 'Runtime packages must match the fitted artifact versions')

    lake = source / 'lake'
    objects = rows(lake / 'curated/objects.csv')
    object_index = {r['object_id']: r for r in objects}
    for obj in objects:
        check(sha(lake / obj['relative_path']) == obj['sha256'], f'Lake object hash mismatch: {obj["object_id"]}')
    canonical = rows(lake / 'curated/documents.csv')
    catalog = rows(ml / 'document_catalog.csv')
    doc_index = {r['document_id']: r for r in catalog}
    check(len(doc_index) == len(catalog) == 15, 'Document IDs must be unique')
    canonical_inputs = []
    for doc in canonical:
        original = lake / object_index[doc['text_object_id']]['relative_path']
        result = doc_index[doc['document_id']]
        check(result['part2_canonical'] == 'True', 'Canonical membership changed')
        check(original.read_bytes() == (ml / result['text_relative_path']).read_bytes(),
              f'Canonical source text changed: {doc["document_id"]}')
        canonical_inputs.append(original)
    for doc in catalog:
        check(sha(lake / doc['raw_relative_path']) == doc['raw_sha256'], 'Document XML lineage mismatch')
        check(sha(ml / doc['text_relative_path']) == doc['text_sha256'], 'Document text lineage mismatch')

    # Resolve every directly consumed data input; the full snapshot is protected too.
    direct = [lake / 'curated' / name for name in ['observations.csv', 'documents.csv', 'geographies.csv', 'objects.csv']]
    direct += sorted((lake / 'raw/nlm-medlineplus').glob('*/*.xml')) + canonical_inputs
    if (source / 'insurance.sqlite').exists():
        direct.append(source / 'insurance.sqlite')
        db = sqlite3.connect((source / 'insurance.sqlite').as_uri() + '?mode=ro', uri=True)
        scopes = db.execute('SELECT plan_id,county_fips FROM PlanEvidenceScope ORDER BY plan_id,county_fips').fetchall()
        db.close()
        fallback = sorted((r['plan_id'], r['county_fips']) for r in rows(code / 'plan_scope.csv'))
        check(scopes == fallback, 'Cloud fallback plan scope differs from the source database')
    else:
        scopes = sorted((r['plan_id'], r['county_fips']) for r in rows(code / 'plan_scope.csv'))
    direct_hashes = {p.relative_to(source).as_posix(): sha(p) for p in sorted(set(direct))}
    dependency_manifest = {
        'purpose': 'Supplementary verification of every consumed input; the original training manifest remains unchanged.',
        'direct_part2_input_sha256': direct_hashes,
        'inputs_not_listed_in_original_training_manifest': sorted(set(direct_hashes) - set(manifest['input_sha256'])),
        'full_part2_snapshot_sha256': before,
        'source_sha256': {name: sha(code / name) for name in ['run_pipeline.py', 'verify_outputs.py', 'strict_audit.py', 'plan_scope.csv', 'requirements.txt']},
        'fitted_artifacts_sha256': {name: sha(ml / name) for name in ['text_topics.joblib', 'county_ridge.joblib']},
    }
    write_json(output / 'dependency_manifest.json', dependency_manifest)
    print('Input provenance and unchanged frozen artifact hashes: PASS', flush=True)

    import joblib
    import numpy as np
    from sklearn.exceptions import InconsistentVersionWarning
    from sklearn.metrics.pairwise import cosine_similarity

    with warnings.catch_warnings(record=True) as captured:
        warnings.simplefilter('always')
        text_model = joblib.load(ml / 'text_topics.joblib')
        regression = joblib.load(ml / 'county_ridge.joblib')
    check(not any(issubclass(w.category, InconsistentVersionWarning) for w in captured),
          'Serialized estimator version mismatch')
    check(not captured, 'Unexpected model-load warning')
    metrics = json.loads((ml / 'metrics.json').read_text())
    features = rows(ml / 'county_features.csv')
    feature_names = ['BPHIGH', 'CSMOKING', 'LPA', 'OBESITY']
    check(regression['features'] == feature_names, 'Feature order changed')
    check(regression['target'] == 'DIABETES' and regression['target_year'] == 2023, 'Target metadata changed')
    X = np.array([[float(row[f]) for f in feature_names] for row in features])
    y = np.array([float(row['DIABETES']) for row in features])
    raw = {(r['locationid'], r['measureid']): r for r in rows(lake / 'raw/cdc-places/2025/ny-county-crude-prevalence.csv')}
    observations = {(r['county_fips'], r['measure_id']): r for r in rows(lake / 'curated/observations.csv')}
    check(len(raw) == len(observations) == 310, 'Expected 310 original and curated observations')
    for row in features:
        for field in feature_names + ['DIABETES']:
            original, curated = raw[row['county_fips'], field], observations[row['county_fips'], field]
            check(float(row[field]) == float(original['data_value']) == float(curated['prevalence_pct']),
                  'County feature differs from source observation')
            check(original['year'] == curated['estimate_year'] == '2023', 'Estimate year mismatch')
            check(original['datavaluetypeid'] == curated['value_type'] == 'CrdPrv', 'Measure type mismatch')
    pipeline = regression['model']
    scaler, ridge = pipeline['scale'], pipeline['ridge']
    check(scaler.n_features_in_ == ridge.n_features_in_ == 4, 'Model feature dimensionality mismatch')
    check(np.allclose(scaler.mean_, X.mean(axis=0), rtol=1e-12, atol=1e-12), 'Final scaler mean mismatch')
    check(np.allclose(scaler.scale_, X.std(axis=0), rtol=1e-12, atol=1e-12), 'Final scaler SD mismatch')
    coefficients = rows(ml / 'ridge_coefficients.csv')
    check([r['feature'] for r in coefficients] == feature_names, 'Coefficient table order mismatch')
    coefficient_array = np.array([float(r['coefficient_per_feature_sd']) for r in coefficients])
    means = np.array([float(r['feature_mean']) for r in coefficients])
    scales = np.array([float(r['feature_std']) for r in coefficients])
    check(np.allclose(coefficient_array, ridge.coef_, rtol=1e-12, atol=1e-12), 'Coefficient table/model mismatch')
    check(np.allclose(means, scaler.mean_) and np.allclose(scales, scaler.scale_), 'Scaling table/model mismatch')
    fitted = pipeline.predict(X)
    reconstructed = ((X - means) / scales) @ coefficient_array + metrics['county']['final_intercept']
    max_prediction_difference = float(np.max(np.abs(fitted - reconstructed)))
    check(max_prediction_difference < 1e-10, 'Serialized final prediction differs from coefficient reconstruction')
    standardized = (X - X.mean(axis=0)) / X.std(axis=0)
    closed_form = np.linalg.solve(standardized.T @ standardized + ridge.alpha * np.eye(4), standardized.T @ (y - y.mean()))
    max_closed_form_difference = float(np.max(np.abs(closed_form - ridge.coef_)))
    check(max_closed_form_difference < 1e-10, 'Fitted Ridge differs from independent normal-equation solution')
    check(abs(float(ridge.intercept_) - float(y.mean())) < 1e-10, 'Final intercept mismatch')
    write_csv(output / 'final_model_consistency.csv', [
        {'county_fips': r['county_fips'], 'final_model_fitted_value_pct': float(fitted[i]),
         'coefficient_reconstructed_value_pct': float(reconstructed[i]),
         'scope': 'In-sample artifact consistency only; not a held-out evaluation'}
        for i, r in enumerate(features)])

    predictions = rows(ml / 'county_predictions.csv')
    prediction_index = {r['county_fips']: r for r in predictions}
    check(set(prediction_index) == {r['county_fips'] for r in features}, 'Prediction/feature county IDs differ')
    splits = json.loads((ml / 'cv_splits.json').read_text())
    counts = []
    for fold in splits:
        train, test = set(fold['train_county_fips']), set(fold['test_county_fips'])
        check(not train & test and train | test == set(prediction_index), 'Invalid outer split membership')
        counts += list(test)
        training_mean = np.mean([float(prediction_index[f]['observed_diabetes_pct']) for f in train])
        for fips in test:
            row = prediction_index[fips]
            check(int(row['outer_fold']) == fold['fold'], 'Saved prediction assigned to incorrect outer fold')
            check(abs(float(row['oof_baseline_pct']) - training_mean) < 1e-12, 'Baseline used wrong training population')
    check(len(counts) == len(set(counts)) == 62, 'Counties must have exactly one outer held-out prediction')
    plan = rows(ml / 'plan_analytics.csv')
    check(sorted((r['plan_id'], r['county_fips']) for r in plan) == scopes, 'Plan analytics scope mismatch')
    for row in plan:
        check(row['oof_predicted_diabetes_pct'] == prediction_index[row['county_fips']]['oof_predicted_diabetes_pct'],
              'Plan analytics must carry the held-out estimate, not final fitted prediction')

    document_ids = [r['document_id'] for r in catalog]
    check(text_model['document_ids'] == document_ids, 'Serialized document order mismatch')
    vectorizer, nmf = text_model['vectorizer'], text_model['model']
    bodies = [(ml / r['text_relative_path']).read_text().split('\n\n', 1)[1] for r in catalog]
    tfidf = vectorizer.transform(bodies)
    vocabulary = vectorizer.get_feature_names_out()
    check(tfidf.shape == (15, 939) and nmf.components_.shape == (5, 939), 'Text model dimensions changed')
    score_rows = rows(ml / 'document_scores.csv')
    score_index = {(r['document_id'], r['topic_id']): r for r in score_rows}
    check(len(score_rows) == len(score_index) == 75, 'Document-topic pairs must be complete and unique')
    W = np.array([[float(score_index[d, f'T{t+1}']['loading']) for t in range(5)] for d in document_ids])
    proportions = np.array([[float(score_index[d, f'T{t+1}']['normalized_loading']) for t in range(5)] for d in document_ids])
    check(np.isfinite(W).all() and (W >= 0).all(), 'Invalid saved NMF loading')
    check(np.allclose(proportions, W / W.sum(axis=1, keepdims=True), rtol=1e-12, atol=1e-12), 'Normalized topic labels or weights misaligned')
    check(np.allclose(proportions.sum(axis=1), 1), 'Document topic shares must sum to one')
    for row in score_rows:
        check(row['text_sha256'] == doc_index[row['document_id']]['text_sha256'], 'Score text hash mismatch')
    topic_rows = rows(ml / 'topics.csv')
    check(len(topic_rows) == 60, 'Expected 12 leading terms per topic')
    for row in topic_rows:
        topic, rank = int(row['topic_id'][1:]) - 1, int(row['rank']) - 1
        index = np.argsort(nmf.components_[topic])[::-1][rank]
        check(row['term'] == vocabulary[index], 'Term rank is not aligned to fitted component')
        check(abs(float(row['weight']) - nmf.components_[topic, index]) < 1e-12, 'Topic weight differs from serialized model')
    error = float(np.linalg.norm(tfidf.toarray() - W @ nmf.components_) / np.linalg.norm(tfidf.toarray()))
    check(abs(error - metrics['text']['relative_training_reconstruction_error']) < 1e-10, 'NMF reconstruction metric mismatch')

    # Demonstration queries are fixed examples, not relevance labels or a test set.
    query_tfidf = vectorizer.transform([q for _, q in QUERIES])
    query_weights = nmf.transform(query_tfidf)
    query_shares = query_weights / np.maximum(query_weights.sum(axis=1, keepdims=True), 1e-12)
    similarity = cosine_similarity(query_tfidf, tfidf)
    retrieval = []
    dominant = proportions.argmax(axis=1)
    for i, (query_id, query) in enumerate(QUERIES):
        check(query_tfidf[i].nnz > 0 and query_weights[i].sum() > 0, 'Example query is outside fitted vocabulary')
        topic = int(query_weights[i].argmax())
        candidates = [j for j in range(len(catalog)) if dominant[j] == topic]
        ranked = sorted(candidates, key=lambda j: (-similarity[i, j], document_ids[j]))[:3]
        for rank, index in enumerate(ranked, 1):
            doc = catalog[index]
            retrieval.append({'query_id': query_id, 'query': query, 'query_topic': f'T{topic+1}',
                              'query_topic_share': float(query_shares[i, topic]), 'rank_within_topic': rank,
                              'tfidf_cosine': float(similarity[i, index]), 'document_id': doc['document_id'],
                              'title': doc['title'], 'source_url': doc['source_url'],
                              'text_sha256': doc['text_sha256'], 'raw_relative_path': doc['raw_relative_path'],
                              'raw_sha256': doc['raw_sha256']})
    write_csv(output / 'retrieval_examples.csv', retrieval)
    write_json(output / 'retrieval_method.json', {
        'method': 'Transform query with the frozen TF-IDF and NMF; select documents with the same dominant topic; rank by TF-IDF cosine, then document ID for ties.',
        'queries': [{'query_id': key, 'query': query} for key, query in QUERIES],
        'scope': 'Worked evidence-discovery examples on the fitted corpus. No relevance labels, held-out retrieval accuracy, or probabilities are claimed.',
        'out_of_vocabulary_behavior': 'A real interface should report insufficient vocabulary coverage and offer direct source browsing; these fixed queries have nonzero vectors.',
        'fit_or_model_change': False,
    })
    after = {p.relative_to(source).as_posix(): sha(p) for p in sorted(source.rglob('*')) if p.is_file()}
    check(before == after, 'Immutable Part II snapshot changed during the audit')
    for name, digest in manifest['output_sha256'].items():
        check(sha(ml / name) == digest, f'Frozen ML output changed during audit: {name}')
    receipt = {
        'status': 'pass', 'completed_utc': datetime.now(timezone.utc).isoformat(),
        'audit_script_sha256': sha(__file__), 'runtime_packages': versions,
        'version_mismatch_warnings': 0, 'loaded_models': 2,
        'frozen_output_files_unchanged': len(manifest['output_sha256']),
        'complete_part2_files_unchanged': len(before), 'direct_data_inputs_verified': len(direct_hashes),
        'source_lake_objects_verified': len(objects), 'canonical_documents_exact': len(canonical),
        'county_feature_values_verified_against_raw_and_curated': 310,
        'final_model_prediction_reconstruction_max_absolute_difference': max_prediction_difference,
        'final_model_closed_form_coefficient_max_absolute_difference': max_closed_form_difference,
        'held_out_baselines_and_fold_assignments_verified': 62,
        'plan_rows_verified_to_use_oof_predictions': len(plan),
        'topic_term_rank_weight_pairs_verified': len(topic_rows), 'document_topic_scores_verified': len(score_rows),
        'nmf_relative_reconstruction_recomputed': error,
        'retrieval_queries': len(QUERIES), 'retrieval_rows': len(retrieval),
        'supplemental_output_sha256': {p.name: sha(p) for p in sorted(output.iterdir()) if p.is_file() and p.name != 'audit_receipt.json'},
    }
    write_json(output / 'audit_receipt.json', receipt)
    print(json.dumps(receipt, indent=2), flush=True)


if __name__ == '__main__':
    main()
