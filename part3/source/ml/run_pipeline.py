#!/usr/bin/env python3
# Name: Yuhan Ma
# NetID: ym3447
"""Fit traceable text topics and evaluate a supplementary county regression."""
from argparse import ArgumentParser
from pathlib import Path
from html.parser import HTMLParser
from datetime import datetime, timezone
from collections import defaultdict
import csv
import hashlib
import json
import platform
import re
import sqlite3
import xml.etree.ElementTree as ET
import joblib
import numpy as np
import scipy
from scipy.optimize import linear_sum_assignment
import sklearn
from sklearn.decomposition import NMF
from sklearn.dummy import DummyRegressor
from sklearn.feature_extraction.text import TfidfVectorizer
from sklearn.linear_model import Ridge
from sklearn.metrics import mean_absolute_error, mean_squared_error, r2_score
from sklearn.metrics.pairwise import cosine_similarity
from sklearn.model_selection import GridSearchCV, KFold
from sklearn.pipeline import Pipeline
from sklearn.preprocessing import StandardScaler
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt

SEED = 3447
FEATURES = ['BPHIGH', 'CSMOKING', 'LPA', 'OBESITY']
ALPHAS = [0.01, 0.1, 1.0, 10.0, 100.0]


class SummaryTextParser(HTMLParser):
    """Use Part II's normalization to preserve its five canonical documents."""
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.chunks = []
    def handle_starttag(self, tag, attrs):
        if tag in {'p', 'h2', 'h3', 'h4', 'tr', 'br'}: self.chunks.append('\n')
        elif tag == 'li': self.chunks.append('\n- ')
    def handle_endtag(self, tag):
        if tag in {'p', 'h2', 'h3', 'h4', 'ol', 'ul', 'table'}: self.chunks.append('\n\n')
        elif tag in {'td', 'th'}: self.chunks.append(' | ')
    def handle_data(self, data): self.chunks.append(data)
    def text(self):
        lines = [re.sub(r'[ \t\r]+', ' ', line).strip().rstrip('| ') for line in ''.join(self.chunks).split('\n')]
        return re.sub(r'\n{3,}', '\n\n', '\n'.join(lines)).strip() + '\n'


def plain(markup):
    parser = SummaryTextParser(); parser.feed(markup); return parser.text()


def digest(path): return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def read_csv(path):
    with Path(path).open(newline='', encoding='utf-8') as f: return list(csv.DictReader(f))


def save_csv(path, rows):
    with Path(path).open('w', newline='', encoding='utf-8') as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0])); writer.writeheader(); writer.writerows(rows)


def save_json(path, obj): Path(path).write_text(json.dumps(obj, indent=2, ensure_ascii=False) + '\n')


def extract_documents(source, output):
    lake = source / 'lake'
    canonical = {r['source_url']: r for r in read_csv(lake / 'curated/documents.csv')}
    objects = {r['object_id']: r for r in read_csv(lake / 'curated/objects.csv')}
    found = {}
    for path in sorted((lake / 'raw/nlm-medlineplus').glob('*/*.xml')):
        for element in ET.parse(path).findall('.//document'):
            url = element.attrib['url']
            summary = element.find("content[@name='FullSummary']")
            if summary is None or not (summary.text or '').strip(): continue
            # FullSummary only: no copyrighted encyclopedia/drug/image records.
            assert re.fullmatch(r'https://medlineplus\.gov/[a-z0-9]+\.html', url)
            title = plain(element.find("content[@name='title']").text).strip()
            body = plain(summary.text)
            slug = url.rsplit('/', 1)[-1].removesuffix('.html')
            formatted = f'{title}\n{url}\nSource: MedlinePlus, National Library of Medicine.\n\n' + body
            prior = canonical.get(url)
            if prior:
                original = lake / objects[prior['text_object_id']]['relative_path']
                assert formatted.encode() == original.read_bytes(), f'Canonical text changed: {slug}'
            record = {'document_id': 'nlm-' + slug, 'title': title, 'source_url': url,
                      'raw_relative_path': path.relative_to(lake).as_posix(), 'raw_sha256': digest(path),
                      'source_query_group': path.stem, 'part2_canonical': bool(prior),
                      'part2_measure_id': prior['measure_id'] if prior else '',
                      'text_relative_path': f'documents/{slug}.txt',
                      'text_sha256': hashlib.sha256(formatted.encode()).hexdigest(), 'text': formatted, 'model_body': body}
            if url in found: assert found[url]['text_sha256'] == record['text_sha256']
            found[url] = record
    docs = sorted(found.values(), key=lambda r: r['document_id'])
    assert len(docs) == 15 and sum(d['part2_canonical'] for d in docs) == 5
    assert len({d['text_sha256'] for d in docs}) == len(docs)
    (output / 'documents').mkdir(exist_ok=True)
    for doc in docs: (output / doc['text_relative_path']).write_text(doc['text'])
    save_csv(output / 'document_catalog.csv', [{k: v for k, v in d.items() if k not in {'text', 'model_body'}} for d in docs])
    return docs


