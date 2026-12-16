# Database Systems — Project Part III

Name: Yuhan Ma  
NetID: ym3447  
Team: Yuhan Ma and Harbor Liu (hl6597)  
Date: December 3, 2026

The [report](report.pdf) covers the database, quote workflow and model results. A [plain text copy](report.txt) is also available.

## Deliverables

| Location | Content |
|---|---|
| `database/insurance_part3.sqlite` | Final deployed and integrated database: 112 user tables |
| `database/complete_physical_schema.sql` | Executable complete schema, including keys, checks, indexes, views |
| `database/complete_physical_erd.pdf` | One complete vector ERD: 112 tables and 175 FK constraints; zoom to read |
| `database/analytics_physical_erd.pdf` | Readable analytics extension with its parent relations |
| `physical/` | Executed 106-table intermediate-stage design results and benchmark; no duplicate stage database |
| `source/physical/` | Incremental physical DDL, deployment/refresh scripts and diagram renderer |
| `ml/` | Two trained models, 15 extracted texts, outputs, evaluation, model card and source hashes |
| `source/ml/` | Training/verification programs, dependencies and synthetic cloud plan-scope links |
| `source/integrate_analytics.py` | Publishes model lineage and results into a copy of the physical database |
| `cloud/` | Executed Colab notebook, downloaded results and execution/release evidence |
| `design/` | Quote-to-policy use cases, process diagram, reference architecture and design rationale |
| `input/part2/` | Part II database, lake and scripts used for the December 3 run. The report is separate at [part2/report.docx](../part2/report.docx). |
| `validation/` | Executed checks, input lineage and independent metric/relationship audit |
| `TEAM_MEMBERS.txt` | Names and NetIDs of both team members |
| `MANIFEST.sha256` | Checksums for every other file in this archive |

## Reproduce and inspect

See `README-reproduction.md`. With the pinned dependencies installed, run `python run_all.py`.
It reads the preserved inputs and writes only `reproduced/`; it does not replace the delivered final artifacts.
The cloud notebook is self-contained and can repeat the public-data pipeline without uploading the insurance database.
The complete ERD renderer additionally requires Graphviz. Recompiling the formatted report requires a TeX installation:
`latexmk -pdf -interaction=nonstopmode -halt-on-error report.tex`.

The final database is self-contained: no WAL or SHM sidecar is required. Enable SQLite foreign-key checks
on every writable connection. Use the supplied refresh program after changing source observations or plan scope.
Database artifact and text paths such as `ml/text_topics.joblib` are relative to this archive root.

## Interpretation

The insurance records are synthetic. We used CDC county estimates and NLM summaries for the analysis.
The text model groups articles by topic. The county model estimates prevalence for the same year.
Neither model sets premiums or decides eligibility.

The [Colab notebooks](cloud/README.md) show the training and model checks.
Five example searches and their source links are in `validation/ml/strict-audit/retrieval_examples.csv`.

Identical physical checks share one copy in `validation/physical/`. The training and integration logs
in `validation/full-reproduction/` contain the corresponding JSON results.

The December 3 logs record the versions of the scripts used at the time. The current deployment script
defaults to the bundled Part II snapshot. Earlier copies of the verifier printed a fixed `graphics_review`
message, which does not establish that anyone inspected the plots. The current verifier checks file hashes
and recomputes model metrics. For the current files, use `MANIFEST.sha256`.
