# Part III physical database

Name: Yuhan Ma  
NetID: ym3447  
Team: Yuhan Ma and Harbor Liu (hl6597)

The implementation continues Part II's SQLite database. It preserves the 104 inherited table definitions and rows, including 89 original enterprise entities, two reporting snapshots, and 13 lake relations. It adds two physical reporting relations and three indexes. The database is deployed locally; cloud analytics and any integrated ML tables are separate stages of the project.

## Reproduce

From this directory, run `python3 -B deploy.py` with SQLite 3.37 or newer. It reads `../../input/part2/` and writes under `../../reproduced/`. This example uses custom paths.

```sh
python3 -B deploy.py --part2 PATH_TO_PART2 --output OUTPUT_DIRECTORY --evidence EVIDENCE_DIRECTORY
```

The original Part II inputs are read only. `deploy.py` refuses output/evidence directories inside the immutable Part II inputs and publishes its validated database atomically from a temporary staging directory. It replaces only its own stage database and generated outputs. Do not use it to refresh an integrated database containing additional ML tables. Instead:

```sh
python3 -B refresh_summary.py path/to/insurance_part3.sqlite --check-only
python3 -B refresh_summary.py path/to/insurance_part3.sqlite
```

`physical.sql` contains the incremental design. `physical_schema.sql` is the executed complete schema, including inherited checks, keys, views, and indexes. `schema_inventory.csv` lists every deployed relation, its key, index names, and row count. `results.json` records the actual run and query plans; logs retain full checks. The output database contains only the original synthetic insurance fixture and the real bundled public lake data. Scale benchmark rows are discarded with their separate temporary database.

## Physical choices

| Technique | Applied design and reason | Cost or boundary |
|---|---|---|
| Covering index | `p3_observation_measure_rank(measure_id, prevalence_pct DESC, county_fips, source_object_id, lower_ci_pct, upper_ci_pct)` supports ordered retrieval of county-extract observations across the archive for a selected measure without a separate sort or table lookup in the measured plan. | Additional storage and maintenance; the table's original county-first index is retained for county-scoped plan joins. |
| Partial index | `p3_invoice_open_due(billing_account_id,due_on,invoice_id) WHERE paid_on IS NULL` supports the unpaid-invoice work queue, with due-date range and deterministic ordering. | Closing an invoice removes an index entry; paid-history queries use inherited indexes. |
| Partial index | `p3_membership_open_customer(customer_id,account_id,valid_from,membership_id) WHERE valid_to IS NULL` supports retrieving open membership episodes during quotation. | “Open” means no recorded end date; a caller must additionally check `valid_from <= as_of` before treating a future episode as effective. Historical queries remain separate. This index is not assigned a measured scale speedup. |
| Clustering | The new summary uses `STRICT, WITHOUT ROWID`, arranging its composite primary key as the table's storage key. | Restricted to the small purpose-built relation; broad conversion of inherited tables would create migration risk without measured benefit. |
| Selective materialization | `PlanMeasureSummary` stores one row per plan, source extract, and measure. `PhysicalRefreshRun` records input digest, input count, definition version, and timestamp. | An explicit atomic refresh is required after observations or plan scope change. A read-only check compares the source digest, full grouped values and refresh metadata, including a valid empty scope; automatic scheduled refresh is a production follow-up. |
| Partitioning | No relational table partitioning is introduced for this small SQLite deployment. The lake already separates source and snapshot paths. | Source/year lake organization is not claimed to provide relational partition pruning. A future server-based deployment can consider year/source partitions after measuring retention and workload needs. |
| Runtime and durability | Deployment enables foreign keys, WAL, and synchronous FULL; refresh obtains the writer lock before reading source rows. `ANALYZE` supplies statistics. | SQLite still has one writer at a time. WAL databases must remain on local storage, not a cloud-synced network filesystem. Enable foreign keys and the synchronous policy on every connection. |

The materialized value is a simple, unweighted mean of published county prevalence percentages within a plan's configured county set. It is a navigation summary, not a pooled statewide estimate, predicted individual probability, causal effect, or insurance price. The original confidence limits remain accessible in the detailed view; no combined confidence interval is invented. The summary keeps extract identity to avoid averaging different releases together.

## Benchmark interpretation

Two queries are evaluated before and after indexing on the same constrained schema and data. The separate scale fixture adds 120,000 synthetic invoices and creates 99 relabeled simulation extracts alongside the original extract, producing 31,000 observation rows. These cloned values are a workload fixture, not longitudinal evidence. Both stages run `ANALYZE`, five warmups, and 31 fully consumed queries. Result hashes must agree. Warm-cache timing on one machine is diagnostic evidence, not a production latency guarantee. The test does not measure concurrency, network traffic, or cold storage. See `results.json` for the actual medians, range, plans, and storage change.

The measure-ranking workload ranks county-extract records across the archive; it does not deduplicate counties or claim to select only the latest release. A current-year business query must select its approved extract explicitly. The deployed 310-row dataset is also measured separately. Its very small size can make indexing immaterial; the large simulation is used to expose access-path scaling. No speedup is claimed for the new summary or open-membership index without a corresponding workload experiment.

## Verification and operational boundary

The rebuild compares all 104 supplied table definitions and sorted row sets with the delivered Part II database. It reruns all 37 core fixture queries, ten negative DDL cases, three business-rule mutations, the lake's raw-to-curated and manifest checks, the 310-row normalized reconstruction, and the 10-row plan-evidence join. Foreign-key and integrity audits pass. Summary values equal the direct grouped view; a changed source produces a different digest. Additional regression checks reject altered summaries and missing databases, accept correctly refreshed empty scope, preserve database bytes during check-only operation, and prevent direct deployment into input directories. The new refresh transaction is tested with an injected failed insert to ensure rollback preserves the previous snapshot.

Business-rule diagnostics are checks, not a claim that every temporal or aggregate invariant is enforced by triggers. No quote application has been implemented; the workflow model and transaction design are documented elsewhere in the submission. The database contains no real policyholder data.

## References

- SQLite, [Query Planning](https://www.sqlite.org/queryplanner.html): composite and covering access paths.
- SQLite, [Partial Indexes](https://www.sqlite.org/partialindex.html): predicate-scoped index entries.
- SQLite, [WITHOUT ROWID Optimization](https://www.sqlite.org/withoutrowid.html): primary-key clustered storage.
- SQLite, [Write-Ahead Logging](https://www.sqlite.org/wal.html): concurrency and local-filesystem limitations.

Official documentation consulted December 3, 2026. The measured choices and limits above are this project's engineering decisions.

Regression checks run only on temporary copies:

```sh
python3 -B test_refresh.py PATH_TO_DATABASE --part2 PATH_TO_PART2 --output TEST_EVIDENCE_JSON
```
