-- A traceability example. Add analytic or actuarial outputs only in a later phase.
SELECT plan_id, county_fips, county_name, release_year, estimate_year,
       measure_id, measure_name, planning_use, prevalence_pct, lower_ci_pct,
       upper_ci_pct, source_object_id, relative_path
FROM v_plan_observations
WHERE plan_id = 'PLAN_AH'
ORDER BY county_fips, release_year, measure_id;

-- A separately grained bibliography links evidence topics to raw and text files.
SELECT measure_id, title, source_version, text_path, verified_remote_id
FROM v_plan_documents
WHERE plan_id = 'PLAN_AH'
ORDER BY measure_id, source_version;
