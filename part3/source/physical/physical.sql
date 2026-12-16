-- Name: Yuhan Ma | NetID: ym3447
-- Team: Yuhan Ma and Harbor Liu. Physical additions to the unchanged Part II schema.
-- Column order follows actual lookup predicates. Existing indexes/constraints remain.
CREATE INDEX IF NOT EXISTS p3_observation_measure_rank
 ON LakeObservation(measure_id, prevalence_pct DESC, county_fips, source_object_id,
                    lower_ci_pct, upper_ci_pct);
CREATE INDEX IF NOT EXISTS p3_invoice_open_due
 ON Invoice(billing_account_id, due_on, invoice_id) WHERE paid_on IS NULL;
CREATE INDEX IF NOT EXISTS p3_membership_open_customer
 ON AccountMember(customer_id, account_id, valid_from, membership_id) WHERE valid_to IS NULL;

-- A refresh batch is committed atomically with its derived rows. The input digest
-- covers all rows in v_plan_observations, not merely the source file timestamp.
CREATE TABLE IF NOT EXISTS PhysicalRefreshRun (
 run_id TEXT PRIMARY KEY,
 refreshed_utc TEXT NOT NULL,
 source_row_count INTEGER NOT NULL CHECK(source_row_count >= 0),
 input_sha256 TEXT NOT NULL CHECK(length(input_sha256) = 64),
 definition_version TEXT NOT NULL
) STRICT;
CREATE TABLE IF NOT EXISTS PlanMeasureSummary (
 plan_id TEXT NOT NULL REFERENCES ProductPlan(plan_id),
 source_object_id TEXT NOT NULL REFERENCES LakeExtract(source_object_id),
 measure_id TEXT NOT NULL REFERENCES LakeMeasure(measure_id),
 county_count INTEGER NOT NULL CHECK(county_count > 0),
 mean_county_prevalence_pct REAL NOT NULL CHECK(mean_county_prevalence_pct BETWEEN 0 AND 100),
 minimum_county_prevalence_pct REAL NOT NULL,
 maximum_county_prevalence_pct REAL NOT NULL,
 refresh_run_id TEXT NOT NULL REFERENCES PhysicalRefreshRun(run_id),
 PRIMARY KEY(plan_id, source_object_id, measure_id),
 CHECK(minimum_county_prevalence_pct <= mean_county_prevalence_pct),
 CHECK(mean_county_prevalence_pct <= maximum_county_prevalence_pct)
) STRICT, WITHOUT ROWID;
