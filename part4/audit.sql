-- SQLite CLI. Run against the working copy. The connection only reads data.
.bail on
.headers on
.mode column
PRAGMA query_only = ON;
BEGIN;
SELECT plan_id, count(*) AS baseline_scores FROM v_plan_topic_evidence
WHERE plan_id = 'PLAN_AH' AND run_id = 'text-nmf-v1' GROUP BY plan_id;
SELECT t.run_id, t.document_count AS documents,
       count(s.document_version_id) AS scored,
       CASE WHEN r.status = 'pending' AND EXISTS (
           SELECT 1 FROM P4TextVersion v JOIN P4TextVersion newer ON newer.document_id = v.document_id
           WHERE v.document_version_id = r.document_version_id AND newer.version > v.version
       ) THEN 'superseded' ELSE coalesce(r.status, 'baseline') END AS decision,
       p.sequence AS edition
FROM P4TextRun t
LEFT JOIN P4TextScore s USING (run_id)
LEFT JOIN P4PlanReview r USING (run_id)
LEFT JOIN P4PlanPublication p ON p.run_id = t.run_id
GROUP BY t.run_id, t.document_count, r.status, p.sequence ORDER BY t.sequence;

SELECT filename, state, detail FROM P4InputReceipt ORDER BY filename;
SELECT p.sequence AS edition, p.run_id, a.value ->> '$.title' AS title,
       CASE WHEN a.key > 0 THEN round(a.value ->> '$.similarity', 4) END AS similarity
FROM P4PlanPublication p, json_each(p.articles) a
ORDER BY p.sequence, a.key;

SELECT old.annual_total_cents AS previous_cents, revised.annual_total_cents AS revised_cents,
       old.contract_id IS NOT NULL AS previous_issued, revised.contract_id IS NOT NULL AS revised_issued
FROM P4Quote old JOIN P4Quote revised ON revised.quote_id = old.replaced_by;

-- Trace each policy to its approved reading and the underlying premium assessments.
SELECT c.contract_number, c.status, p.sequence AS edition, p.run_id, q.annual_total_cents AS quoted_cents,
       sum(round(100 * cp.annualized_amount, 0)) AS written_cents,
       count(cp.premium_id) AS premiums,
       (SELECT count(*) FROM PolicyEvent e WHERE e.contract_id=c.contract_id AND e.event_kind='ISSUED') AS issue_events
FROM P4Quote q
JOIN Contract c ON c.contract_id=q.contract_id
JOIN P4PlanPublication p ON p.publication_id=q.publication_id
LEFT JOIN ContractBenefit b ON b.contract_id=c.contract_id
LEFT JOIN ContractPremium cp ON cp.benefit_id=b.benefit_id
GROUP BY c.contract_id, c.contract_number, c.status, p.sequence, p.run_id, q.annual_total_cents
ORDER BY c.contract_number;

SELECT c.contract_number, b.benefit_kind, cp.annualized_amount AS annual_usd, cp.sale_state_code AS state
FROM P4Quote q
JOIN Contract c ON c.contract_id=q.contract_id
JOIN ContractBenefit b ON b.contract_id=c.contract_id
JOIN ContractPremium cp ON cp.benefit_id=b.benefit_id
ORDER BY c.contract_number, b.benefit_kind;
PRAGMA integrity_check;
SELECT count(*) AS foreign_key_violations FROM pragma_foreign_key_check;
SELECT count(*) AS business_rule_violations FROM vCoreBusinessViolation;
COMMIT;
