# Reproduce the Part III submission

Name: Yuhan Ma  
NetID: ym3447  
Team: Yuhan Ma and Harbor Liu

Run the commands below from `part3/`. The program reads the snapshot in `input/part2/` and writes results to `reproduced/`.

## Environment and commands

Use Python 3.11 or later with SQLite 3.37 or later. Create an isolated Python environment and install the pinned ML dependencies. Package installation may require an internet connection. The actual reproduction pipeline uses the bundled input files and does not contact the internet, access cloud accounts or install software.

```sh
python -m venv .venv
```

Activate that environment using the command appropriate to the operating system, then run:

```sh
python -m pip install -r source/ml/requirements.txt
python run_all.py --check-only
python run_all.py
```

A custom regenerated output directory can be selected with `python run_all.py --output another-output-directory`. It must be outside `input/part2/`. Subsequent runs overwrite their own regenerated outputs. The submitted result directories and input files are not changed. Only load the included trusted joblib files; joblib is an executable Python serialization format.

## Executed sequence

1. `source/physical/deploy.py` reconstructs and checks the Part II model, deploys the Part III physical additions and measures the documented synthetic workload. Benchmark data are confined to a temporary database and are not inserted into the submitted public observations.
2. `source/ml/run_pipeline.py` extracts 15 summaries from the five existing NLM XML envelopes, checks the original five canonical texts, fits TF-IDF/NMF, and evaluates and fits the county Ridge pipeline. All random seeds and hyperparameter grids are fixed in source.
3. `source/ml/verify_outputs.py` reloads the models, recomputes saved text reconstruction and county metrics, verifies output hashes, and checks the outer train/test partition identities.
4. `source/ml/strict_audit.py` verifies complete input provenance, final-model coefficients and predictions, topic/score consistency, and worked evidence-retrieval examples without modifying the fitted models.
5. `source/integrate_analytics.py` checks generated-file hashes, uses SQLite backup to snapshot the deployed physical database, and loads the model registry, document/topic records and out-of-fold county results with source lineage. It verifies foreign keys, source values and plan-level views before publishing the validated database.
6. `source/physical/refresh_summary.py --check-only` checks the materialized values, latest refresh metadata and source digest in a read-only transaction, including an empty scope.

Regenerated artifacts are organized as follows:

| Path | Contents |
|---|---|
| `reproduced/physical/` | Deployed physical-stage database, schema, benchmark and validation results |
| `reproduced/ml/` | Fitted models, expanded text documents, metrics, county predictions and figures |
| `reproduced/integrated/` | Final integrated database, complete SQL schema and exported plan-level views |
| `reproduced/evidence/` | Per-stage logs, input/source hashes and final reproduction manifest |

Database artifact paths such as `ml/text_topics.joblib` and `ml/documents/...` are relative to the artifact bundle root, which is `reproduced/` for a regenerated run. They are not relative to the SQLite file's `integrated/` subdirectory.

The fixed-data statistical results should agree within normal floating-point tolerance. Database timestamps, model serialization hashes, plot metadata, physical query timings and resulting database hashes can vary across runs or platforms. These variations do not establish a changed model or failed reconstruction. Exact input bytes and source lineage are checked on every run; the physical before/after result sets and invariants must match within each run.

The core runner does not rebuild the report or physical ERD PDF. The submitted report and editable diagram sources are included. Optional diagram regeneration requires Graphviz `dot`; it is separate from database and machine-learning reproduction. Cloud notebook execution is documented separately and does not occur when running this offline script.
