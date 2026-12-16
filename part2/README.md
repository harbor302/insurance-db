# Insurance database project · Part II

Yuhan Ma (ym3447) and Harbor Liu (hl6597) · CSCI-GA.2433-001 · Fall 2026

Part II converts the Part I ER model into a relational schema and links insurance plans to county health estimates from CDC PLACES and articles from MedlinePlus.

## Run the sample queries

From `part2/`, use SQLite 3.37+ to query the included database.

```sh
sqlite3 -header -column insurance.sqlite < hybrid/planning_queries.sql
```

The queries return 10 county health estimates and 5 articles for plan `PLAN_AH`.

## Verify and rebuild

Run with Python 3.9+ and SQLite 3.37+.

```sh
python3 -B model/verify_core.py
python3 -B lake/collect_lake.py verify
python3 -B build_database.py --output rebuilt.sqlite
```

## Project files

| File or folder | Contents |
| --- | --- |
| [report.docx](report.docx) | Schema design, optimization and data sources |
| [model/](model/) | Core tables, keys and business rules |
| [lake/](lake/) | CDC PLACES data and MedlinePlus articles |
| [hybrid/](hybrid/) | Tables and queries linking plans to health data |
| [insurance.sqlite](insurance.sqlite) | SQLite database with synthetic insurance transactions |
