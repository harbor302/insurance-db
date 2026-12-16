# Insurance database project

Yuhan Ma and Harbor Liu · CSCI-GA.2433-001 · Fall 2026

Reviewers use the Part III model to recommend health articles. Members can compare coverage options, get a quote and accept it within 24 hours. Each policy keeps the reading list from its quote.

## Run Part IV

From the project root on macOS or Linux, use Python 3.12 and SQLite 3.38+.

```sh
python3.12 -m venv .venv
.venv/bin/python -m pip install -r part4/requirements.txt
.venv/bin/python part4/app.py
```

Open <http://127.0.0.1:5084/>. On macOS, double-click `Run-Part-IV.command` to run it again.

## Demo

1. Click **Switch to reviewer**. Under **Add source**, click **Use example**, then **Train and review**.
2. Review the suggested articles, enter a reason and click **Approve and publish**. Edition 2 now has three articles.
3. Click **Switch to member**, select dependent coverage and click **Get quote**. The annual premium is $816.
4. Click **Change coverage**, add specified disease coverage and get a new quote for $912. Accept the terms and click **Issue policy**.

To try automatic import, save a UTF-8 `.txt` file with at least 20 English words in `part4/var/inbox/`. Refresh **Review desk** after a few seconds.

## Tests and audit

```sh
PYTHONPATH=part4 .venv/bin/python -B -m unittest discover -s part4/tests
.venv/bin/python -B part4/benchmark.py
sqlite3 part4/var/insurance.sqlite < part4/audit.sql
```

## Project files

| Part | Contents |
| --- | --- |
| [I](part1/) | ER model, business rules and report |
| [II](part2/) | Logical schema, data lake, CDC PLACES and MedlinePlus data |
| [III](part3/) | SQLite database, trained models, cloud results and [reproduction steps](part3/README-reproduction.md) |
| [IV](part4/) | Flask app, SQLAlchemy models, tests, [workflow](part4/docs/business-workflow.png) and [architecture](part4/docs/reference-architecture.png) |