def text_model(docs, output):
    vectorizer = TfidfVectorizer(stop_words='english', ngram_range=(1, 2), min_df=2,
                                 max_df=0.9, sublinear_tf=True, norm='l2')
    matrix = vectorizer.fit_transform([d['model_body'] for d in docs])
    model = NMF(n_components=5, init='nndsvda', solver='cd', max_iter=3000,
                tol=1e-5, random_state=SEED)
    weights = model.fit_transform(matrix)
    assert model.n_iter_ < model.max_iter
    baseline = NMF(n_components=1, init='nndsvda', max_iter=3000, tol=1e-5, random_state=SEED).fit(matrix)
    denom = np.linalg.norm(matrix.toarray())
    stability = []
    for seed in [11, 22, 33, 44, 55]:
        other = NMF(n_components=5, init='random', max_iter=3000, tol=1e-5, random_state=seed).fit(matrix)
        assert other.n_iter_ < other.max_iter
        similarity = cosine_similarity(model.components_, other.components_)
        row, col = linear_sum_assignment(-similarity)
        stability.append({'seed': seed, 'mean_matched_topic_cosine': float(similarity[row, col].mean()),
                          'min_matched_topic_cosine': float(similarity[row, col].min())})
    vocabulary = vectorizer.get_feature_names_out()
    topic_rows = []
    for topic, component in enumerate(model.components_):
        for rank, index in enumerate(np.argsort(component)[::-1][:12], 1):
            topic_rows.append({'topic_id': f'T{topic+1}', 'rank': rank,
                               'term': vocabulary[index], 'weight': float(component[index])})
    save_csv(output / 'topics.csv', topic_rows)
    normalized = weights / np.maximum(weights.sum(axis=1, keepdims=True), 1e-12)
    rows = [{'document_id': doc['document_id'], 'topic_id': f'T{topic+1}',
             'loading': float(weights[i, topic]), 'normalized_loading': float(normalized[i, topic]),
             'text_sha256': doc['text_sha256']} for i, doc in enumerate(docs) for topic in range(5)]
    save_csv(output / 'document_scores.csv', rows)
    save_csv(output / 'topic_stability.csv', stability)
    joblib.dump({'vectorizer': vectorizer, 'model': model, 'document_ids': [d['document_id'] for d in docs],
                 'purpose': 'Exploratory topic discovery; load only trusted joblib files'}, output / 'text_topics.joblib')
    fig, ax = plt.subplots(figsize=(8.5, 7))
    im = ax.imshow(normalized, aspect='auto', cmap='Blues', vmin=0, vmax=1)
    ax.set_yticks(range(len(docs)), [d['title'] for d in docs], fontsize=9)
    ax.set_xticks(range(5), [f'T{i+1}' for i in range(5)])
    ax.set_title('NLM summary topics: exploratory document loadings')
    fig.colorbar(im, ax=ax, label='Normalized NMF loading (not a probability)')
    fig.tight_layout(); fig.savefig(output / 'text_topics.png', dpi=180); fig.savefig(output / 'text_topics.pdf'); plt.close(fig)
    return {'documents': len(docs), 'canonical_part2_documents': 5, 'additional_documents_from_existing_xml': 10,
            'vocabulary_features': int(matrix.shape[1]), 'topics': 5, 'iterations': int(model.n_iter_),
            'relative_training_reconstruction_error': float(model.reconstruction_err_ / denom),
            'rank1_relative_training_reconstruction_error': float(baseline.reconstruction_err_ / denom),
            'mean_seed_alignment_cosine': float(np.mean([r['mean_matched_topic_cosine'] for r in stability])),
            'min_seed_alignment_cosine': float(min(r['min_matched_topic_cosine'] for r in stability)),
            'evaluation_scope': 'Unsupervised in-corpus compression and seed stability; no held-out accuracy claim.'}


