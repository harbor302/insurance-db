# Database Systems Project Part II

**Logical Schema Optimization and Unstructured Data Collection**  
Yuhan Ma (ym3447) and Harbor Liu (hl6597) · CSCI-GA.2433-001 · Fall 2026

Start with `report.docx`. The prototype continues the team’s Part I Insurance ER model.

| Path | Contents |
|---|---|
| `report.docx` | Schema translation and optimization, dataset selection, reference architecture, business use, and verified cloud implementation |
| `model/RELATIONAL_MODEL.txt` | Operational logical model, keys, type mapping, normalization, and enforcement boundaries |
| `model/create_core.sql` | Runnable SQLite DDL derived from the Part I model |
| `model/core_relations.csv`, `model/core_crosswalk.csv`, `model/part1_rule_crosswalk.csv` | Relation and field mappings with constraint traceability |
| `hybrid/create_hybrid.sql` | Logical extension relating the insurer’s product and county records to observations and document versions |
| `insurance.sqlite` | Populated SQLite database. Insurance transactions are synthetic |
| `lake/` | Original source extracts, plain text, curated tables, collector, and SHA-256 manifest |
| `cloud/storage_verification.json` | Remote IDs and the private cloud read-back verification record |
| `validation.txt` | Results from the bundled rebuild and checks |

## Reproduce the prototype

The local rebuild requires Python 3.9 or later with SQLite 3.37 or later. Run these commands from the extracted directory.

```sh
python3 -B model/verify_core.py
python3 -B lake/collect_lake.py verify
python3 -B build_database.py --output rebuilt.sqlite
sqlite3 -header -column rebuilt.sqlite < hybrid/planning_queries.sql
```

The first command exercises the Part I cases and core constraints on a fresh database. The second regenerates the curated tables and text from the bundled raw inputs and checks the hashes. The third rebuilds the database, compares the normalized joins with the curated observations, checks the business diagnostic view, and checks the bundled cloud receipt. The last command traces the sample plan to county prevalence estimates and documentation.

The cloud copy uses private Google Drive storage for the public lake files. Every submitted lake data file and the manifest were read back and checked. The ZIP includes the data needed to validate the project offline. It contains no storage credentials. A fresh collection is described in `lake/README.md`; public upstream responses can change independently of the frozen submission snapshot.
