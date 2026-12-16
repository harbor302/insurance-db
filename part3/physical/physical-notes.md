# Physical-stage executed results

Name: Yuhan Ma | NetID: ym3447 | Team member: Harbor Liu (hl6597)

The Part II submission contains the expected logical model, 104-table database, public lake snapshot, collector, validation scripts, and cloud storage receipt. All delivered source files remain unchanged. A fresh rebuild reproduces the supplied SQLite schema and table contents. The cloud receipt is checked against the frozen local files; this check does not revalidate current remote permissions or perform new cloud analytics.

Physical stage: 104 inherited tables + PhysicalRefreshRun + PlanMeasureSummary = 106 user tables. Three added indexes. All 37 positive fixtures, ten negative DDL cases, three rule-diagnostic mutations, integrity, foreign keys, lake manifests, normalized reconstruction, materialization equality, stale-input detection, and failed-refresh rollback checks passed.

| Scale query | Before median (ms) | After median (ms) | Result rows |
|---|---:|---:|---:|
| county_measure_ranking | 1.591375 | 0.010750 | 20 |
| open_invoice_due | 6.706042 | 0.069458 | 330 |

Scale file bytes before indexes: 22,405,120; after indexes: 25,325,568. The comparison uses a disposable synthetic workload, five warmups and 31 measured full fetches on one connection. Identical result hashes were required. The rank query is over archived county-extract rows; it is not a latest-release county decision rule.

Materialized rows retain an unweighted county mean for the two counties in the synthetic PLAN_AH scope, one row per measure and source extract. They do not represent individual risks, pooled-state estimates or premiums. The detailed view retains published uncertainty bounds.

SQLite runs locally. The Colab runs and results are in `../cloud/`.

[Physical design notes](../source/physical/README.md) explain the indexes and summary table. [The diagram](physical_extension.pdf) shows the extension. The schema and table inventory cover all 106 tables at this stage.

Database SHA-256: 020d3b0aab3411e619c92f8b7d481299975f663b434487f854dc4d8b8f07a2ec