def regression(source, output):
    rows = read_csv(source / 'lake/curated/observations.csv')
    counties = {r['county_fips']: r['county_name'] for r in read_csv(source / 'lake/curated/geographies.csv')}
    records = defaultdict(dict)
    for r in rows:
        assert r['release_year'] == '2025' and r['estimate_year'] == '2023' and r['value_type'] == 'CrdPrv'
        assert r['measure_id'] not in records[r['county_fips']]
        records[r['county_fips']][r['measure_id']] = float(r['prevalence_pct'])
    fips = sorted(records)
    assert len(fips) == 62 and all(set(records[c]) == set(FEATURES + ['DIABETES']) for c in fips)
    X = np.array([[records[c][f] for f in FEATURES] for c in fips])
    y = np.array([records[c]['DIABETES'] for c in fips])
    pred, dummy, folds = np.zeros(len(y)), np.zeros(len(y)), np.zeros(len(y), dtype=int)
    fold_results, split_records = [], []
    outer = KFold(n_splits=5, shuffle=True, random_state=SEED)
    for fold, (train, test) in enumerate(outer.split(X), 1):
        pipeline = Pipeline([('scale', StandardScaler()), ('ridge', Ridge())])
        inner = KFold(n_splits=3, shuffle=True, random_state=SEED + fold)
        search = GridSearchCV(pipeline, {'ridge__alpha': ALPHAS}, scoring='neg_mean_absolute_error', cv=inner)
        search.fit(X[train], y[train])
        pred[test] = search.predict(X[test])
        base = DummyRegressor(strategy='mean').fit(X[train], y[train]); dummy[test] = base.predict(X[test])
        folds[test] = fold
        fold_results.append({'fold': fold, 'train_counties': len(train), 'test_counties': len(test),
                             'selected_alpha': search.best_params_['ridge__alpha'],
                             'ridge_mae_pp': float(mean_absolute_error(y[test], pred[test])),
                             'baseline_mae_pp': float(mean_absolute_error(y[test], dummy[test]))})
        split_records.append({'fold': fold, 'train_county_fips': [fips[i] for i in train],
                              'test_county_fips': [fips[i] for i in test]})
        assert not set(train) & set(test)
    assert all(folds > 0)
    prediction_rows = [{'county_fips': c, 'county_name': counties[c], 'outer_fold': int(folds[i]),
                        'observed_diabetes_pct': float(y[i]), 'oof_predicted_diabetes_pct': float(pred[i]),
                        'oof_baseline_pct': float(dummy[i]), 'oof_absolute_error_pp': float(abs(y[i]-pred[i])),
                        'source_object_id': 'cdc-places-ny-2025', 'release_year': 2025, 'estimate_year': 2023}
                       for i, c in enumerate(fips)]
    save_csv(output / 'county_predictions.csv', prediction_rows)
    save_csv(output / 'county_features.csv', [{'county_fips': c, **{f: float(X[i,j]) for j,f in enumerate(FEATURES)},
                                            'DIABETES': float(y[i])} for i,c in enumerate(fips)])
    save_csv(output / 'regression_folds.csv', fold_results); save_json(output / 'cv_splits.json', split_records)
    final = GridSearchCV(Pipeline([('scale', StandardScaler()), ('ridge', Ridge())]),
                         {'ridge__alpha': ALPHAS}, scoring='neg_mean_absolute_error',
                         cv=KFold(n_splits=5, shuffle=True, random_state=SEED))
    final.fit(X, y)
    joblib.dump({'model': final.best_estimator_, 'features': FEATURES, 'target': 'DIABETES',
                 'target_year': 2023, 'training_scope': '62 NY counties; cross-sectional modeled prevalence'},
                output / 'county_ridge.joblib')
    model = final.best_estimator_
    save_csv(output / 'ridge_coefficients.csv', [{'feature': f, 'coefficient_per_feature_sd': float(model['ridge'].coef_[j]),
                                                'feature_mean': float(model['scale'].mean_[j]),
                                                'feature_std': float(model['scale'].scale_[j])} for j,f in enumerate(FEATURES)])
    def metric(p):
        return {'mae_percentage_points': float(mean_absolute_error(y,p)),
                'rmse_percentage_points': float(np.sqrt(mean_squared_error(y,p))), 'r2': float(r2_score(y,p))}
    result = {'county_count': len(y), 'features': FEATURES, 'target': 'DIABETES', 'estimate_year': 2023,
              'outer_folds': 5, 'inner_folds': 3, 'seed': SEED, 'alphas': ALPHAS,
              'oof_ridge': metric(pred), 'oof_training_mean_baseline': metric(dummy),
              'final_all_data_alpha': final.best_params_['ridge__alpha'],
              'final_intercept': float(model['ridge'].intercept_),
              'evaluation_scope': 'Out-of-fold prediction of same-year county modeled estimates, not future disease or individual risk.'}
    fig, axes = plt.subplots(1,2,figsize=(10,4.4))
    axes[0].scatter(y,pred,c=folds,cmap='viridis',s=35,alpha=0.85)
    lim=[min(y.min(),pred.min())-.5,max(y.max(),pred.max())+.5]
    axes[0].plot(lim,lim,color='gray',linestyle='--');axes[0].set_xlim(lim);axes[0].set_ylim(lim)
    axes[0].set_xlabel('CDC modeled diabetes prevalence (%)');axes[0].set_ylabel('Nested-CV prediction (%)')
    axes[0].set_title('62 held-out county predictions')
    vals=[result['oof_training_mean_baseline']['mae_percentage_points'],result['oof_ridge']['mae_percentage_points']]
    axes[1].bar(['Training-mean baseline','Ridge pipeline'],vals,color=['#8997a4','#285d7c'])
    axes[1].set_ylabel('OOF MAE (percentage points)');axes[1].set_title('Same outer folds for both models')
    for i,v in enumerate(vals):axes[1].text(i,v+.025,f'{v:.3f}',ha='center')
    axes[1].set_ylim(0,max(vals)*1.2);fig.tight_layout()
    fig.savefig(output / 'county_evaluation.png',dpi=180);fig.savefig(output / 'county_evaluation.pdf');plt.close(fig)
    # Read-only bridge to the inherited EDA plan scope; do not write the Part II database.
    if (source / 'insurance.sqlite').exists():
        db=sqlite3.connect(f'file:{(source / "insurance.sqlite").as_posix()}?mode=ro',uri=True)
        scopes=db.execute('SELECT plan_id, county_fips FROM PlanEvidenceScope ORDER BY plan_id, county_fips').fetchall();db.close()
    else:
        # Public cloud payload uses only this two-row synthetic plan-scope export.
        scope_rows=read_csv(Path(__file__).with_name('plan_scope.csv'))
        scopes=[(r['plan_id'], r['county_fips']) for r in scope_rows]
    by_fips={r['county_fips']:r for r in prediction_rows}
    save_csv(output / 'plan_analytics.csv', [{'plan_id': plan, **by_fips[county],
              'context_document_id': 'nlm-diabetestype2',
              'decision_use': 'Human review of aggregate prevention and service capacity; no automated eligibility or pricing'}
             for plan,county in scopes])
    return result


