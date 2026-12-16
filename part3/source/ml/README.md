# Part III machine learning

Name: Yuhan Ma  
NetID: ym3447  
Team: Yuhan Ma and Harbor Liu

Run the pipeline against the supplied Part II snapshot:

```sh
python -m pip install -r requirements.txt
python run_pipeline.py --input PATH_TO_PART2 --output results
python verify_outputs.py --output results
```

Python 3.11 or later is required by the pinned numerical packages. `PATH_TO_PART2` is the extracted directory containing `lake/` and, locally, `insurance.sqlite`. The program opens that database read-only. For a public cloud run, omit the database and place `plan_scope.csv` next to `run_pipeline.py`; it contains only the two synthetic plan/county links exported from Part II. No credentials or policyholder records are needed. All original data remain immutable.

The code extracts 15 unique NLM topic summaries from the five XML envelopes already collected in Part II. Five output documents match the original canonical text files byte-for-byte; the remaining ten summaries extend the document layer without changing the source snapshot. The source/title/attribution headers are saved, but excluded from model features. Topic labels are represented by learned words, not assigned training labels.

`text_topics.joblib` contains fitted TF-IDF and NMF estimators. `county_ridge.joblib` contains the final fitted scaler/Ridge estimator plus feature names. Only load trusted joblib artifacts. A matching requirements file and input/output digests accompany the results. The original run manifest covers selected training inputs and all 32 generated outputs. The complete-input-lineage record and supplementary dependency manifest additionally cover the object catalog, five canonical source text files and cloud plan-scope export. The supplementary regression predicts county-level modeled prevalence for the same reference year; its out-of-fold metrics are distinct from fitting the final artifact on all data.

Key outputs include `metrics.json`, `document_catalog.csv`, `document_scores.csv`, `topics.csv`, `county_predictions.csv`, `cv_splits.json`, `regression_folds.csv`, `plan_analytics.csv`, two trained models, and two figures. `run_manifest.json` records parameters, runtime versions, input hashes and generated output hashes. `model-card.md` explains interpretation and limits. Cloud execution evidence is delivered separately by the project orchestration step.

Source: MedlinePlus, National Library of Medicine. The pipeline uses public-domain Health Topic FullSummary prose and excludes encyclopedia, drug and image assets.

## Supplemental artifact and evidence-discovery audit

```sh
python strict_audit.py --input PATH_TO_PART2 --ml results --output audit-results
```

This separate audit does not train or modify the models. It checks the source-to-feature lineage, complete consumed-input hashes, original canonical documents, package versions, serialized model coefficients and final fitted predictions, held-out fold/baseline assignments, plan-level use of held-out predictions, and topic-term/score alignment. `final_model_consistency.csv` contains in-sample fitted values solely for artifact verification; it is not a replacement for `county_predictions.csv` or its nested-CV metrics.

`retrieval_examples.csv` demonstrates five fixed text queries. Each query is transformed by the saved TF-IDF and NMF models; documents with the same dominant topic are then ranked by TF-IDF cosine. Every returned row retains its source URL and document/XML digests. The queries are worked examples on the fitted corpus, not a labeled test set; cosine similarity and normalized topic shares are not relevance probabilities. The topic-targeted acquisition process already concentrates the corpus into five subject areas, so stable themes do not establish novel clinical relationships or generalization to unrelated text.