def main():
    parser=ArgumentParser();parser.add_argument('--input',type=Path,required=True);parser.add_argument('--output',type=Path,required=True)
    args=parser.parse_args();source=args.input.resolve();output=args.output.resolve();output.mkdir(parents=True,exist_ok=True)
    assert source != output
    docs=extract_documents(source,output)
    metrics={'text':text_model(docs,output),'county':regression(source,output)}
    save_json(output/'metrics.json',metrics)
    inputs=[source/'lake/curated/observations.csv',source/'lake/curated/documents.csv',source/'lake/curated/geographies.csv']
    inputs+=[source/'insurance.sqlite'] if (source/'insurance.sqlite').exists() else []
    inputs+=sorted((source/'lake/raw/nlm-medlineplus').glob('*/*.xml'))
    manifest={'completed_utc':datetime.now(timezone.utc).isoformat(),'seed':SEED,'python':platform.python_version(),
              'packages':{'numpy':np.__version__,'scipy':scipy.__version__,'scikit-learn':sklearn.__version__,
                          'matplotlib':matplotlib.__version__,'joblib':joblib.__version__},
              'input_sha256':{p.relative_to(source).as_posix():digest(p) for p in inputs},
              'source_script_sha256':digest(__file__),
              'output_sha256':{p.relative_to(output).as_posix():digest(p) for p in sorted(output.rglob('*')) if p.is_file() and p.name!='run_manifest.json'}}
    save_json(output/'run_manifest.json',manifest)
    print(json.dumps(metrics,indent=2))

if __name__=='__main__':main()
