-- Name: Yuhan Ma | NetID: ym3447
-- Full integrated deployed model, including original Part II and Part III additions.
CREATE VIEW vCoreBusinessViolation AS
WITH RECURSIVE
manager_ancestor(root_contract_id, ancestor_id) AS (
    SELECT manager_contract_id, parent_contract_id
    FROM ManagerContract WHERE parent_contract_id IS NOT NULL
    UNION
    SELECT a.root_contract_id, m.parent_contract_id
    FROM manager_ancestor a JOIN ManagerContract m ON m.manager_contract_id = a.ancestor_id
    WHERE m.parent_contract_id IS NOT NULL
),
production_ancestry(credit_id, credited_on, org_unit_id) AS (
    SELECT pc.credit_id, pc.credited_on, u.org_unit_id
    FROM ProductionCredit pc JOIN ContractPremium p USING (premium_id)
    JOIN AssociateGeography g ON p.geography_assignment_id = g.assignment_id
    JOIN OrgUnit u ON g.org_unit_id = u.org_unit_id
    WHERE u.valid_from <= pc.credited_on AND (u.valid_to IS NULL OR u.valid_to > pc.credited_on)
    UNION
    SELECT a.credit_id, a.credited_on, parent.org_unit_id
    FROM production_ancestry a JOIN OrgUnit child USING (org_unit_id)
    JOIN OrgUnit parent ON child.parent_unit_id = parent.org_unit_id
    WHERE parent.valid_from <= a.credited_on
      AND (parent.valid_to IS NULL OR parent.valid_to > a.credited_on)
)
SELECT 'ACCOUNT_BILLING_OVERLAP' AS rule_id, b.routing_id AS record_id
FROM AccountBilling b
JOIN AccountBilling c
  ON c.account_id = b.account_id
 AND c.line_of_business = b.line_of_business
 AND c.employee_class = b.employee_class
 AND c.relationship_type = b.relationship_type
 AND c.routing_id > b.routing_id
 AND (c.valid_to IS NULL OR b.valid_from < c.valid_to)
 AND (b.valid_to IS NULL OR c.valid_from < b.valid_to)
UNION ALL
SELECT 'ACCOUNT_MEMBER_OVERLAP', m.membership_id
FROM AccountMember m
JOIN AccountMember n
  ON n.account_id = m.account_id
 AND n.customer_id = m.customer_id
 AND n.membership_id > m.membership_id
 AND (n.valid_to IS NULL OR m.valid_from < n.valid_to)
 AND (m.valid_to IS NULL OR n.valid_from < m.valid_to)
UNION ALL
SELECT 'SCOPED_ROLE_DOMAIN', a.assignment_id FROM AccountAdmin a
JOIN RoleType r USING (role_id) WHERE r.domain <> 'ACCOUNT_ADMIN'
UNION ALL
SELECT 'SCOPED_ROLE_DOMAIN', a.assignment_id FROM AccountAssociate a
JOIN RoleType r USING (role_id) WHERE r.domain <> 'ACCOUNT_ASSOCIATE'
UNION ALL
SELECT 'SCOPED_ROLE_DOMAIN', m.manager_contract_id FROM ManagerContract m
JOIN RoleType r USING (role_id) WHERE r.domain <> 'ACCOUNT_ASSOCIATE'
UNION ALL
SELECT 'SCOPED_ROLE_DOMAIN', p.party_id FROM ContractParty p
JOIN RoleType r USING (role_id) WHERE r.domain <> 'CONTRACT_PARTY'
UNION ALL
SELECT 'DBA_WRITING_ASSOCIATE', w.writing_number_id FROM WritingNumber w
JOIN AssociateDBA d USING (dba_id) WHERE d.associate_id <> w.associate_id
UNION ALL
SELECT 'LICENSE_WRITING_SCOPE', a.authorization_id FROM LicenseWritingNumber a
JOIN License l USING (license_id)
JOIN WritingNumber w USING (writing_number_id)
WHERE l.associate_id <> w.associate_id OR a.valid_from < l.issued_on
   OR a.valid_from > l.expires_on
   OR a.valid_to > date(l.expires_on, '+1 day')
UNION ALL
SELECT 'MANAGER_CONTRACT_PARENT_PERIOD', child.manager_contract_id
FROM ManagerContract child
JOIN ManagerContract parent ON child.parent_contract_id = parent.manager_contract_id
WHERE child.valid_from < parent.valid_from
   OR (parent.valid_to IS NOT NULL
     AND (child.valid_to IS NULL OR child.valid_to > parent.valid_to))
UNION ALL
SELECT 'MANAGER_CONTRACT_CYCLE', root_contract_id
FROM manager_ancestor WHERE root_contract_id = ancestor_id
UNION ALL
SELECT 'ORG_UNIT_PARENT_SCOPE', child.org_unit_id
FROM OrgUnit child JOIN OrgUnit parent ON child.parent_unit_id = parent.org_unit_id
WHERE parent.unit_type <> CASE child.unit_type
      WHEN 'STATE_OPERATION' THEN 'TERRITORY'
      WHEN 'STATE_DIVISION' THEN 'STATE_OPERATION'
      WHEN 'REGION' THEN 'STATE_DIVISION'
      WHEN 'DISTRICT' THEN 'REGION'
      END
   OR child.valid_from < parent.valid_from
   OR (parent.valid_to IS NOT NULL
     AND (child.valid_to IS NULL OR child.valid_to > parent.valid_to))
UNION ALL
SELECT 'REGION_POSTAL_AREA_TYPE', p.coverage_id FROM RegionPostalArea p
JOIN OrgUnit u ON p.region_id = u.org_unit_id WHERE u.unit_type <> 'REGION'
UNION ALL
SELECT 'POSITION_SCOPE', p.position_id FROM OrgPosition p
JOIN OrgUnit u USING (org_unit_id)
JOIN RoleType r USING (role_id)
WHERE r.domain <> CASE u.unit_type
      WHEN 'STATE_OPERATION' THEN 'STATE'
      WHEN 'STATE_DIVISION' THEN 'STATE'
      ELSE u.unit_type
      END
   OR ((u.unit_type = 'TERRITORY') <> (p.employee_id IS NOT NULL))
   OR p.valid_from < u.valid_from
   OR (u.valid_to IS NOT NULL AND (p.valid_to IS NULL OR p.valid_to > u.valid_to))
UNION ALL
SELECT 'GEOGRAPHY_ASSIGNMENT_PERIOD', g.assignment_id FROM AssociateGeography g
JOIN OrgUnit u USING (org_unit_id)
WHERE g.valid_from < u.valid_from
   OR (u.valid_to IS NOT NULL AND (g.valid_to IS NULL OR g.valid_to > u.valid_to))
UNION ALL
SELECT 'GEOGRAPHY_ASSIGNMENT_OVERLAP', g.assignment_id
FROM AssociateGeography g
JOIN AssociateGeography h
  ON h.associate_id = g.associate_id AND h.assignment_id > g.assignment_id
 AND (h.valid_to IS NULL OR g.valid_from < h.valid_to)
 AND (g.valid_to IS NULL OR h.valid_from < g.valid_to)
UNION ALL
SELECT 'CONTRACT_ORIGIN_MEMBERSHIP', c.contract_id
FROM Contract c JOIN AccountMember m ON c.origin_membership_id = m.membership_id
WHERE c.account_id IS NOT m.account_id
   OR NOT EXISTS (
       SELECT 1 FROM ContractParty p
       WHERE p.contract_id = c.contract_id AND p.customer_id = m.customer_id
       UNION ALL
       SELECT 1 FROM ContractBenefit b JOIN BenefitParty p USING (benefit_id)
       WHERE b.contract_id = c.contract_id AND p.customer_id = m.customer_id
   )
UNION ALL
SELECT 'CONTRACT_ACTIVE_MINIMUMS', c.contract_id FROM Contract c
WHERE c.status = 'ACTIVE'
  AND (
     NOT EXISTS (SELECT 1 FROM ContractBenefit b WHERE b.contract_id = c.contract_id)
     OR NOT EXISTS (
         SELECT 1 FROM ContractParty p JOIN RoleType r USING (role_id)
         WHERE p.contract_id = c.contract_id
           AND r.domain = 'CONTRACT_PARTY' AND r.role_code = 'OWNER'
     )
  )
UNION ALL
SELECT 'CONTRACT_DETAIL_KIND', c.contract_id FROM Contract c
LEFT JOIN PolicyDetail d USING (contract_id)
WHERE d.kind IS NULL OR d.kind <> c.policy_kind
UNION ALL
SELECT 'BENEFIT_ACTIVE_MINIMUMS', b.benefit_id
FROM ContractBenefit b JOIN Contract c USING (contract_id)
WHERE c.status = 'ACTIVE' AND b.valid_to IS NULL
  AND (
      NOT EXISTS (SELECT 1 FROM ContractPremium p WHERE p.benefit_id = b.benefit_id)
      OR NOT EXISTS (SELECT 1 FROM BenefitParty p WHERE p.benefit_id = b.benefit_id)
  )
UNION ALL
SELECT 'BENEFIT_DETAIL_KIND', d.benefit_id FROM BenefitDetail d
JOIN ContractBenefit b USING (benefit_id) JOIN Contract c USING (contract_id)
WHERE d.kind <> c.policy_kind
UNION ALL
SELECT 'PREMIUM_DETAIL_KIND', d.premium_id FROM PremiumDetail d
JOIN ContractPremium p USING (premium_id) JOIN ContractBenefit b USING (benefit_id)
JOIN Contract c USING (contract_id) WHERE d.kind <> c.policy_kind
UNION ALL
SELECT 'BENEFIT_RIDER_PLAN', b.benefit_id FROM ContractBenefit b
JOIN ProductRider r USING (rider_id) JOIN Contract c USING (contract_id)
WHERE r.plan_id <> c.plan_id
UNION ALL
SELECT 'PREMIUM_SALE_SCOPE', p.premium_id
FROM ContractPremium p
JOIN ManagerContract m ON m.manager_contract_id = p.selling_contract_id
JOIN WritingNumber w USING (writing_number_id)
JOIN AssociateGeography g ON g.assignment_id = p.geography_assignment_id
JOIN ContractBenefit b USING (benefit_id)
JOIN Contract c USING (contract_id)
JOIN ProductPlan pl ON pl.plan_id = c.plan_id
JOIN ProductSeries s USING (series_id)
WHERE g.associate_id <> w.associate_id
   OR p.app_signed_on < g.valid_from OR p.app_signed_on >= g.valid_to
   OR p.app_signed_on < m.valid_from OR p.app_signed_on >= m.valid_to
   OR NOT EXISTS (
       SELECT 1 FROM License l JOIN LicenseWritingNumber a USING (license_id)
       WHERE a.writing_number_id = w.writing_number_id
         AND l.associate_id = w.associate_id AND l.state_code = p.sale_state_code
         AND l.line_of_business = s.line_of_business
         AND p.app_signed_on BETWEEN l.issued_on AND l.expires_on
         AND p.app_signed_on >= a.valid_from
         AND (a.valid_to IS NULL OR p.app_signed_on < a.valid_to)
   )
UNION ALL
SELECT 'COMMISSION_CHAIN', c.allocation_id
FROM PremiumCommission c JOIN ContractPremium p USING (premium_id)
JOIN ManagerContract m ON m.manager_contract_id = c.manager_contract_id
WHERE (c.manager_contract_id <> p.selling_contract_id
       AND NOT EXISTS (
           SELECT 1 FROM manager_ancestor a
           WHERE a.root_contract_id = p.selling_contract_id
             AND a.ancestor_id = c.manager_contract_id
       ))
   OR c.earned_on < m.valid_from OR c.earned_on >= m.valid_to
UNION ALL
SELECT 'PRODUCTION_UNIT_OR_POSITION', pc.credit_id
FROM ProductionCredit pc LEFT JOIN OrgPosition p USING(position_id)
WHERE NOT EXISTS (
    SELECT 1 FROM production_ancestry a
    WHERE a.credit_id = pc.credit_id AND a.org_unit_id = pc.org_unit_id
)
OR (pc.position_id IS NOT NULL AND
    (p.org_unit_id <> pc.org_unit_id
     OR pc.credited_on < p.valid_from OR pc.credited_on >= p.valid_to))
UNION ALL
SELECT 'INVOICE_PREMIUM_CONTRACT', d.detail_id
FROM InvoiceDetail d
JOIN ContractPremium p USING (premium_id)
JOIN ContractBenefit b USING (benefit_id)
WHERE d.contract_id <> b.contract_id
UNION ALL
SELECT 'INVOICE_ALLOCATION_ACCOUNT', g.grouping_id
FROM InvoiceGrouping g
JOIN Invoice i USING (invoice_id)
JOIN BillingRemittance b ON b.allocation_id = g.billing_allocation_id
WHERE i.billing_account_id <> b.billing_account_id
UNION ALL
SELECT 'CLAIM_PARTICIPANT_SCOPE', p.participant_id
FROM ClaimParticipant p
JOIN CoverageClaim cc USING (coverage_claim_id)
JOIN ContractBenefit b USING (benefit_id)
JOIN Claim c ON c.claim_id = cc.claim_id
WHERE p.claim_id <> cc.claim_id OR p.contract_id <> b.contract_id
   OR NOT EXISTS (
       SELECT 1 FROM BenefitParty x
       WHERE x.benefit_id = b.benefit_id AND x.customer_id = p.covered_customer_id
         AND x.party_role = 'COVERED_PARTY' AND c.claim_date >= x.valid_from
         AND (x.valid_to IS NULL OR c.claim_date < x.valid_to)
   )
UNION ALL
SELECT 'CLAIM_NOTE_SCOPE', n.note_id
FROM ClaimNote n JOIN CoverageClaim cc USING (coverage_claim_id)
JOIN ContractBenefit b USING (benefit_id)
WHERE n.claim_id <> cc.claim_id OR n.contract_id <> b.contract_id;

CREATE VIEW v_plan_county_model_evaluation AS
 SELECT ps.plan_id,e.*,o.lower_ci_pct,o.upper_ci_pct
 FROM PlanEvidenceScope ps JOIN CountyModelEvaluation e USING(county_fips)
 JOIN LakeObservation o USING(source_object_id,county_fips,measure_id);

CREATE VIEW v_plan_documents AS
SELECT p.plan_id, m.measure_id, d.document_id, d.title, d.canonical_url,
       v.source_version, raw.relative_path AS source_xml_path,
       t.relative_path AS text_path, t.sha256 AS text_sha256,
       r.provider AS storage_provider, r.remote_id AS verified_remote_id
FROM "ProductPlan" AS p
JOIN PlanEvidenceMeasure AS e ON e.plan_id = p.plan_id
JOIN LakeDocumentMeasure AS m ON m.measure_id = e.measure_id
JOIN LakeDocument AS d ON d.document_id = m.document_id
JOIN LakeDocumentVersion AS v ON v.document_id = d.document_id
JOIN LakeObject AS raw ON raw.object_id = v.raw_object_id
JOIN LakeObject AS t ON t.object_id = v.text_object_id
LEFT JOIN LakeCloudReplica AS r ON r.object_id = t.object_id;

CREATE VIEW v_plan_observations AS
SELECT p.plan_id, p.plan_name, c.state_code, g.county_fips, c.county_name,
       x.release_year, m.estimate_year, x.value_type, o.measure_id, d.measure_name,
       e.planning_use, o.prevalence_pct, o.lower_ci_pct, o.upper_ci_pct,
       n.population_total, n.population_adults, o.source_object_id, a.relative_path
FROM "ProductPlan" AS p
JOIN PlanEvidenceScope AS s ON s.plan_id = p.plan_id
JOIN LakeCounty AS g ON g.county_fips = s.county_fips
JOIN "County" AS c ON c.county_id = g.county_id
JOIN PlanEvidenceMeasure AS e ON e.plan_id = p.plan_id
JOIN LakeObservation AS o ON o.county_fips = s.county_fips AND o.measure_id = e.measure_id
JOIN LakePopulation AS n ON n.source_object_id = o.source_object_id
                        AND n.county_fips = o.county_fips
JOIN LakeExtract AS x ON x.source_object_id = o.source_object_id
JOIN LakeExtractMeasure AS m ON m.source_object_id = o.source_object_id
                            AND m.measure_id = o.measure_id
JOIN LakeMeasure AS d ON d.measure_id = o.measure_id
JOIN LakeObject AS a ON a.object_id = o.source_object_id;

CREATE VIEW v_plan_topic_evidence AS
 SELECT pm.plan_id,pm.measure_id,d.document_id,d.title,d.source_url,d.raw_object_id,
 s.run_id,s.topic_id,s.normalized_loading
 FROM PlanEvidenceMeasure pm JOIN LakeDocumentMeasure lm USING(measure_id)
 JOIN AnalyticsDocument d ON d.canonical_document_id=lm.document_id
 JOIN AnalyticsDocumentTopic s USING(document_id);

CREATE TABLE "Account" (
    "account_id" TEXT NOT NULL,
    "company_code" TEXT NOT NULL,
    "account_name" TEXT NOT NULL,
    "account_name2" TEXT NOT NULL,
    "address1" TEXT NOT NULL,
    "address2" TEXT NOT NULL,
    "city" TEXT NOT NULL,
    "state" TEXT NOT NULL,
    "postal_code" TEXT NOT NULL,
    "status" TEXT NOT NULL,
    "established_on" TEXT NOT NULL,
    "tax_id_number" TEXT,
    "group_number" TEXT,
    "legacy_flex_id" TEXT,
    "industry_description" TEXT,
    "standard_industry_code" TEXT,
    "location_phone" TEXT,
    "address_information_source" TEXT,
    "web_address" TEXT,
    "special_handling_code" TEXT,
    "disability_offering_tax_status" TEXT,
    "data_confidence_level" TEXT,
    "dual_company_flag" INTEGER,
    "complex_account_flag" INTEGER,
    "multi_location_account_flag" INTEGER,
    "peo_flag" INTEGER,
    "transit_one_flag" INTEGER,
    "hsa_flag" INTEGER,
    "hra_flag" INTEGER,
    "number_of_employees" TEXT,
    "no_ouststanding_invoices" TEXT,
    "no_months_inactive" TEXT,
    "last_bill_count" TEXT,
    "number_of_employess_date" TEXT,
    "activity_status_date" TEXT,
    "plan_year_start_date" TEXT,
    "plan_year_end_date" TEXT,
    "subsequent_year_start_date" TEXT,
    "last_invoice_paid_date" TEXT,
    "last_invoice_paid_due_date" TEXT,
    "last_invoice_gen_date" TEXT,
    "next_invoice_gen_date" TEXT,
    "last_service_call_date" TEXT,
    "disability_offering_start_date" TEXT,
    "scheduled_lapse_date" TEXT,
    "percent_by_line_of_business" TEXT,
    PRIMARY KEY ("account_id"),
    UNIQUE ("company_code", "account_name", "account_name2", "address1", "address2", "city", "state", "postal_code"),
    FOREIGN KEY ("company_code") REFERENCES "Company" ("company_code") ON DELETE RESTRICT,
    CONSTRAINT "ck_account_id_id" CHECK ((length("account_id") > 0 AND instr("account_id", char(0)) = 0)),
    CONSTRAINT "ck_established_on_date" CHECK ((date("established_on", '+0 days') IS "established_on")),
    CONSTRAINT "ck_dual_company_flag_boolean" CHECK ("dual_company_flag" IS NULL OR ("dual_company_flag" IN (0, 1))),
    CONSTRAINT "ck_complex_account_flag_boolean" CHECK ("complex_account_flag" IS NULL OR ("complex_account_flag" IN (0, 1))),
    CONSTRAINT "ck_multi_location_account_flag_boolean" CHECK ("multi_location_account_flag" IS NULL OR ("multi_location_account_flag" IN (0, 1))),
    CONSTRAINT "ck_peo_flag_boolean" CHECK ("peo_flag" IS NULL OR ("peo_flag" IN (0, 1))),
    CONSTRAINT "ck_transit_one_flag_boolean" CHECK ("transit_one_flag" IS NULL OR ("transit_one_flag" IN (0, 1))),
    CONSTRAINT "ck_hsa_flag_boolean" CHECK ("hsa_flag" IS NULL OR ("hsa_flag" IN (0, 1))),
    CONSTRAINT "ck_hra_flag_boolean" CHECK ("hra_flag" IS NULL OR ("hra_flag" IN (0, 1))),
    CONSTRAINT "ck_number_of_employees_decimal" CHECK ("number_of_employees" IS NULL OR (instr("number_of_employees", char(0)) = 0 AND (CASE WHEN substr("number_of_employees", 1, 1) = '-' THEN substr("number_of_employees", 2) ELSE "number_of_employees" END) GLOB '[0-9]*' AND (CASE WHEN substr("number_of_employees", 1, 1) = '-' THEN substr("number_of_employees", 2) ELSE "number_of_employees" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("number_of_employees", 1, 1) = '-' THEN substr("number_of_employees", 2) ELSE "number_of_employees" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("number_of_employees", 1, 1) = '-' THEN substr("number_of_employees", 2) ELSE "number_of_employees" END)) - length(replace((CASE WHEN substr("number_of_employees", 1, 1) = '-' THEN substr("number_of_employees", 2) ELSE "number_of_employees" END), '.', '')) <= 1)),
    CONSTRAINT "ck_no_ouststanding_invoices_decimal" CHECK ("no_ouststanding_invoices" IS NULL OR (instr("no_ouststanding_invoices", char(0)) = 0 AND (CASE WHEN substr("no_ouststanding_invoices", 1, 1) = '-' THEN substr("no_ouststanding_invoices", 2) ELSE "no_ouststanding_invoices" END) GLOB '[0-9]*' AND (CASE WHEN substr("no_ouststanding_invoices", 1, 1) = '-' THEN substr("no_ouststanding_invoices", 2) ELSE "no_ouststanding_invoices" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("no_ouststanding_invoices", 1, 1) = '-' THEN substr("no_ouststanding_invoices", 2) ELSE "no_ouststanding_invoices" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("no_ouststanding_invoices", 1, 1) = '-' THEN substr("no_ouststanding_invoices", 2) ELSE "no_ouststanding_invoices" END)) - length(replace((CASE WHEN substr("no_ouststanding_invoices", 1, 1) = '-' THEN substr("no_ouststanding_invoices", 2) ELSE "no_ouststanding_invoices" END), '.', '')) <= 1)),
    CONSTRAINT "ck_no_months_inactive_decimal" CHECK ("no_months_inactive" IS NULL OR (instr("no_months_inactive", char(0)) = 0 AND (CASE WHEN substr("no_months_inactive", 1, 1) = '-' THEN substr("no_months_inactive", 2) ELSE "no_months_inactive" END) GLOB '[0-9]*' AND (CASE WHEN substr("no_months_inactive", 1, 1) = '-' THEN substr("no_months_inactive", 2) ELSE "no_months_inactive" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("no_months_inactive", 1, 1) = '-' THEN substr("no_months_inactive", 2) ELSE "no_months_inactive" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("no_months_inactive", 1, 1) = '-' THEN substr("no_months_inactive", 2) ELSE "no_months_inactive" END)) - length(replace((CASE WHEN substr("no_months_inactive", 1, 1) = '-' THEN substr("no_months_inactive", 2) ELSE "no_months_inactive" END), '.', '')) <= 1)),
    CONSTRAINT "ck_last_bill_count_decimal" CHECK ("last_bill_count" IS NULL OR (instr("last_bill_count", char(0)) = 0 AND (CASE WHEN substr("last_bill_count", 1, 1) = '-' THEN substr("last_bill_count", 2) ELSE "last_bill_count" END) GLOB '[0-9]*' AND (CASE WHEN substr("last_bill_count", 1, 1) = '-' THEN substr("last_bill_count", 2) ELSE "last_bill_count" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("last_bill_count", 1, 1) = '-' THEN substr("last_bill_count", 2) ELSE "last_bill_count" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("last_bill_count", 1, 1) = '-' THEN substr("last_bill_count", 2) ELSE "last_bill_count" END)) - length(replace((CASE WHEN substr("last_bill_count", 1, 1) = '-' THEN substr("last_bill_count", 2) ELSE "last_bill_count" END), '.', '')) <= 1)),
    CONSTRAINT "ck_number_of_employess_date_date" CHECK ("number_of_employess_date" IS NULL OR (date("number_of_employess_date", '+0 days') IS "number_of_employess_date")),
    CONSTRAINT "ck_activity_status_date_date" CHECK ("activity_status_date" IS NULL OR (date("activity_status_date", '+0 days') IS "activity_status_date")),
    CONSTRAINT "ck_plan_year_start_date_date" CHECK ("plan_year_start_date" IS NULL OR (date("plan_year_start_date", '+0 days') IS "plan_year_start_date")),
    CONSTRAINT "ck_plan_year_end_date_date" CHECK ("plan_year_end_date" IS NULL OR (date("plan_year_end_date", '+0 days') IS "plan_year_end_date")),
    CONSTRAINT "ck_subsequent_year_start_date_date" CHECK ("subsequent_year_start_date" IS NULL OR (date("subsequent_year_start_date", '+0 days') IS "subsequent_year_start_date")),
    CONSTRAINT "ck_last_invoice_paid_date_date" CHECK ("last_invoice_paid_date" IS NULL OR (date("last_invoice_paid_date", '+0 days') IS "last_invoice_paid_date")),
    CONSTRAINT "ck_last_invoice_paid_due_date_date" CHECK ("last_invoice_paid_due_date" IS NULL OR (date("last_invoice_paid_due_date", '+0 days') IS "last_invoice_paid_due_date")),
    CONSTRAINT "ck_last_invoice_gen_date_date" CHECK ("last_invoice_gen_date" IS NULL OR (date("last_invoice_gen_date", '+0 days') IS "last_invoice_gen_date")),
    CONSTRAINT "ck_next_invoice_gen_date_date" CHECK ("next_invoice_gen_date" IS NULL OR (date("next_invoice_gen_date", '+0 days') IS "next_invoice_gen_date")),
    CONSTRAINT "ck_last_service_call_date_date" CHECK ("last_service_call_date" IS NULL OR (date("last_service_call_date", '+0 days') IS "last_service_call_date")),
    CONSTRAINT "ck_disability_offering_start_date_date" CHECK ("disability_offering_start_date" IS NULL OR (date("disability_offering_start_date", '+0 days') IS "disability_offering_start_date")),
    CONSTRAINT "ck_scheduled_lapse_date_date" CHECK ("scheduled_lapse_date" IS NULL OR (date("scheduled_lapse_date", '+0 days') IS "scheduled_lapse_date"))
) STRICT;

CREATE TABLE "AccountAdmin" (
    "assignment_id" TEXT NOT NULL,
    "account_id" TEXT NOT NULL,
    "admin_id" TEXT NOT NULL,
    "role_id" TEXT NOT NULL,
    "line_of_business" TEXT NOT NULL,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    PRIMARY KEY ("assignment_id"),
    UNIQUE ("account_id", "admin_id", "role_id", "line_of_business", "valid_from"),
    FOREIGN KEY ("account_id") REFERENCES "Account" ("account_id") ON DELETE RESTRICT,
    FOREIGN KEY ("admin_id") REFERENCES "Administrator" ("admin_id") ON DELETE RESTRICT,
    FOREIGN KEY ("role_id") REFERENCES "RoleType" ("role_id") ON DELETE RESTRICT,
    FOREIGN KEY ("line_of_business") REFERENCES "Product" ("line_of_business") ON DELETE RESTRICT,
    CONSTRAINT "ck_assignment_id_id" CHECK ((length("assignment_id") > 0 AND instr("assignment_id", char(0)) = 0)),
    CONSTRAINT "ck_account_id_id" CHECK ((length("account_id") > 0 AND instr("account_id", char(0)) = 0)),
    CONSTRAINT "ck_admin_id_id" CHECK ((length("admin_id") > 0 AND instr("admin_id", char(0)) = 0)),
    CONSTRAINT "ck_role_id_id" CHECK ((length("role_id") > 0 AND instr("role_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from)
) STRICT;

CREATE TABLE "AccountAlias" (
    "alias_id" TEXT NOT NULL,
    "account_id" TEXT NOT NULL,
    "source_system" TEXT NOT NULL,
    "source_record_id" TEXT NOT NULL,
    "source_version" TEXT NOT NULL,
    "original_record" TEXT NOT NULL,
    "ingested_at" TEXT NOT NULL,
    "alias_name" TEXT,
    "alias_address1" TEXT,
    "alias_address2" TEXT,
    "alias_city" TEXT,
    "alias_state" TEXT,
    "alias_zip" TEXT,
    "alias_phone" TEXT,
    "alias_e_mail_address" TEXT,
    "alias_fax" TEXT,
    PRIMARY KEY ("alias_id"),
    UNIQUE ("source_system", "source_record_id", "source_version"),
    FOREIGN KEY ("account_id") REFERENCES "Account" ("account_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_alias_id_id" CHECK ((length("alias_id") > 0 AND instr("alias_id", char(0)) = 0)),
    CONSTRAINT "ck_account_id_id" CHECK ((length("account_id") > 0 AND instr("account_id", char(0)) = 0)),
    CONSTRAINT "ck_ingested_at_timestamp" CHECK ((strftime('%Y-%m-%dT%H:%M:%SZ', "ingested_at", '+0 seconds') IS "ingested_at"))
) STRICT;

CREATE TABLE "AccountAssociate" (
    "assignment_id" TEXT NOT NULL,
    "account_id" TEXT NOT NULL,
    "manager_contract_id" TEXT NOT NULL,
    "role_id" TEXT NOT NULL,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    PRIMARY KEY ("assignment_id"),
    UNIQUE ("account_id", "manager_contract_id", "role_id", "valid_from"),
    FOREIGN KEY ("account_id") REFERENCES "Account" ("account_id") ON DELETE RESTRICT,
    FOREIGN KEY ("manager_contract_id") REFERENCES "ManagerContract" ("manager_contract_id") ON DELETE RESTRICT,
    FOREIGN KEY ("role_id") REFERENCES "RoleType" ("role_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_assignment_id_id" CHECK ((length("assignment_id") > 0 AND instr("assignment_id", char(0)) = 0)),
    CONSTRAINT "ck_account_id_id" CHECK ((length("account_id") > 0 AND instr("account_id", char(0)) = 0)),
    CONSTRAINT "ck_manager_contract_id_id" CHECK ((length("manager_contract_id") > 0 AND instr("manager_contract_id", char(0)) = 0)),
    CONSTRAINT "ck_role_id_id" CHECK ((length("role_id") > 0 AND instr("role_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from)
) STRICT;

CREATE TABLE "AccountBilling" (
    "routing_id" TEXT NOT NULL,
    "account_id" TEXT NOT NULL,
    "billing_account_id" TEXT NOT NULL,
    "line_of_business" TEXT NOT NULL,
    "employee_class" TEXT NOT NULL,
    "relationship_type" TEXT NOT NULL,
    "billing_frequency" TEXT NOT NULL,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    "non_billable_months" TEXT,
    "fsa_claims_reimbursement_method" TEXT,
    "fsa_plan_type" TEXT,
    "specification_code" TEXT,
    "account_type" TEXT,
    "department_code" TEXT,
    "r_code_account_flag" INTEGER,
    "r_code_assoc_flag" INTEGER,
    "r_code_customer_flag" INTEGER,
    "payment_card_flag" INTEGER,
    "fica_exemption_flag" INTEGER,
    "railroad_tax_exemption_flag" INTEGER,
    "high_deductible_medical_payment_plan_flag" INTEGER,
    "medical_health_insurance_flag" INTEGER,
    "single_point_billing_flag" INTEGER,
    "express_reconciliation_flag" INTEGER,
    "enrollment_period_length" TEXT,
    "fsa_urm_cap" TEXT,
    "contribution_percentage" TEXT,
    "fsa_service_fee" TEXT,
    "grace_period_length" TEXT,
    PRIMARY KEY ("routing_id"),
    UNIQUE ("account_id", "billing_account_id", "line_of_business", "employee_class", "relationship_type", "valid_from"),
    FOREIGN KEY ("account_id") REFERENCES "Account" ("account_id") ON DELETE RESTRICT,
    FOREIGN KEY ("billing_account_id") REFERENCES "BillingAccount" ("billing_account_id") ON DELETE RESTRICT,
    FOREIGN KEY ("line_of_business") REFERENCES "Product" ("line_of_business") ON DELETE RESTRICT,
    CONSTRAINT "ck_routing_id_id" CHECK ((length("routing_id") > 0 AND instr("routing_id", char(0)) = 0)),
    CONSTRAINT "ck_account_id_id" CHECK ((length("account_id") > 0 AND instr("account_id", char(0)) = 0)),
    CONSTRAINT "ck_billing_account_id_id" CHECK ((length("billing_account_id") > 0 AND instr("billing_account_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT "ck_r_code_account_flag_boolean" CHECK ("r_code_account_flag" IS NULL OR ("r_code_account_flag" IN (0, 1))),
    CONSTRAINT "ck_r_code_assoc_flag_boolean" CHECK ("r_code_assoc_flag" IS NULL OR ("r_code_assoc_flag" IN (0, 1))),
    CONSTRAINT "ck_r_code_customer_flag_boolean" CHECK ("r_code_customer_flag" IS NULL OR ("r_code_customer_flag" IN (0, 1))),
    CONSTRAINT "ck_payment_card_flag_boolean" CHECK ("payment_card_flag" IS NULL OR ("payment_card_flag" IN (0, 1))),
    CONSTRAINT "ck_fica_exemption_flag_boolean" CHECK ("fica_exemption_flag" IS NULL OR ("fica_exemption_flag" IN (0, 1))),
    CONSTRAINT "ck_railroad_tax_exemption_flag_boolean" CHECK ("railroad_tax_exemption_flag" IS NULL OR ("railroad_tax_exemption_flag" IN (0, 1))),
    CONSTRAINT "ck_high_deductible_medical_payment_plan_flag_boolean" CHECK ("high_deductible_medical_payment_plan_flag" IS NULL OR ("high_deductible_medical_payment_plan_flag" IN (0, 1))),
    CONSTRAINT "ck_medical_health_insurance_flag_boolean" CHECK ("medical_health_insurance_flag" IS NULL OR ("medical_health_insurance_flag" IN (0, 1))),
    CONSTRAINT "ck_single_point_billing_flag_boolean" CHECK ("single_point_billing_flag" IS NULL OR ("single_point_billing_flag" IN (0, 1))),
    CONSTRAINT "ck_express_reconciliation_flag_boolean" CHECK ("express_reconciliation_flag" IS NULL OR ("express_reconciliation_flag" IN (0, 1))),
    CONSTRAINT "ck_enrollment_period_length_decimal" CHECK ("enrollment_period_length" IS NULL OR (instr("enrollment_period_length", char(0)) = 0 AND (CASE WHEN substr("enrollment_period_length", 1, 1) = '-' THEN substr("enrollment_period_length", 2) ELSE "enrollment_period_length" END) GLOB '[0-9]*' AND (CASE WHEN substr("enrollment_period_length", 1, 1) = '-' THEN substr("enrollment_period_length", 2) ELSE "enrollment_period_length" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("enrollment_period_length", 1, 1) = '-' THEN substr("enrollment_period_length", 2) ELSE "enrollment_period_length" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("enrollment_period_length", 1, 1) = '-' THEN substr("enrollment_period_length", 2) ELSE "enrollment_period_length" END)) - length(replace((CASE WHEN substr("enrollment_period_length", 1, 1) = '-' THEN substr("enrollment_period_length", 2) ELSE "enrollment_period_length" END), '.', '')) <= 1)),
    CONSTRAINT "ck_fsa_urm_cap_decimal" CHECK ("fsa_urm_cap" IS NULL OR (instr("fsa_urm_cap", char(0)) = 0 AND (CASE WHEN substr("fsa_urm_cap", 1, 1) = '-' THEN substr("fsa_urm_cap", 2) ELSE "fsa_urm_cap" END) GLOB '[0-9]*' AND (CASE WHEN substr("fsa_urm_cap", 1, 1) = '-' THEN substr("fsa_urm_cap", 2) ELSE "fsa_urm_cap" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("fsa_urm_cap", 1, 1) = '-' THEN substr("fsa_urm_cap", 2) ELSE "fsa_urm_cap" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("fsa_urm_cap", 1, 1) = '-' THEN substr("fsa_urm_cap", 2) ELSE "fsa_urm_cap" END)) - length(replace((CASE WHEN substr("fsa_urm_cap", 1, 1) = '-' THEN substr("fsa_urm_cap", 2) ELSE "fsa_urm_cap" END), '.', '')) <= 1)),
    CONSTRAINT "ck_contribution_percentage_decimal" CHECK ("contribution_percentage" IS NULL OR (instr("contribution_percentage", char(0)) = 0 AND (CASE WHEN substr("contribution_percentage", 1, 1) = '-' THEN substr("contribution_percentage", 2) ELSE "contribution_percentage" END) GLOB '[0-9]*' AND (CASE WHEN substr("contribution_percentage", 1, 1) = '-' THEN substr("contribution_percentage", 2) ELSE "contribution_percentage" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("contribution_percentage", 1, 1) = '-' THEN substr("contribution_percentage", 2) ELSE "contribution_percentage" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("contribution_percentage", 1, 1) = '-' THEN substr("contribution_percentage", 2) ELSE "contribution_percentage" END)) - length(replace((CASE WHEN substr("contribution_percentage", 1, 1) = '-' THEN substr("contribution_percentage", 2) ELSE "contribution_percentage" END), '.', '')) <= 1)),
    CONSTRAINT "ck_fsa_service_fee_decimal" CHECK ("fsa_service_fee" IS NULL OR (instr("fsa_service_fee", char(0)) = 0 AND (CASE WHEN substr("fsa_service_fee", 1, 1) = '-' THEN substr("fsa_service_fee", 2) ELSE "fsa_service_fee" END) GLOB '[0-9]*' AND (CASE WHEN substr("fsa_service_fee", 1, 1) = '-' THEN substr("fsa_service_fee", 2) ELSE "fsa_service_fee" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("fsa_service_fee", 1, 1) = '-' THEN substr("fsa_service_fee", 2) ELSE "fsa_service_fee" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("fsa_service_fee", 1, 1) = '-' THEN substr("fsa_service_fee", 2) ELSE "fsa_service_fee" END)) - length(replace((CASE WHEN substr("fsa_service_fee", 1, 1) = '-' THEN substr("fsa_service_fee", 2) ELSE "fsa_service_fee" END), '.', '')) <= 1)),
    CONSTRAINT "ck_grace_period_length_decimal" CHECK ("grace_period_length" IS NULL OR (instr("grace_period_length", char(0)) = 0 AND (CASE WHEN substr("grace_period_length", 1, 1) = '-' THEN substr("grace_period_length", 2) ELSE "grace_period_length" END) GLOB '[0-9]*' AND (CASE WHEN substr("grace_period_length", 1, 1) = '-' THEN substr("grace_period_length", 2) ELSE "grace_period_length" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("grace_period_length", 1, 1) = '-' THEN substr("grace_period_length", 2) ELSE "grace_period_length" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("grace_period_length", 1, 1) = '-' THEN substr("grace_period_length", 2) ELSE "grace_period_length" END)) - length(replace((CASE WHEN substr("grace_period_length", 1, 1) = '-' THEN substr("grace_period_length", 2) ELSE "grace_period_length" END), '.', '')) <= 1)),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from),
    CONSTRAINT ck_routing_class CHECK (employee_class IN ('SALARIED', 'HOURLY', 'ALL'))
) STRICT;

CREATE TABLE "AccountEligibility" (
    "eligibility_id" TEXT NOT NULL,
    "account_id" TEXT NOT NULL,
    "description" TEXT NOT NULL,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    PRIMARY KEY ("eligibility_id"),
    FOREIGN KEY ("account_id") REFERENCES "Account" ("account_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_eligibility_id_id" CHECK ((length("eligibility_id") > 0 AND instr("eligibility_id", char(0)) = 0)),
    CONSTRAINT "ck_account_id_id" CHECK ((length("account_id") > 0 AND instr("account_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from)
) STRICT;

CREATE TABLE "AccountMember" (
    "membership_id" TEXT NOT NULL,
    "account_id" TEXT NOT NULL,
    "customer_id" TEXT NOT NULL,
    "department" TEXT,
    "fsa_contribution" TEXT,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    PRIMARY KEY ("membership_id"),
    UNIQUE ("account_id", "customer_id", "valid_from"),
    FOREIGN KEY ("account_id") REFERENCES "Account" ("account_id") ON DELETE RESTRICT,
    FOREIGN KEY ("customer_id") REFERENCES "Customer" ("customer_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_membership_id_id" CHECK ((length("membership_id") > 0 AND instr("membership_id", char(0)) = 0)),
    CONSTRAINT "ck_account_id_id" CHECK ((length("account_id") > 0 AND instr("account_id", char(0)) = 0)),
    CONSTRAINT "ck_customer_id_id" CHECK ((length("customer_id") > 0 AND instr("customer_id", char(0)) = 0)),
    CONSTRAINT "ck_fsa_contribution_decimal" CHECK ("fsa_contribution" IS NULL OR (instr("fsa_contribution", char(0)) = 0 AND (CASE WHEN substr("fsa_contribution", 1, 1) = '-' THEN substr("fsa_contribution", 2) ELSE "fsa_contribution" END) GLOB '[0-9]*' AND (CASE WHEN substr("fsa_contribution", 1, 1) = '-' THEN substr("fsa_contribution", 2) ELSE "fsa_contribution" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("fsa_contribution", 1, 1) = '-' THEN substr("fsa_contribution", 2) ELSE "fsa_contribution" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("fsa_contribution", 1, 1) = '-' THEN substr("fsa_contribution", 2) ELSE "fsa_contribution" END)) - length(replace((CASE WHEN substr("fsa_contribution", 1, 1) = '-' THEN substr("fsa_contribution", 2) ELSE "fsa_contribution" END), '.', '')) <= 1)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from)
) STRICT;

CREATE TABLE "AccountProduct" (
    "offering_id" TEXT NOT NULL,
    "account_id" TEXT NOT NULL,
    "line_of_business" TEXT NOT NULL,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    PRIMARY KEY ("offering_id"),
    UNIQUE ("account_id", "line_of_business", "valid_from"),
    FOREIGN KEY ("account_id") REFERENCES "Account" ("account_id") ON DELETE RESTRICT,
    FOREIGN KEY ("line_of_business") REFERENCES "Product" ("line_of_business") ON DELETE RESTRICT,
    CONSTRAINT "ck_offering_id_id" CHECK ((length("offering_id") > 0 AND instr("offering_id", char(0)) = 0)),
    CONSTRAINT "ck_account_id_id" CHECK ((length("account_id") > 0 AND instr("account_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from)
) STRICT;

CREATE TABLE "AccountRelation" (
    "relation_id" TEXT NOT NULL,
    "member_account_id" TEXT NOT NULL,
    "master_account_id" TEXT NOT NULL,
    "relation_type" TEXT NOT NULL,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    PRIMARY KEY ("relation_id"),
    UNIQUE ("member_account_id", "master_account_id", "relation_type", "valid_from"),
    FOREIGN KEY ("member_account_id") REFERENCES "Account" ("account_id") ON DELETE RESTRICT,
    FOREIGN KEY ("master_account_id") REFERENCES "Account" ("account_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_relation_id_id" CHECK ((length("relation_id") > 0 AND instr("relation_id", char(0)) = 0)),
    CONSTRAINT "ck_member_account_id_id" CHECK ((length("member_account_id") > 0 AND instr("member_account_id", char(0)) = 0)),
    CONSTRAINT "ck_master_account_id_id" CHECK ((length("master_account_id") > 0 AND instr("master_account_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from),
    CONSTRAINT ck_distinct_accounts CHECK (member_account_id <> master_account_id)
) STRICT;

CREATE TABLE "AccountReportingSnapshot" (
    "account_id" TEXT NOT NULL,
    "source_system" TEXT NOT NULL,
    "observed_at" TEXT NOT NULL,
    "annualized_premuim" TEXT,
    "total_policy_count" TEXT,
    "pending_annualized_premium" TEXT,
    "penetration_percentage" TEXT,
    "no_fsa_participants" TEXT,
    PRIMARY KEY ("account_id", "source_system", "observed_at"),
    FOREIGN KEY ("account_id") REFERENCES "Account" ("account_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_account_id_id" CHECK ((length("account_id") > 0 AND instr("account_id", char(0)) = 0)),
    CONSTRAINT "ck_observed_at_timestamp" CHECK ((strftime('%Y-%m-%dT%H:%M:%SZ', "observed_at", '+0 seconds') IS "observed_at")),
    CONSTRAINT "ck_annualized_premuim_decimal" CHECK ("annualized_premuim" IS NULL OR (instr("annualized_premuim", char(0)) = 0 AND (CASE WHEN substr("annualized_premuim", 1, 1) = '-' THEN substr("annualized_premuim", 2) ELSE "annualized_premuim" END) GLOB '[0-9]*' AND (CASE WHEN substr("annualized_premuim", 1, 1) = '-' THEN substr("annualized_premuim", 2) ELSE "annualized_premuim" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("annualized_premuim", 1, 1) = '-' THEN substr("annualized_premuim", 2) ELSE "annualized_premuim" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("annualized_premuim", 1, 1) = '-' THEN substr("annualized_premuim", 2) ELSE "annualized_premuim" END)) - length(replace((CASE WHEN substr("annualized_premuim", 1, 1) = '-' THEN substr("annualized_premuim", 2) ELSE "annualized_premuim" END), '.', '')) <= 1)),
    CONSTRAINT "ck_total_policy_count_decimal" CHECK ("total_policy_count" IS NULL OR (instr("total_policy_count", char(0)) = 0 AND (CASE WHEN substr("total_policy_count", 1, 1) = '-' THEN substr("total_policy_count", 2) ELSE "total_policy_count" END) GLOB '[0-9]*' AND (CASE WHEN substr("total_policy_count", 1, 1) = '-' THEN substr("total_policy_count", 2) ELSE "total_policy_count" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("total_policy_count", 1, 1) = '-' THEN substr("total_policy_count", 2) ELSE "total_policy_count" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("total_policy_count", 1, 1) = '-' THEN substr("total_policy_count", 2) ELSE "total_policy_count" END)) - length(replace((CASE WHEN substr("total_policy_count", 1, 1) = '-' THEN substr("total_policy_count", 2) ELSE "total_policy_count" END), '.', '')) <= 1)),
    CONSTRAINT "ck_pending_annualized_premium_decimal" CHECK ("pending_annualized_premium" IS NULL OR (instr("pending_annualized_premium", char(0)) = 0 AND (CASE WHEN substr("pending_annualized_premium", 1, 1) = '-' THEN substr("pending_annualized_premium", 2) ELSE "pending_annualized_premium" END) GLOB '[0-9]*' AND (CASE WHEN substr("pending_annualized_premium", 1, 1) = '-' THEN substr("pending_annualized_premium", 2) ELSE "pending_annualized_premium" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("pending_annualized_premium", 1, 1) = '-' THEN substr("pending_annualized_premium", 2) ELSE "pending_annualized_premium" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("pending_annualized_premium", 1, 1) = '-' THEN substr("pending_annualized_premium", 2) ELSE "pending_annualized_premium" END)) - length(replace((CASE WHEN substr("pending_annualized_premium", 1, 1) = '-' THEN substr("pending_annualized_premium", 2) ELSE "pending_annualized_premium" END), '.', '')) <= 1)),
    CONSTRAINT "ck_penetration_percentage_decimal" CHECK ("penetration_percentage" IS NULL OR (instr("penetration_percentage", char(0)) = 0 AND (CASE WHEN substr("penetration_percentage", 1, 1) = '-' THEN substr("penetration_percentage", 2) ELSE "penetration_percentage" END) GLOB '[0-9]*' AND (CASE WHEN substr("penetration_percentage", 1, 1) = '-' THEN substr("penetration_percentage", 2) ELSE "penetration_percentage" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("penetration_percentage", 1, 1) = '-' THEN substr("penetration_percentage", 2) ELSE "penetration_percentage" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("penetration_percentage", 1, 1) = '-' THEN substr("penetration_percentage", 2) ELSE "penetration_percentage" END)) - length(replace((CASE WHEN substr("penetration_percentage", 1, 1) = '-' THEN substr("penetration_percentage", 2) ELSE "penetration_percentage" END), '.', '')) <= 1)),
    CONSTRAINT "ck_no_fsa_participants_decimal" CHECK ("no_fsa_participants" IS NULL OR (instr("no_fsa_participants", char(0)) = 0 AND (CASE WHEN substr("no_fsa_participants", 1, 1) = '-' THEN substr("no_fsa_participants", 2) ELSE "no_fsa_participants" END) GLOB '[0-9]*' AND (CASE WHEN substr("no_fsa_participants", 1, 1) = '-' THEN substr("no_fsa_participants", 2) ELSE "no_fsa_participants" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("no_fsa_participants", 1, 1) = '-' THEN substr("no_fsa_participants", 2) ELSE "no_fsa_participants" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("no_fsa_participants", 1, 1) = '-' THEN substr("no_fsa_participants", 2) ELSE "no_fsa_participants" END)) - length(replace((CASE WHEN substr("no_fsa_participants", 1, 1) = '-' THEN substr("no_fsa_participants", 2) ELSE "no_fsa_participants" END), '.', '')) <= 1))
) STRICT;

CREATE TABLE "Administrator" (
    "admin_id" TEXT NOT NULL,
    "full_name" TEXT NOT NULL,
    "email" TEXT,
    "phone" TEXT,
    "address" TEXT,
    "admin_last_name" TEXT,
    "admin_first_name" TEXT,
    "admin_middle_initial" TEXT,
    "admin_suffix" TEXT,
    "admin_address1" TEXT,
    "admin_address2" TEXT,
    "admin_city" TEXT,
    "admin_state" TEXT,
    "admin_zip" TEXT,
    "fax_number" TEXT,
    "gender" TEXT,
    PRIMARY KEY ("admin_id"),
    CONSTRAINT "ck_admin_id_id" CHECK ((length("admin_id") > 0 AND instr("admin_id", char(0)) = 0))
) STRICT;

CREATE TABLE "AgencyDefinition" (
    "definition_id" TEXT NOT NULL,
    "agency_id" TEXT NOT NULL,
    "definition" TEXT NOT NULL,
    PRIMARY KEY ("definition_id"),
    FOREIGN KEY ("agency_id") REFERENCES "GovernmentAgency" ("agency_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_definition_id_id" CHECK ((length("definition_id") > 0 AND instr("definition_id", char(0)) = 0)),
    CONSTRAINT "ck_agency_id_id" CHECK ((length("agency_id") > 0 AND instr("agency_id", char(0)) = 0))
) STRICT;

CREATE TABLE AnalyticsDocument(
 document_id TEXT PRIMARY KEY, title TEXT NOT NULL, source_url TEXT NOT NULL,
 raw_object_id TEXT NOT NULL REFERENCES LakeObject(object_id), raw_sha256 TEXT NOT NULL,
 text_path TEXT NOT NULL, text_sha256 TEXT NOT NULL,
 canonical_document_id TEXT REFERENCES LakeDocument(document_id)
) STRICT;

CREATE TABLE AnalyticsDocumentTopic(
 run_id TEXT NOT NULL, document_id TEXT NOT NULL REFERENCES AnalyticsDocument(document_id), topic_id TEXT NOT NULL,
 loading REAL NOT NULL CHECK(loading>=0), normalized_loading REAL NOT NULL CHECK(normalized_loading BETWEEN 0 AND 1),
 PRIMARY KEY(run_id,document_id,topic_id), FOREIGN KEY(run_id,topic_id) REFERENCES AnalyticsTopic(run_id,topic_id)
) STRICT, WITHOUT ROWID;

CREATE TABLE AnalyticsRun(
 run_id TEXT PRIMARY KEY, model_kind TEXT NOT NULL CHECK(model_kind IN ('text_topics','county_ridge')),
 completed_utc TEXT NOT NULL, artifact_path TEXT NOT NULL, artifact_sha256 TEXT NOT NULL CHECK(length(artifact_sha256)=64),
 script_sha256 TEXT NOT NULL CHECK(length(script_sha256)=64), inputs_sha256 TEXT NOT NULL CHECK(length(inputs_sha256)=64),
 evaluation_scope TEXT NOT NULL
) STRICT;

CREATE TABLE AnalyticsTopic(
 run_id TEXT NOT NULL REFERENCES AnalyticsRun(run_id), topic_id TEXT NOT NULL,
 PRIMARY KEY(run_id,topic_id)
) STRICT, WITHOUT ROWID;

CREATE TABLE AnalyticsTopicTerm(
 run_id TEXT NOT NULL, topic_id TEXT NOT NULL, rank INTEGER NOT NULL CHECK(rank>0),
 term TEXT NOT NULL, weight REAL NOT NULL CHECK(weight>=0),
 PRIMARY KEY(run_id,topic_id,rank), FOREIGN KEY(run_id,topic_id) REFERENCES AnalyticsTopic(run_id,topic_id)
) STRICT, WITHOUT ROWID;

CREATE TABLE "Associate" (
    "associate_id" TEXT NOT NULL,
    "full_name" TEXT NOT NULL,
    "date_of_birth" TEXT,
    "tenure_date" TEXT NOT NULL,
    "assoc_last_name" TEXT,
    "assoc_first_name" TEXT,
    "assoc_middle_initial" TEXT,
    "assoc_suffix" TEXT,
    PRIMARY KEY ("associate_id"),
    CONSTRAINT "ck_associate_id_id" CHECK ((length("associate_id") > 0 AND instr("associate_id", char(0)) = 0)),
    CONSTRAINT "ck_date_of_birth_date" CHECK ("date_of_birth" IS NULL OR (date("date_of_birth", '+0 days') IS "date_of_birth")),
    CONSTRAINT "ck_tenure_date_date" CHECK ((date("tenure_date", '+0 days') IS "tenure_date"))
) STRICT;

CREATE TABLE "AssociateContest" (
    "entry_id" TEXT NOT NULL,
    "contest_id" TEXT NOT NULL,
    "associate_id" TEXT NOT NULL,
    PRIMARY KEY ("entry_id"),
    UNIQUE ("contest_id", "associate_id"),
    FOREIGN KEY ("contest_id") REFERENCES "Contest" ("contest_id") ON DELETE RESTRICT,
    FOREIGN KEY ("associate_id") REFERENCES "Associate" ("associate_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_entry_id_id" CHECK ((length("entry_id") > 0 AND instr("entry_id", char(0)) = 0)),
    CONSTRAINT "ck_contest_id_id" CHECK ((length("contest_id") > 0 AND instr("contest_id", char(0)) = 0)),
    CONSTRAINT "ck_associate_id_id" CHECK ((length("associate_id") > 0 AND instr("associate_id", char(0)) = 0))
) STRICT;

CREATE TABLE "AssociateDBA" (
    "dba_id" TEXT NOT NULL,
    "associate_id" TEXT NOT NULL,
    "dba_name" TEXT NOT NULL,
    "tax_id" TEXT,
    "address" TEXT,
    "email" TEXT,
    "phone" TEXT,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    "consol_assoc_id" TEXT,
    "assoc_address1" TEXT,
    "assoc_address2" TEXT,
    "assoc_city" TEXT,
    "assoc_state" TEXT,
    "assoc_zip" TEXT,
    "description" TEXT,
    "national_insurance_id" TEXT,
    PRIMARY KEY ("dba_id"),
    FOREIGN KEY ("associate_id") REFERENCES "Associate" ("associate_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_dba_id_id" CHECK ((length("dba_id") > 0 AND instr("dba_id", char(0)) = 0)),
    CONSTRAINT "ck_associate_id_id" CHECK ((length("associate_id") > 0 AND instr("associate_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from)
) STRICT;

CREATE TABLE "AssociateGeography" (
    "assignment_id" TEXT NOT NULL,
    "associate_id" TEXT NOT NULL,
    "org_unit_id" TEXT NOT NULL,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    PRIMARY KEY ("assignment_id"),
    UNIQUE ("associate_id", "valid_from"),
    FOREIGN KEY ("associate_id") REFERENCES "Associate" ("associate_id") ON DELETE RESTRICT,
    FOREIGN KEY ("org_unit_id") REFERENCES "OrgUnit" ("org_unit_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_assignment_id_id" CHECK ((length("assignment_id") > 0 AND instr("assignment_id", char(0)) = 0)),
    CONSTRAINT "ck_associate_id_id" CHECK ((length("associate_id") > 0 AND instr("associate_id", char(0)) = 0)),
    CONSTRAINT "ck_org_unit_id_id" CHECK ((length("org_unit_id") > 0 AND instr("org_unit_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from)
) STRICT;

CREATE TABLE "AssociateMaterial" (
    "assignment_id" TEXT NOT NULL,
    "associate_id" TEXT NOT NULL,
    "material_id" TEXT NOT NULL,
    PRIMARY KEY ("assignment_id"),
    UNIQUE ("associate_id", "material_id"),
    FOREIGN KEY ("associate_id") REFERENCES "Associate" ("associate_id") ON DELETE RESTRICT,
    FOREIGN KEY ("material_id") REFERENCES "Material" ("material_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_assignment_id_id" CHECK ((length("assignment_id") > 0 AND instr("assignment_id", char(0)) = 0)),
    CONSTRAINT "ck_associate_id_id" CHECK ((length("associate_id") > 0 AND instr("associate_id", char(0)) = 0)),
    CONSTRAINT "ck_material_id_id" CHECK ((length("material_id") > 0 AND instr("material_id", char(0)) = 0))
) STRICT;

CREATE TABLE "AssociatePhone" (
    "phone_id" TEXT NOT NULL,
    "associate_id" TEXT NOT NULL,
    "phone_type" TEXT NOT NULL,
    "phone_number" TEXT NOT NULL,
    PRIMARY KEY ("phone_id"),
    FOREIGN KEY ("associate_id") REFERENCES "Associate" ("associate_id") ON DELETE RESTRICT,
    FOREIGN KEY ("phone_type") REFERENCES "PhoneType" ("phone_type") ON DELETE RESTRICT,
    CONSTRAINT "ck_phone_id_id" CHECK ((length("phone_id") > 0 AND instr("phone_id", char(0)) = 0)),
    CONSTRAINT "ck_associate_id_id" CHECK ((length("associate_id") > 0 AND instr("associate_id", char(0)) = 0))
) STRICT;

CREATE TABLE "AssociateRelation" (
    "relation_id" TEXT NOT NULL,
    "associate_id" TEXT NOT NULL,
    "related_associate_id" TEXT NOT NULL,
    "relation_type" TEXT NOT NULL,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    PRIMARY KEY ("relation_id"),
    UNIQUE ("associate_id", "related_associate_id", "relation_type", "valid_from"),
    FOREIGN KEY ("associate_id") REFERENCES "Associate" ("associate_id") ON DELETE RESTRICT,
    FOREIGN KEY ("related_associate_id") REFERENCES "Associate" ("associate_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_relation_id_id" CHECK ((length("relation_id") > 0 AND instr("relation_id", char(0)) = 0)),
    CONSTRAINT "ck_associate_id_id" CHECK ((length("associate_id") > 0 AND instr("associate_id", char(0)) = 0)),
    CONSTRAINT "ck_related_associate_id_id" CHECK ((length("related_associate_id") > 0 AND instr("related_associate_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from),
    CONSTRAINT ck_distinct_associates CHECK (associate_id <> related_associate_id)
) STRICT;

CREATE TABLE "AssociateService" (
    "service_id" TEXT NOT NULL,
    "assignment_id" TEXT NOT NULL,
    "service_type" TEXT NOT NULL,
    "service_date" TEXT NOT NULL,
    PRIMARY KEY ("service_id"),
    FOREIGN KEY ("assignment_id") REFERENCES "AccountAssociate" ("assignment_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_service_id_id" CHECK ((length("service_id") > 0 AND instr("service_id", char(0)) = 0)),
    CONSTRAINT "ck_assignment_id_id" CHECK ((length("assignment_id") > 0 AND instr("assignment_id", char(0)) = 0)),
    CONSTRAINT "ck_service_date_date" CHECK ((date("service_date", '+0 days') IS "service_date"))
) STRICT;

CREATE TABLE "BenefitDetail" (
    "benefit_id" TEXT NOT NULL,
    "kind" TEXT NOT NULL,
    "legacy_group_data" TEXT,
    "pmr_a_ah_fields" TEXT,
    "pmr_x_fields" TEXT,
    "pmr_a_life_fields" TEXT,
    "pmr_r_fields" TEXT,
    "pmr_v_fields" TEXT,
    "pmr_e_life_fields" TEXT,
    "pmr_f_life_fields" TEXT,
    PRIMARY KEY ("benefit_id"),
    FOREIGN KEY ("benefit_id") REFERENCES "ContractBenefit" ("benefit_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_benefit_id_id" CHECK ((length("benefit_id") > 0 AND instr("benefit_id", char(0)) = 0)),
    CONSTRAINT ck_benefit_detail_kind CHECK (kind IN ('AH', 'LIFE', 'FLEX'))
) STRICT;

CREATE TABLE "BenefitParty" (
    "benefit_party_id" TEXT NOT NULL,
    "benefit_id" TEXT NOT NULL,
    "customer_id" TEXT NOT NULL,
    "party_role" TEXT NOT NULL,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    PRIMARY KEY ("benefit_party_id"),
    UNIQUE ("benefit_id", "customer_id", "party_role", "valid_from"),
    FOREIGN KEY ("benefit_id") REFERENCES "ContractBenefit" ("benefit_id") ON DELETE RESTRICT,
    FOREIGN KEY ("customer_id") REFERENCES "Customer" ("customer_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_benefit_party_id_id" CHECK ((length("benefit_party_id") > 0 AND instr("benefit_party_id", char(0)) = 0)),
    CONSTRAINT "ck_benefit_id_id" CHECK ((length("benefit_id") > 0 AND instr("benefit_id", char(0)) = 0)),
    CONSTRAINT "ck_customer_id_id" CHECK ((length("customer_id") > 0 AND instr("customer_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from)
) STRICT;

CREATE TABLE "BillingAccount" (
    "billing_account_id" TEXT NOT NULL,
    "billing_name" TEXT NOT NULL,
    "geo_code" TEXT,
    "org_unit_id" TEXT,
    "address1" TEXT NOT NULL,
    "address2" TEXT NOT NULL,
    "city" TEXT NOT NULL,
    "state" TEXT NOT NULL,
    "postal_code" TEXT NOT NULL,
    "status" TEXT NOT NULL,
    "b_acct_name2" TEXT,
    "group_number" TEXT,
    "tax_id_number" TEXT,
    "web_address" TEXT,
    "billing_phone" TEXT,
    "special_handling_code" TEXT,
    "ftp_site" TEXT,
    "online_billing_flag" INTEGER,
    "payroll_processor_flag" INTEGER,
    "change_files_flag" INTEGER,
    "enrollment_file_flag" INTEGER,
    "debit_card_flag" INTEGER,
    "billing_file_flag" INTEGER,
    "activity_status_date" TEXT,
    "billing_acct_type_date" TEXT,
    "next_visit_date" TEXT,
    PRIMARY KEY ("billing_account_id"),
    UNIQUE ("billing_name", "address1", "address2", "city", "state", "postal_code"),
    FOREIGN KEY ("geo_code") REFERENCES "GeoCode" ("geo_code") ON DELETE RESTRICT,
    FOREIGN KEY ("org_unit_id") REFERENCES "OrgUnit" ("org_unit_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_billing_account_id_id" CHECK ((length("billing_account_id") > 0 AND instr("billing_account_id", char(0)) = 0)),
    CONSTRAINT "ck_org_unit_id_id" CHECK ("org_unit_id" IS NULL OR (length("org_unit_id") > 0 AND instr("org_unit_id", char(0)) = 0)),
    CONSTRAINT "ck_online_billing_flag_boolean" CHECK ("online_billing_flag" IS NULL OR ("online_billing_flag" IN (0, 1))),
    CONSTRAINT "ck_payroll_processor_flag_boolean" CHECK ("payroll_processor_flag" IS NULL OR ("payroll_processor_flag" IN (0, 1))),
    CONSTRAINT "ck_change_files_flag_boolean" CHECK ("change_files_flag" IS NULL OR ("change_files_flag" IN (0, 1))),
    CONSTRAINT "ck_enrollment_file_flag_boolean" CHECK ("enrollment_file_flag" IS NULL OR ("enrollment_file_flag" IN (0, 1))),
    CONSTRAINT "ck_debit_card_flag_boolean" CHECK ("debit_card_flag" IS NULL OR ("debit_card_flag" IN (0, 1))),
    CONSTRAINT "ck_billing_file_flag_boolean" CHECK ("billing_file_flag" IS NULL OR ("billing_file_flag" IN (0, 1))),
    CONSTRAINT "ck_activity_status_date_date" CHECK ("activity_status_date" IS NULL OR (date("activity_status_date", '+0 days') IS "activity_status_date")),
    CONSTRAINT "ck_billing_acct_type_date_date" CHECK ("billing_acct_type_date" IS NULL OR (date("billing_acct_type_date", '+0 days') IS "billing_acct_type_date")),
    CONSTRAINT "ck_next_visit_date_date" CHECK ("next_visit_date" IS NULL OR (date("next_visit_date", '+0 days') IS "next_visit_date"))
) STRICT;

CREATE TABLE "BillingAdmin" (
    "assignment_id" TEXT NOT NULL,
    "billing_account_id" TEXT NOT NULL,
    "admin_id" TEXT NOT NULL,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    PRIMARY KEY ("assignment_id"),
    FOREIGN KEY ("billing_account_id") REFERENCES "BillingAccount" ("billing_account_id") ON DELETE RESTRICT,
    FOREIGN KEY ("admin_id") REFERENCES "Administrator" ("admin_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_assignment_id_id" CHECK ((length("assignment_id") > 0 AND instr("assignment_id", char(0)) = 0)),
    CONSTRAINT "ck_billing_account_id_id" CHECK ((length("billing_account_id") > 0 AND instr("billing_account_id", char(0)) = 0)),
    CONSTRAINT "ck_admin_id_id" CHECK ((length("admin_id") > 0 AND instr("admin_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from)
) STRICT;

CREATE TABLE "BillingEligibility" (
    "eligibility_id" TEXT NOT NULL,
    "billing_account_id" TEXT NOT NULL,
    "description" TEXT NOT NULL,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    PRIMARY KEY ("eligibility_id"),
    FOREIGN KEY ("billing_account_id") REFERENCES "BillingAccount" ("billing_account_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_eligibility_id_id" CHECK ((length("eligibility_id") > 0 AND instr("eligibility_id", char(0)) = 0)),
    CONSTRAINT "ck_billing_account_id_id" CHECK ((length("billing_account_id") > 0 AND instr("billing_account_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from)
) STRICT;

CREATE TABLE "BillingRemittance" (
    "allocation_id" TEXT NOT NULL,
    "remittance_id" TEXT NOT NULL,
    "billing_account_id" TEXT NOT NULL,
    "allocated_amount" TEXT NOT NULL,
    PRIMARY KEY ("allocation_id"),
    UNIQUE ("remittance_id", "billing_account_id"),
    FOREIGN KEY ("remittance_id") REFERENCES "Remittance" ("remittance_id") ON DELETE RESTRICT,
    FOREIGN KEY ("billing_account_id") REFERENCES "BillingAccount" ("billing_account_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_allocation_id_id" CHECK ((length("allocation_id") > 0 AND instr("allocation_id", char(0)) = 0)),
    CONSTRAINT "ck_remittance_id_id" CHECK ((length("remittance_id") > 0 AND instr("remittance_id", char(0)) = 0)),
    CONSTRAINT "ck_billing_account_id_id" CHECK ((length("billing_account_id") > 0 AND instr("billing_account_id", char(0)) = 0)),
    CONSTRAINT "ck_allocated_amount_decimal" CHECK ((instr("allocated_amount", char(0)) = 0 AND (CASE WHEN substr("allocated_amount", 1, 1) = '-' THEN substr("allocated_amount", 2) ELSE "allocated_amount" END) GLOB '[0-9]*' AND (CASE WHEN substr("allocated_amount", 1, 1) = '-' THEN substr("allocated_amount", 2) ELSE "allocated_amount" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("allocated_amount", 1, 1) = '-' THEN substr("allocated_amount", 2) ELSE "allocated_amount" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("allocated_amount", 1, 1) = '-' THEN substr("allocated_amount", 2) ELSE "allocated_amount" END)) - length(replace((CASE WHEN substr("allocated_amount", 1, 1) = '-' THEN substr("allocated_amount", 2) ELSE "allocated_amount" END), '.', '')) <= 1))
) STRICT;

CREATE TABLE "Claim" (
    "claim_id" TEXT NOT NULL,
    "claim_number" TEXT NOT NULL,
    "claim_date" TEXT NOT NULL,
    "settlement_date" TEXT,
    "wellness_eligibility_date" TEXT,
    PRIMARY KEY ("claim_id"),
    UNIQUE ("claim_number"),
    CONSTRAINT "ck_claim_id_id" CHECK ((length("claim_id") > 0 AND instr("claim_id", char(0)) = 0)),
    CONSTRAINT "ck_claim_date_date" CHECK ((date("claim_date", '+0 days') IS "claim_date")),
    CONSTRAINT "ck_settlement_date_date" CHECK ("settlement_date" IS NULL OR (date("settlement_date", '+0 days') IS "settlement_date")),
    CONSTRAINT "ck_wellness_eligibility_date_date" CHECK ("wellness_eligibility_date" IS NULL OR (date("wellness_eligibility_date", '+0 days') IS "wellness_eligibility_date"))
) STRICT;

CREATE TABLE "ClaimEvent" (
    "event_id" TEXT NOT NULL,
    "coverage_claim_id" TEXT NOT NULL,
    "institution_id" TEXT,
    "occurred_on" TEXT NOT NULL,
    "event_type" TEXT NOT NULL,
    PRIMARY KEY ("event_id"),
    FOREIGN KEY ("coverage_claim_id") REFERENCES "CoverageClaim" ("coverage_claim_id") ON DELETE RESTRICT,
    FOREIGN KEY ("institution_id") REFERENCES "FinancialInstitution" ("institution_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_event_id_id" CHECK ((length("event_id") > 0 AND instr("event_id", char(0)) = 0)),
    CONSTRAINT "ck_coverage_claim_id_id" CHECK ((length("coverage_claim_id") > 0 AND instr("coverage_claim_id", char(0)) = 0)),
    CONSTRAINT "ck_institution_id_id" CHECK ("institution_id" IS NULL OR (length("institution_id") > 0 AND instr("institution_id", char(0)) = 0)),
    CONSTRAINT "ck_occurred_on_date" CHECK ((date("occurred_on", '+0 days') IS "occurred_on"))
) STRICT;

CREATE TABLE "ClaimImage" (
    "document_id" TEXT NOT NULL,
    "claim_id" TEXT NOT NULL,
    "document_class" TEXT NOT NULL,
    "file_location" TEXT NOT NULL,
    "received_on" TEXT NOT NULL,
    "image_type" TEXT,
    "processed_date" TEXT,
    PRIMARY KEY ("document_id"),
    FOREIGN KEY ("claim_id") REFERENCES "Claim" ("claim_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_document_id_id" CHECK ((length("document_id") > 0 AND instr("document_id", char(0)) = 0)),
    CONSTRAINT "ck_claim_id_id" CHECK ((length("claim_id") > 0 AND instr("claim_id", char(0)) = 0)),
    CONSTRAINT "ck_received_on_date" CHECK ((date("received_on", '+0 days') IS "received_on")),
    CONSTRAINT "ck_processed_date_date" CHECK ("processed_date" IS NULL OR (date("processed_date", '+0 days') IS "processed_date"))
) STRICT;

CREATE TABLE "ClaimNote" (
    "note_id" TEXT NOT NULL,
    "claim_id" TEXT NOT NULL,
    "contract_id" TEXT NOT NULL,
    "coverage_claim_id" TEXT,
    "note_text" TEXT NOT NULL,
    "recorded_on" TEXT NOT NULL,
    PRIMARY KEY ("note_id"),
    FOREIGN KEY ("claim_id") REFERENCES "Claim" ("claim_id") ON DELETE RESTRICT,
    FOREIGN KEY ("contract_id") REFERENCES "Contract" ("contract_id") ON DELETE RESTRICT,
    FOREIGN KEY ("coverage_claim_id") REFERENCES "CoverageClaim" ("coverage_claim_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_note_id_id" CHECK ((length("note_id") > 0 AND instr("note_id", char(0)) = 0)),
    CONSTRAINT "ck_claim_id_id" CHECK ((length("claim_id") > 0 AND instr("claim_id", char(0)) = 0)),
    CONSTRAINT "ck_contract_id_id" CHECK ((length("contract_id") > 0 AND instr("contract_id", char(0)) = 0)),
    CONSTRAINT "ck_coverage_claim_id_id" CHECK ("coverage_claim_id" IS NULL OR (length("coverage_claim_id") > 0 AND instr("coverage_claim_id", char(0)) = 0)),
    CONSTRAINT "ck_recorded_on_date" CHECK ((date("recorded_on", '+0 days') IS "recorded_on"))
) STRICT;

CREATE TABLE "ClaimParticipant" (
    "participant_id" TEXT NOT NULL,
    "claim_id" TEXT NOT NULL,
    "contract_id" TEXT NOT NULL,
    "coverage_claim_id" TEXT,
    "claimant_id" TEXT NOT NULL,
    "covered_customer_id" TEXT NOT NULL,
    PRIMARY KEY ("participant_id"),
    FOREIGN KEY ("claim_id") REFERENCES "Claim" ("claim_id") ON DELETE RESTRICT,
    FOREIGN KEY ("contract_id") REFERENCES "Contract" ("contract_id") ON DELETE RESTRICT,
    FOREIGN KEY ("coverage_claim_id") REFERENCES "CoverageClaim" ("coverage_claim_id") ON DELETE RESTRICT,
    FOREIGN KEY ("claimant_id") REFERENCES "Customer" ("customer_id") ON DELETE RESTRICT,
    FOREIGN KEY ("covered_customer_id") REFERENCES "Customer" ("customer_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_participant_id_id" CHECK ((length("participant_id") > 0 AND instr("participant_id", char(0)) = 0)),
    CONSTRAINT "ck_claim_id_id" CHECK ((length("claim_id") > 0 AND instr("claim_id", char(0)) = 0)),
    CONSTRAINT "ck_contract_id_id" CHECK ((length("contract_id") > 0 AND instr("contract_id", char(0)) = 0)),
    CONSTRAINT "ck_coverage_claim_id_id" CHECK ("coverage_claim_id" IS NULL OR (length("coverage_claim_id") > 0 AND instr("coverage_claim_id", char(0)) = 0)),
    CONSTRAINT "ck_claimant_id_id" CHECK ((length("claimant_id") > 0 AND instr("claimant_id", char(0)) = 0)),
    CONSTRAINT "ck_covered_customer_id_id" CHECK ((length("covered_customer_id") > 0 AND instr("covered_customer_id", char(0)) = 0))
) STRICT;

CREATE TABLE "ClaimantImage" (
    "document_id" TEXT NOT NULL,
    "participant_id" TEXT NOT NULL,
    "file_location" TEXT NOT NULL,
    "received_on" TEXT NOT NULL,
    "date_pending" TEXT,
    PRIMARY KEY ("document_id"),
    FOREIGN KEY ("participant_id") REFERENCES "ClaimParticipant" ("participant_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_document_id_id" CHECK ((length("document_id") > 0 AND instr("document_id", char(0)) = 0)),
    CONSTRAINT "ck_participant_id_id" CHECK ((length("participant_id") > 0 AND instr("participant_id", char(0)) = 0)),
    CONSTRAINT "ck_received_on_date" CHECK ((date("received_on", '+0 days') IS "received_on")),
    CONSTRAINT "ck_date_pending_date" CHECK ("date_pending" IS NULL OR (date("date_pending", '+0 days') IS "date_pending"))
) STRICT;

CREATE TABLE "CommissionBeneficiary" (
    "entitlement_id" TEXT NOT NULL,
    "associate_id" TEXT NOT NULL,
    "customer_id" TEXT NOT NULL,
    "share" TEXT NOT NULL,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    PRIMARY KEY ("entitlement_id"),
    UNIQUE ("associate_id", "customer_id", "valid_from"),
    FOREIGN KEY ("associate_id") REFERENCES "Associate" ("associate_id") ON DELETE RESTRICT,
    FOREIGN KEY ("customer_id") REFERENCES "Customer" ("customer_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_entitlement_id_id" CHECK ((length("entitlement_id") > 0 AND instr("entitlement_id", char(0)) = 0)),
    CONSTRAINT "ck_associate_id_id" CHECK ((length("associate_id") > 0 AND instr("associate_id", char(0)) = 0)),
    CONSTRAINT "ck_customer_id_id" CHECK ((length("customer_id") > 0 AND instr("customer_id", char(0)) = 0)),
    CONSTRAINT "ck_share_decimal" CHECK ((instr("share", char(0)) = 0 AND (CASE WHEN substr("share", 1, 1) = '-' THEN substr("share", 2) ELSE "share" END) GLOB '[0-9]*' AND (CASE WHEN substr("share", 1, 1) = '-' THEN substr("share", 2) ELSE "share" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("share", 1, 1) = '-' THEN substr("share", 2) ELSE "share" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("share", 1, 1) = '-' THEN substr("share", 2) ELSE "share" END)) - length(replace((CASE WHEN substr("share", 1, 1) = '-' THEN substr("share", 2) ELSE "share" END), '.', '')) <= 1)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from),
    CONSTRAINT ck_beneficiary_share CHECK (share NOT GLOB '-*' AND share GLOB '*[1-9]*' AND (ltrim(share, '0') GLOB '.[0-9]*' OR ltrim(share, '0') = '1' OR (ltrim(share, '0') GLOB '1.*' AND rtrim(ltrim(share, '0'), '0') = '1.')))
) STRICT;

CREATE TABLE "Company" (
    "company_code" TEXT NOT NULL,
    "company_name" TEXT NOT NULL,
    "legacy_company_no" TEXT,
    PRIMARY KEY ("company_code")
) STRICT;

CREATE TABLE "Contest" (
    "contest_id" TEXT NOT NULL,
    "contest_name" TEXT NOT NULL,
    "prize" TEXT NOT NULL,
    "prize_amount" TEXT,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    PRIMARY KEY ("contest_id"),
    CONSTRAINT "ck_contest_id_id" CHECK ((length("contest_id") > 0 AND instr("contest_id", char(0)) = 0)),
    CONSTRAINT "ck_prize_amount_decimal" CHECK ("prize_amount" IS NULL OR (instr("prize_amount", char(0)) = 0 AND (CASE WHEN substr("prize_amount", 1, 1) = '-' THEN substr("prize_amount", 2) ELSE "prize_amount" END) GLOB '[0-9]*' AND (CASE WHEN substr("prize_amount", 1, 1) = '-' THEN substr("prize_amount", 2) ELSE "prize_amount" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("prize_amount", 1, 1) = '-' THEN substr("prize_amount", 2) ELSE "prize_amount" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("prize_amount", 1, 1) = '-' THEN substr("prize_amount", 2) ELSE "prize_amount" END)) - length(replace((CASE WHEN substr("prize_amount", 1, 1) = '-' THEN substr("prize_amount", 2) ELSE "prize_amount" END), '.', '')) <= 1)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from)
) STRICT;

CREATE TABLE "ContestCriterion" (
    "criterion_id" TEXT NOT NULL,
    "contest_id" TEXT NOT NULL,
    "criterion" TEXT NOT NULL,
    "threshold" TEXT NOT NULL,
    PRIMARY KEY ("criterion_id"),
    FOREIGN KEY ("contest_id") REFERENCES "Contest" ("contest_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_criterion_id_id" CHECK ((length("criterion_id") > 0 AND instr("criterion_id", char(0)) = 0)),
    CONSTRAINT "ck_contest_id_id" CHECK ((length("contest_id") > 0 AND instr("contest_id", char(0)) = 0)),
    CONSTRAINT "ck_threshold_decimal" CHECK ((instr("threshold", char(0)) = 0 AND (CASE WHEN substr("threshold", 1, 1) = '-' THEN substr("threshold", 2) ELSE "threshold" END) GLOB '[0-9]*' AND (CASE WHEN substr("threshold", 1, 1) = '-' THEN substr("threshold", 2) ELSE "threshold" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("threshold", 1, 1) = '-' THEN substr("threshold", 2) ELSE "threshold" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("threshold", 1, 1) = '-' THEN substr("threshold", 2) ELSE "threshold" END)) - length(replace((CASE WHEN substr("threshold", 1, 1) = '-' THEN substr("threshold", 2) ELSE "threshold" END), '.', '')) <= 1))
) STRICT;

CREATE TABLE "ContestScope" (
    "scope_id" TEXT NOT NULL,
    "contest_id" TEXT NOT NULL,
    "org_unit_id" TEXT NOT NULL,
    PRIMARY KEY ("scope_id"),
    UNIQUE ("contest_id", "org_unit_id"),
    FOREIGN KEY ("contest_id") REFERENCES "Contest" ("contest_id") ON DELETE RESTRICT,
    FOREIGN KEY ("org_unit_id") REFERENCES "OrgUnit" ("org_unit_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_scope_id_id" CHECK ((length("scope_id") > 0 AND instr("scope_id", char(0)) = 0)),
    CONSTRAINT "ck_contest_id_id" CHECK ((length("contest_id") > 0 AND instr("contest_id", char(0)) = 0)),
    CONSTRAINT "ck_org_unit_id_id" CHECK ((length("org_unit_id") > 0 AND instr("org_unit_id", char(0)) = 0))
) STRICT;

CREATE TABLE "Contract" (
    "contract_id" TEXT NOT NULL,
    "contract_number" TEXT NOT NULL,
    "plan_id" TEXT NOT NULL,
    "individual_company_code" TEXT,
    "account_id" TEXT,
    "origin_membership_id" TEXT,
    "policy_kind" TEXT NOT NULL,
    "status" TEXT NOT NULL,
    "issue_date" TEXT NOT NULL,
    "billing_method" TEXT NOT NULL,
    "coverage_type" TEXT,
    "suspend_code" TEXT,
    "exception_code" TEXT,
    "credit_card_no" TEXT,
    "card_type" TEXT,
    "banking_transit_number" TEXT,
    "banking_account_type" TEXT,
    "banking_account_number" TEXT,
    "valuation_interest_code" TEXT,
    "supplemental_benefit_plan" TEXT,
    "special_assembly_code" TEXT,
    "language" TEXT,
    "pmr_dollar_fields" TEXT,
    "pmr_g3_fields" TEXT,
    "pmr_qa_fields" TEXT,
    "pmr_qb_fields" TEXT,
    "pmr_qc_fields" TEXT,
    "pmr_s_fields" TEXT,
    "auto_premium_loan" INTEGER,
    "in_force_flag" INTEGER,
    "premium_payment_limit" TEXT,
    "substandard_rate" TEXT,
    "duration" TEXT,
    "activity_status_date" TEXT,
    "expiration_date" TEXT,
    "pay_up_date" TEXT,
    PRIMARY KEY ("contract_id"),
    UNIQUE ("contract_number", "plan_id"),
    FOREIGN KEY ("plan_id") REFERENCES "ProductPlan" ("plan_id") ON DELETE RESTRICT,
    FOREIGN KEY ("individual_company_code") REFERENCES "Company" ("company_code") ON DELETE RESTRICT,
    FOREIGN KEY ("account_id") REFERENCES "Account" ("account_id") ON DELETE RESTRICT,
    FOREIGN KEY ("origin_membership_id") REFERENCES "AccountMember" ("membership_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_contract_id_id" CHECK ((length("contract_id") > 0 AND instr("contract_id", char(0)) = 0)),
    CONSTRAINT "ck_plan_id_id" CHECK ((length("plan_id") > 0 AND instr("plan_id", char(0)) = 0)),
    CONSTRAINT "ck_account_id_id" CHECK ("account_id" IS NULL OR (length("account_id") > 0 AND instr("account_id", char(0)) = 0)),
    CONSTRAINT "ck_origin_membership_id_id" CHECK ("origin_membership_id" IS NULL OR (length("origin_membership_id") > 0 AND instr("origin_membership_id", char(0)) = 0)),
    CONSTRAINT "ck_issue_date_date" CHECK ((date("issue_date", '+0 days') IS "issue_date")),
    CONSTRAINT "ck_auto_premium_loan_boolean" CHECK ("auto_premium_loan" IS NULL OR ("auto_premium_loan" IN (0, 1))),
    CONSTRAINT "ck_in_force_flag_boolean" CHECK ("in_force_flag" IS NULL OR ("in_force_flag" IN (0, 1))),
    CONSTRAINT "ck_premium_payment_limit_decimal" CHECK ("premium_payment_limit" IS NULL OR (instr("premium_payment_limit", char(0)) = 0 AND (CASE WHEN substr("premium_payment_limit", 1, 1) = '-' THEN substr("premium_payment_limit", 2) ELSE "premium_payment_limit" END) GLOB '[0-9]*' AND (CASE WHEN substr("premium_payment_limit", 1, 1) = '-' THEN substr("premium_payment_limit", 2) ELSE "premium_payment_limit" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("premium_payment_limit", 1, 1) = '-' THEN substr("premium_payment_limit", 2) ELSE "premium_payment_limit" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("premium_payment_limit", 1, 1) = '-' THEN substr("premium_payment_limit", 2) ELSE "premium_payment_limit" END)) - length(replace((CASE WHEN substr("premium_payment_limit", 1, 1) = '-' THEN substr("premium_payment_limit", 2) ELSE "premium_payment_limit" END), '.', '')) <= 1)),
    CONSTRAINT "ck_substandard_rate_decimal" CHECK ("substandard_rate" IS NULL OR (instr("substandard_rate", char(0)) = 0 AND (CASE WHEN substr("substandard_rate", 1, 1) = '-' THEN substr("substandard_rate", 2) ELSE "substandard_rate" END) GLOB '[0-9]*' AND (CASE WHEN substr("substandard_rate", 1, 1) = '-' THEN substr("substandard_rate", 2) ELSE "substandard_rate" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("substandard_rate", 1, 1) = '-' THEN substr("substandard_rate", 2) ELSE "substandard_rate" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("substandard_rate", 1, 1) = '-' THEN substr("substandard_rate", 2) ELSE "substandard_rate" END)) - length(replace((CASE WHEN substr("substandard_rate", 1, 1) = '-' THEN substr("substandard_rate", 2) ELSE "substandard_rate" END), '.', '')) <= 1)),
    CONSTRAINT "ck_duration_decimal" CHECK ("duration" IS NULL OR (instr("duration", char(0)) = 0 AND (CASE WHEN substr("duration", 1, 1) = '-' THEN substr("duration", 2) ELSE "duration" END) GLOB '[0-9]*' AND (CASE WHEN substr("duration", 1, 1) = '-' THEN substr("duration", 2) ELSE "duration" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("duration", 1, 1) = '-' THEN substr("duration", 2) ELSE "duration" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("duration", 1, 1) = '-' THEN substr("duration", 2) ELSE "duration" END)) - length(replace((CASE WHEN substr("duration", 1, 1) = '-' THEN substr("duration", 2) ELSE "duration" END), '.', '')) <= 1)),
    CONSTRAINT "ck_activity_status_date_date" CHECK ("activity_status_date" IS NULL OR (date("activity_status_date", '+0 days') IS "activity_status_date")),
    CONSTRAINT "ck_expiration_date_date" CHECK ("expiration_date" IS NULL OR (date("expiration_date", '+0 days') IS "expiration_date")),
    CONSTRAINT "ck_pay_up_date_date" CHECK ("pay_up_date" IS NULL OR (date("pay_up_date", '+0 days') IS "pay_up_date")),
    CONSTRAINT ck_policy_kind CHECK (policy_kind IN ('AH', 'LIFE', 'FLEX'))
) STRICT;

CREATE TABLE "ContractAdvance" (
    "contract_id" TEXT NOT NULL,
    "legacy_group_data" TEXT,
    "pmr_g1_fields" TEXT,
    "pmr_g2_fields" TEXT,
    PRIMARY KEY ("contract_id"),
    FOREIGN KEY ("contract_id") REFERENCES "Contract" ("contract_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_contract_id_id" CHECK ((length("contract_id") > 0 AND instr("contract_id", char(0)) = 0))
) STRICT;

CREATE TABLE "ContractBenefit" (
    "benefit_id" TEXT NOT NULL,
    "contract_id" TEXT NOT NULL,
    "rider_id" TEXT,
    "benefit_kind" TEXT NOT NULL,
    "description" TEXT NOT NULL,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    "policy_count_contribution" TEXT,
    PRIMARY KEY ("benefit_id"),
    FOREIGN KEY ("contract_id") REFERENCES "Contract" ("contract_id") ON DELETE RESTRICT,
    FOREIGN KEY ("rider_id") REFERENCES "ProductRider" ("rider_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_benefit_id_id" CHECK ((length("benefit_id") > 0 AND instr("benefit_id", char(0)) = 0)),
    CONSTRAINT "ck_contract_id_id" CHECK ((length("contract_id") > 0 AND instr("contract_id", char(0)) = 0)),
    CONSTRAINT "ck_rider_id_id" CHECK ("rider_id" IS NULL OR (length("rider_id") > 0 AND instr("rider_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT "ck_policy_count_contribution_decimal" CHECK ("policy_count_contribution" IS NULL OR (instr("policy_count_contribution", char(0)) = 0 AND (CASE WHEN substr("policy_count_contribution", 1, 1) = '-' THEN substr("policy_count_contribution", 2) ELSE "policy_count_contribution" END) GLOB '[0-9]*' AND (CASE WHEN substr("policy_count_contribution", 1, 1) = '-' THEN substr("policy_count_contribution", 2) ELSE "policy_count_contribution" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("policy_count_contribution", 1, 1) = '-' THEN substr("policy_count_contribution", 2) ELSE "policy_count_contribution" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("policy_count_contribution", 1, 1) = '-' THEN substr("policy_count_contribution", 2) ELSE "policy_count_contribution" END)) - length(replace((CASE WHEN substr("policy_count_contribution", 1, 1) = '-' THEN substr("policy_count_contribution", 2) ELSE "policy_count_contribution" END), '.', '')) <= 1)),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from)
) STRICT;

CREATE TABLE "ContractBillingSnapshot" (
    "contract_id" TEXT NOT NULL,
    "source_system" TEXT NOT NULL,
    "observed_at" TEXT NOT NULL,
    "snapshot_billing_method" TEXT NOT NULL,
    "modal_premium" TEXT,
    PRIMARY KEY ("contract_id", "source_system", "observed_at"),
    FOREIGN KEY ("contract_id") REFERENCES "Contract" ("contract_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_contract_id_id" CHECK ((length("contract_id") > 0 AND instr("contract_id", char(0)) = 0)),
    CONSTRAINT "ck_observed_at_timestamp" CHECK ((strftime('%Y-%m-%dT%H:%M:%SZ', "observed_at", '+0 seconds') IS "observed_at")),
    CONSTRAINT "ck_modal_premium_decimal" CHECK ("modal_premium" IS NULL OR (instr("modal_premium", char(0)) = 0 AND (CASE WHEN substr("modal_premium", 1, 1) = '-' THEN substr("modal_premium", 2) ELSE "modal_premium" END) GLOB '[0-9]*' AND (CASE WHEN substr("modal_premium", 1, 1) = '-' THEN substr("modal_premium", 2) ELSE "modal_premium" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("modal_premium", 1, 1) = '-' THEN substr("modal_premium", 2) ELSE "modal_premium" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("modal_premium", 1, 1) = '-' THEN substr("modal_premium", 2) ELSE "modal_premium" END)) - length(replace((CASE WHEN substr("modal_premium", 1, 1) = '-' THEN substr("modal_premium", 2) ELSE "modal_premium" END), '.', '')) <= 1))
) STRICT;

CREATE TABLE "ContractParty" (
    "party_id" TEXT NOT NULL,
    "contract_id" TEXT NOT NULL,
    "customer_id" TEXT NOT NULL,
    "role_id" TEXT NOT NULL,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    PRIMARY KEY ("party_id"),
    UNIQUE ("contract_id", "customer_id", "role_id", "valid_from"),
    FOREIGN KEY ("contract_id") REFERENCES "Contract" ("contract_id") ON DELETE RESTRICT,
    FOREIGN KEY ("customer_id") REFERENCES "Customer" ("customer_id") ON DELETE RESTRICT,
    FOREIGN KEY ("role_id") REFERENCES "RoleType" ("role_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_party_id_id" CHECK ((length("party_id") > 0 AND instr("party_id", char(0)) = 0)),
    CONSTRAINT "ck_contract_id_id" CHECK ((length("contract_id") > 0 AND instr("contract_id", char(0)) = 0)),
    CONSTRAINT "ck_customer_id_id" CHECK ((length("customer_id") > 0 AND instr("customer_id", char(0)) = 0)),
    CONSTRAINT "ck_role_id_id" CHECK ((length("role_id") > 0 AND instr("role_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from)
) STRICT;

CREATE TABLE "ContractPremium" (
    "premium_id" TEXT NOT NULL,
    "benefit_id" TEXT NOT NULL,
    "premium_code" TEXT NOT NULL,
    "sale_state_code" TEXT NOT NULL,
    "geography_assignment_id" TEXT NOT NULL,
    "annualized_amount" TEXT NOT NULL,
    "app_signed_on" TEXT NOT NULL,
    "processed_on" TEXT NOT NULL,
    "selling_contract_id" TEXT NOT NULL,
    PRIMARY KEY ("premium_id"),
    FOREIGN KEY ("benefit_id") REFERENCES "ContractBenefit" ("benefit_id") ON DELETE RESTRICT,
    FOREIGN KEY ("sale_state_code") REFERENCES "State" ("state_code") ON DELETE RESTRICT,
    FOREIGN KEY ("geography_assignment_id") REFERENCES "AssociateGeography" ("assignment_id") ON DELETE RESTRICT,
    FOREIGN KEY ("selling_contract_id") REFERENCES "ManagerContract" ("manager_contract_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_premium_id_id" CHECK ((length("premium_id") > 0 AND instr("premium_id", char(0)) = 0)),
    CONSTRAINT "ck_benefit_id_id" CHECK ((length("benefit_id") > 0 AND instr("benefit_id", char(0)) = 0)),
    CONSTRAINT "ck_geography_assignment_id_id" CHECK ((length("geography_assignment_id") > 0 AND instr("geography_assignment_id", char(0)) = 0)),
    CONSTRAINT "ck_annualized_amount_decimal" CHECK ((instr("annualized_amount", char(0)) = 0 AND (CASE WHEN substr("annualized_amount", 1, 1) = '-' THEN substr("annualized_amount", 2) ELSE "annualized_amount" END) GLOB '[0-9]*' AND (CASE WHEN substr("annualized_amount", 1, 1) = '-' THEN substr("annualized_amount", 2) ELSE "annualized_amount" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("annualized_amount", 1, 1) = '-' THEN substr("annualized_amount", 2) ELSE "annualized_amount" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("annualized_amount", 1, 1) = '-' THEN substr("annualized_amount", 2) ELSE "annualized_amount" END)) - length(replace((CASE WHEN substr("annualized_amount", 1, 1) = '-' THEN substr("annualized_amount", 2) ELSE "annualized_amount" END), '.', '')) <= 1)),
    CONSTRAINT "ck_app_signed_on_date" CHECK ((date("app_signed_on", '+0 days') IS "app_signed_on")),
    CONSTRAINT "ck_processed_on_date" CHECK ((date("processed_on", '+0 days') IS "processed_on")),
    CONSTRAINT "ck_selling_contract_id_id" CHECK ((length("selling_contract_id") > 0 AND instr("selling_contract_id", char(0)) = 0)),
    CONSTRAINT ck_nonnegative_premium CHECK (NOT (annualized_amount GLOB '-*' AND annualized_amount GLOB '*[1-9]*'))
) STRICT;

CREATE TABLE "ContractUnderwriting" (
    "underwriting_id" TEXT NOT NULL,
    "contract_id" TEXT NOT NULL,
    "underwriter" TEXT NOT NULL,
    "reviewed_on" TEXT,
    PRIMARY KEY ("underwriting_id"),
    FOREIGN KEY ("contract_id") REFERENCES "Contract" ("contract_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_underwriting_id_id" CHECK ((length("underwriting_id") > 0 AND instr("underwriting_id", char(0)) = 0)),
    CONSTRAINT "ck_contract_id_id" CHECK ((length("contract_id") > 0 AND instr("contract_id", char(0)) = 0)),
    CONSTRAINT "ck_reviewed_on_date" CHECK ("reviewed_on" IS NULL OR (date("reviewed_on", '+0 days') IS "reviewed_on"))
) STRICT;

CREATE TABLE "County" (
    "county_id" TEXT NOT NULL,
    "state_code" TEXT NOT NULL,
    "county_code" TEXT NOT NULL,
    "county_name" TEXT NOT NULL,
    PRIMARY KEY ("county_id"),
    UNIQUE ("state_code", "county_code"),
    FOREIGN KEY ("state_code") REFERENCES "State" ("state_code") ON DELETE RESTRICT,
    CONSTRAINT "ck_county_id_id" CHECK ((length("county_id") > 0 AND instr("county_id", char(0)) = 0))
) STRICT;

CREATE TABLE CountyModelEvaluation(
 run_id TEXT NOT NULL REFERENCES AnalyticsRun(run_id), source_object_id TEXT NOT NULL, county_fips TEXT NOT NULL,
 measure_id TEXT NOT NULL CHECK(measure_id='DIABETES'), outer_fold INTEGER NOT NULL CHECK(outer_fold BETWEEN 1 AND 5),
 observed_pct REAL NOT NULL, oof_prediction_pct REAL NOT NULL, oof_baseline_pct REAL NOT NULL,
 PRIMARY KEY(run_id,county_fips),
 FOREIGN KEY(source_object_id,county_fips,measure_id) REFERENCES LakeObservation(source_object_id,county_fips,measure_id)
) STRICT, WITHOUT ROWID;

CREATE TABLE "CoverageClaim" (
    "coverage_claim_id" TEXT NOT NULL,
    "claim_id" TEXT NOT NULL,
    "benefit_id" TEXT NOT NULL,
    PRIMARY KEY ("coverage_claim_id"),
    UNIQUE ("claim_id", "benefit_id"),
    FOREIGN KEY ("claim_id") REFERENCES "Claim" ("claim_id") ON DELETE RESTRICT,
    FOREIGN KEY ("benefit_id") REFERENCES "ContractBenefit" ("benefit_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_coverage_claim_id_id" CHECK ((length("coverage_claim_id") > 0 AND instr("coverage_claim_id", char(0)) = 0)),
    CONSTRAINT "ck_claim_id_id" CHECK ((length("claim_id") > 0 AND instr("claim_id", char(0)) = 0)),
    CONSTRAINT "ck_benefit_id_id" CHECK ((length("benefit_id") > 0 AND instr("benefit_id", char(0)) = 0))
) STRICT;

CREATE TABLE "Customer" (
    "customer_id" TEXT NOT NULL,
    "customer_type" TEXT NOT NULL,
    "display_name" TEXT NOT NULL,
    "date_of_birth" TEXT,
    "tax_identifier" TEXT,
    "email" TEXT,
    "preferred_language" TEXT,
    "cust_last_name" TEXT,
    "cust_first_name" TEXT,
    "cust_middle_initial" TEXT,
    "cust_suffix" TEXT,
    "cust_salutation" TEXT,
    "gender" TEXT,
    "ssn_type" TEXT,
    "customer_legacy_id" TEXT,
    "withholding_code" TEXT,
    "pmr_n_fields" TEXT,
    "pmr_y_fields" TEXT,
    "start_date" TEXT,
    "end_date" TEXT,
    PRIMARY KEY ("customer_id"),
    CONSTRAINT "ck_customer_id_id" CHECK ((length("customer_id") > 0 AND instr("customer_id", char(0)) = 0)),
    CONSTRAINT "ck_date_of_birth_date" CHECK ("date_of_birth" IS NULL OR (date("date_of_birth", '+0 days') IS "date_of_birth")),
    CONSTRAINT "ck_start_date_date" CHECK ("start_date" IS NULL OR (date("start_date", '+0 days') IS "start_date")),
    CONSTRAINT "ck_end_date_date" CHECK ("end_date" IS NULL OR (date("end_date", '+0 days') IS "end_date")),
    CONSTRAINT ck_party_kind CHECK (customer_type IN ('PERSON', 'TRUST', 'ORGANIZATION')),
    CONSTRAINT ck_person_birth_date CHECK (customer_type = 'PERSON' OR date_of_birth IS NULL)
) STRICT;

CREATE TABLE "CustomerAddress" (
    "address_id" TEXT NOT NULL,
    "customer_id" TEXT NOT NULL,
    "address" TEXT NOT NULL,
    "address_type" TEXT NOT NULL,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    "cust_address1" TEXT,
    "cust_address2" TEXT,
    "cust_city" TEXT,
    "cust_state" TEXT,
    "cust_zip" TEXT,
    "pmr_z_fields" TEXT,
    "annual_start_date" TEXT,
    "annual_end_date" TEXT,
    PRIMARY KEY ("address_id"),
    FOREIGN KEY ("customer_id") REFERENCES "Customer" ("customer_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_address_id_id" CHECK ((length("address_id") > 0 AND instr("address_id", char(0)) = 0)),
    CONSTRAINT "ck_customer_id_id" CHECK ((length("customer_id") > 0 AND instr("customer_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT "ck_annual_start_date_date" CHECK ("annual_start_date" IS NULL OR (date("annual_start_date", '+0 days') IS "annual_start_date")),
    CONSTRAINT "ck_annual_end_date_date" CHECK ("annual_end_date" IS NULL OR (date("annual_end_date", '+0 days') IS "annual_end_date")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from)
) STRICT;

CREATE TABLE "CustomerAlias" (
    "alias_id" TEXT NOT NULL,
    "customer_id" TEXT NOT NULL,
    "source_system" TEXT NOT NULL,
    "source_record_id" TEXT NOT NULL,
    "source_version" TEXT NOT NULL,
    "original_record" TEXT NOT NULL,
    "alias_last_name" TEXT,
    "alias_first_name" TEXT,
    "alias_middle_initial" TEXT,
    "alias_suffix" TEXT,
    "alias_salutation" TEXT,
    "aliase_mail_address" TEXT,
    "gender" TEXT,
    "ssn_tin" TEXT,
    "ssn_type" TEXT,
    "alias_dob" TEXT,
    PRIMARY KEY ("alias_id"),
    UNIQUE ("source_system", "source_record_id", "source_version"),
    FOREIGN KEY ("customer_id") REFERENCES "Customer" ("customer_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_alias_id_id" CHECK ((length("alias_id") > 0 AND instr("alias_id", char(0)) = 0)),
    CONSTRAINT "ck_customer_id_id" CHECK ((length("customer_id") > 0 AND instr("customer_id", char(0)) = 0)),
    CONSTRAINT "ck_alias_dob_date" CHECK ("alias_dob" IS NULL OR (date("alias_dob", '+0 days') IS "alias_dob"))
) STRICT;

CREATE TABLE "CustomerImage" (
    "document_id" TEXT NOT NULL,
    "customer_id" TEXT NOT NULL,
    "image_type" TEXT NOT NULL,
    "file_location" TEXT NOT NULL,
    "received_on" TEXT NOT NULL,
    PRIMARY KEY ("document_id"),
    FOREIGN KEY ("customer_id") REFERENCES "Customer" ("customer_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_document_id_id" CHECK ((length("document_id") > 0 AND instr("document_id", char(0)) = 0)),
    CONSTRAINT "ck_customer_id_id" CHECK ((length("customer_id") > 0 AND instr("customer_id", char(0)) = 0)),
    CONSTRAINT "ck_received_on_date" CHECK ((date("received_on", '+0 days') IS "received_on"))
) STRICT;

CREATE TABLE "CustomerRelation" (
    "relation_id" TEXT NOT NULL,
    "customer_id" TEXT NOT NULL,
    "related_customer_id" TEXT NOT NULL,
    "relation_type" TEXT NOT NULL,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    PRIMARY KEY ("relation_id"),
    UNIQUE ("customer_id", "related_customer_id", "relation_type", "valid_from"),
    FOREIGN KEY ("customer_id") REFERENCES "Customer" ("customer_id") ON DELETE RESTRICT,
    FOREIGN KEY ("related_customer_id") REFERENCES "Customer" ("customer_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_relation_id_id" CHECK ((length("relation_id") > 0 AND instr("relation_id", char(0)) = 0)),
    CONSTRAINT "ck_customer_id_id" CHECK ((length("customer_id") > 0 AND instr("customer_id", char(0)) = 0)),
    CONSTRAINT "ck_related_customer_id_id" CHECK ((length("related_customer_id") > 0 AND instr("related_customer_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from),
    CONSTRAINT ck_distinct_customers CHECK (customer_id <> related_customer_id)
) STRICT;

CREATE TABLE "Employee" (
    "employee_id" TEXT NOT NULL,
    "full_name" TEXT NOT NULL,
    "address" TEXT,
    "emp_last_name" TEXT,
    "emp_first_name" TEXT,
    "emp_middle_inital" TEXT,
    "emp_address1" TEXT,
    "emp_address2" TEXT,
    "emp_city" TEXT,
    "emp_state" TEXT,
    "emp_zip" TEXT,
    PRIMARY KEY ("employee_id"),
    CONSTRAINT "ck_employee_id_id" CHECK ((length("employee_id") > 0 AND instr("employee_id", char(0)) = 0))
) STRICT;

CREATE TABLE "FinancialInstitution" (
    "institution_id" TEXT NOT NULL,
    "institution_name" TEXT NOT NULL,
    "address" TEXT,
    "phone" TEXT,
    "fi_address1" TEXT,
    "fin_address2" TEXT,
    "fin_city" TEXT,
    "fin_state" TEXT,
    "fin_zip" TEXT,
    PRIMARY KEY ("institution_id"),
    CONSTRAINT "ck_institution_id_id" CHECK ((length("institution_id") > 0 AND instr("institution_id", char(0)) = 0))
) STRICT;

CREATE TABLE "GeoCode" (
    "geo_code" TEXT NOT NULL,
    PRIMARY KEY ("geo_code")
) STRICT;

CREATE TABLE "GovernmentAgency" (
    "agency_id" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "state_code" TEXT,
    "contact_details" TEXT,
    "address1" TEXT,
    "address2" TEXT,
    "city" TEXT,
    "zip_code" TEXT,
    "phone" TEXT,
    "contact_name" TEXT,
    "contact_e_mail_address" TEXT,
    PRIMARY KEY ("agency_id"),
    FOREIGN KEY ("state_code") REFERENCES "State" ("state_code") ON DELETE RESTRICT,
    CONSTRAINT "ck_agency_id_id" CHECK ((length("agency_id") > 0 AND instr("agency_id", char(0)) = 0))
) STRICT;

CREATE TABLE "Invoice" (
    "invoice_id" TEXT NOT NULL,
    "invoice_number" TEXT NOT NULL,
    "billing_account_id" TEXT NOT NULL,
    "customer_id" TEXT,
    "issued_on" TEXT NOT NULL,
    "due_on" TEXT NOT NULL,
    "paid_on" TEXT,
    PRIMARY KEY ("invoice_id"),
    UNIQUE ("billing_account_id", "invoice_number"),
    FOREIGN KEY ("billing_account_id") REFERENCES "BillingAccount" ("billing_account_id") ON DELETE RESTRICT,
    FOREIGN KEY ("customer_id") REFERENCES "Customer" ("customer_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_invoice_id_id" CHECK ((length("invoice_id") > 0 AND instr("invoice_id", char(0)) = 0)),
    CONSTRAINT "ck_billing_account_id_id" CHECK ((length("billing_account_id") > 0 AND instr("billing_account_id", char(0)) = 0)),
    CONSTRAINT "ck_customer_id_id" CHECK ("customer_id" IS NULL OR (length("customer_id") > 0 AND instr("customer_id", char(0)) = 0)),
    CONSTRAINT "ck_issued_on_date" CHECK ((date("issued_on", '+0 days') IS "issued_on")),
    CONSTRAINT "ck_due_on_date" CHECK ((date("due_on", '+0 days') IS "due_on")),
    CONSTRAINT "ck_paid_on_date" CHECK ("paid_on" IS NULL OR (date("paid_on", '+0 days') IS "paid_on"))
) STRICT;

CREATE TABLE "InvoiceActivity" (
    "activity_id" TEXT NOT NULL,
    "detail_id" TEXT NOT NULL,
    "occurred_at" TEXT NOT NULL,
    "activity_type" TEXT NOT NULL,
    PRIMARY KEY ("activity_id"),
    FOREIGN KEY ("detail_id") REFERENCES "InvoiceDetail" ("detail_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_activity_id_id" CHECK ((length("activity_id") > 0 AND instr("activity_id", char(0)) = 0)),
    CONSTRAINT "ck_detail_id_id" CHECK ((length("detail_id") > 0 AND instr("detail_id", char(0)) = 0)),
    CONSTRAINT "ck_occurred_at_timestamp" CHECK ((strftime('%Y-%m-%dT%H:%M:%SZ', "occurred_at", '+0 seconds') IS "occurred_at"))
) STRICT;

CREATE TABLE "InvoiceDetail" (
    "detail_id" TEXT NOT NULL,
    "invoice_id" TEXT NOT NULL,
    "line_number" INTEGER NOT NULL,
    "contract_id" TEXT NOT NULL,
    "premium_id" TEXT,
    "subtotal" TEXT NOT NULL,
    "conversion_pending_flag" INTEGER,
    "paid_ahead_flag" INTEGER,
    PRIMARY KEY ("detail_id"),
    UNIQUE ("invoice_id", "line_number"),
    FOREIGN KEY ("invoice_id") REFERENCES "Invoice" ("invoice_id") ON DELETE RESTRICT,
    FOREIGN KEY ("contract_id") REFERENCES "Contract" ("contract_id") ON DELETE RESTRICT,
    FOREIGN KEY ("premium_id") REFERENCES "ContractPremium" ("premium_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_detail_id_id" CHECK ((length("detail_id") > 0 AND instr("detail_id", char(0)) = 0)),
    CONSTRAINT "ck_invoice_id_id" CHECK ((length("invoice_id") > 0 AND instr("invoice_id", char(0)) = 0)),
    CONSTRAINT "ck_contract_id_id" CHECK ((length("contract_id") > 0 AND instr("contract_id", char(0)) = 0)),
    CONSTRAINT "ck_premium_id_id" CHECK ("premium_id" IS NULL OR (length("premium_id") > 0 AND instr("premium_id", char(0)) = 0)),
    CONSTRAINT "ck_subtotal_decimal" CHECK ((instr("subtotal", char(0)) = 0 AND (CASE WHEN substr("subtotal", 1, 1) = '-' THEN substr("subtotal", 2) ELSE "subtotal" END) GLOB '[0-9]*' AND (CASE WHEN substr("subtotal", 1, 1) = '-' THEN substr("subtotal", 2) ELSE "subtotal" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("subtotal", 1, 1) = '-' THEN substr("subtotal", 2) ELSE "subtotal" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("subtotal", 1, 1) = '-' THEN substr("subtotal", 2) ELSE "subtotal" END)) - length(replace((CASE WHEN substr("subtotal", 1, 1) = '-' THEN substr("subtotal", 2) ELSE "subtotal" END), '.', '')) <= 1)),
    CONSTRAINT "ck_conversion_pending_flag_boolean" CHECK ("conversion_pending_flag" IS NULL OR ("conversion_pending_flag" IN (0, 1))),
    CONSTRAINT "ck_paid_ahead_flag_boolean" CHECK ("paid_ahead_flag" IS NULL OR ("paid_ahead_flag" IN (0, 1)))
) STRICT;

CREATE TABLE "InvoiceGrouping" (
    "grouping_id" TEXT NOT NULL,
    "invoice_id" TEXT NOT NULL,
    "billing_allocation_id" TEXT NOT NULL,
    "applied_amount" TEXT NOT NULL,
    PRIMARY KEY ("grouping_id"),
    UNIQUE ("invoice_id", "billing_allocation_id"),
    FOREIGN KEY ("invoice_id") REFERENCES "Invoice" ("invoice_id") ON DELETE RESTRICT,
    FOREIGN KEY ("billing_allocation_id") REFERENCES "BillingRemittance" ("allocation_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_grouping_id_id" CHECK ((length("grouping_id") > 0 AND instr("grouping_id", char(0)) = 0)),
    CONSTRAINT "ck_invoice_id_id" CHECK ((length("invoice_id") > 0 AND instr("invoice_id", char(0)) = 0)),
    CONSTRAINT "ck_billing_allocation_id_id" CHECK ((length("billing_allocation_id") > 0 AND instr("billing_allocation_id", char(0)) = 0)),
    CONSTRAINT "ck_applied_amount_decimal" CHECK ((instr("applied_amount", char(0)) = 0 AND (CASE WHEN substr("applied_amount", 1, 1) = '-' THEN substr("applied_amount", 2) ELSE "applied_amount" END) GLOB '[0-9]*' AND (CASE WHEN substr("applied_amount", 1, 1) = '-' THEN substr("applied_amount", 2) ELSE "applied_amount" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("applied_amount", 1, 1) = '-' THEN substr("applied_amount", 2) ELSE "applied_amount" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("applied_amount", 1, 1) = '-' THEN substr("applied_amount", 2) ELSE "applied_amount" END)) - length(replace((CASE WHEN substr("applied_amount", 1, 1) = '-' THEN substr("applied_amount", 2) ELSE "applied_amount" END), '.', '')) <= 1))
) STRICT;

CREATE TABLE LakeCloudReplica (
    object_id TEXT NOT NULL REFERENCES LakeObject(object_id),
    provider TEXT NOT NULL,
    remote_id TEXT NOT NULL,
    verified_utc TEXT NOT NULL,
    PRIMARY KEY (object_id, provider),
    UNIQUE (provider, remote_id)
) STRICT;

CREATE TABLE LakeCounty (
    county_fips TEXT PRIMARY KEY CHECK (county_fips GLOB '[0-9][0-9][0-9][0-9][0-9]'),
    county_id TEXT NOT NULL UNIQUE REFERENCES "County"(county_id)
) STRICT;

CREATE TABLE LakeDocument (
    document_id TEXT PRIMARY KEY,
    title TEXT NOT NULL,
    canonical_url TEXT NOT NULL UNIQUE
) STRICT;

CREATE TABLE LakeDocumentMeasure (
    document_id TEXT NOT NULL REFERENCES LakeDocument(document_id),
    measure_id TEXT NOT NULL REFERENCES LakeMeasure(measure_id),
    PRIMARY KEY (document_id, measure_id)
) STRICT;

CREATE TABLE LakeDocumentVersion (
    document_id TEXT NOT NULL REFERENCES LakeDocument(document_id),
    source_version TEXT NOT NULL,
    raw_object_id TEXT NOT NULL REFERENCES LakeObject(object_id),
    text_object_id TEXT NOT NULL UNIQUE REFERENCES LakeObject(object_id),
    CHECK (raw_object_id <> text_object_id),
    PRIMARY KEY (document_id, source_version)
) STRICT;

CREATE TABLE LakeExtract (
    source_object_id TEXT PRIMARY KEY REFERENCES LakeObject(object_id),
    state_code TEXT NOT NULL REFERENCES "State"(state_code),
    release_year INTEGER NOT NULL CHECK (release_year BETWEEN 2000 AND 2100),
    value_type TEXT NOT NULL,
    UNIQUE (state_code, release_year, value_type)
) STRICT;

CREATE TABLE LakeExtractMeasure (
    source_object_id TEXT NOT NULL REFERENCES LakeExtract(source_object_id),
    measure_id TEXT NOT NULL REFERENCES LakeMeasure(measure_id),
    estimate_year INTEGER NOT NULL CHECK (estimate_year BETWEEN 2000 AND 2100),
    PRIMARY KEY (source_object_id, measure_id)
) STRICT;

CREATE TABLE LakeMeasure (
    measure_id TEXT PRIMARY KEY,
    measure_name TEXT NOT NULL,
    category TEXT NOT NULL,
    unit TEXT NOT NULL
) STRICT;

CREATE TABLE LakeObject (
    object_id TEXT PRIMARY KEY,
    relative_path TEXT NOT NULL UNIQUE,
    media_type TEXT NOT NULL,
    source_url TEXT NOT NULL,
    source_version TEXT NOT NULL,
    retrieved_utc TEXT NOT NULL,
    byte_count INTEGER NOT NULL CHECK (byte_count > 0),
    sha256 TEXT NOT NULL CHECK (length(sha256) = 64 AND sha256 NOT GLOB '*[^0-9a-f]*')
) STRICT;

CREATE TABLE LakeObservation (
    source_object_id TEXT NOT NULL,
    county_fips TEXT NOT NULL,
    measure_id TEXT NOT NULL,
    prevalence_pct REAL NOT NULL CHECK (prevalence_pct BETWEEN 0 AND 100),
    lower_ci_pct REAL NOT NULL CHECK (lower_ci_pct BETWEEN 0 AND prevalence_pct),
    upper_ci_pct REAL NOT NULL CHECK (upper_ci_pct BETWEEN prevalence_pct AND 100),
    PRIMARY KEY (source_object_id, county_fips, measure_id),
    FOREIGN KEY (source_object_id, county_fips)
        REFERENCES LakePopulation(source_object_id, county_fips),
    FOREIGN KEY (source_object_id, measure_id)
        REFERENCES LakeExtractMeasure(source_object_id, measure_id)
) STRICT;

CREATE TABLE LakePopulation (
    source_object_id TEXT NOT NULL REFERENCES LakeExtract(source_object_id),
    county_fips TEXT NOT NULL REFERENCES LakeCounty(county_fips),
    population_total INTEGER NOT NULL CHECK (population_total > 0),
    population_adults INTEGER NOT NULL CHECK (population_adults BETWEEN 1 AND population_total),
    PRIMARY KEY (source_object_id, county_fips)
) STRICT;

CREATE TABLE "LegacyPolicyAccount" (
    "legacy_link_id" TEXT NOT NULL,
    "contract_id" TEXT NOT NULL,
    "account_id" TEXT NOT NULL,
    "source_system" TEXT NOT NULL,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    PRIMARY KEY ("legacy_link_id"),
    UNIQUE ("contract_id", "account_id", "source_system", "valid_from"),
    FOREIGN KEY ("contract_id") REFERENCES "Contract" ("contract_id") ON DELETE RESTRICT,
    FOREIGN KEY ("account_id") REFERENCES "Account" ("account_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_legacy_link_id_id" CHECK ((length("legacy_link_id") > 0 AND instr("legacy_link_id", char(0)) = 0)),
    CONSTRAINT "ck_contract_id_id" CHECK ((length("contract_id") > 0 AND instr("contract_id", char(0)) = 0)),
    CONSTRAINT "ck_account_id_id" CHECK ((length("account_id") > 0 AND instr("account_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from)
) STRICT;

CREATE TABLE "Level" (
    "level" TEXT NOT NULL,
    "level_name" TEXT NOT NULL,
    "abbreviation" TEXT NOT NULL,
    PRIMARY KEY ("level")
) STRICT;

CREATE TABLE "License" (
    "license_id" TEXT NOT NULL,
    "associate_id" TEXT NOT NULL,
    "agency_id" TEXT NOT NULL,
    "state_code" TEXT NOT NULL,
    "line_of_business" TEXT NOT NULL,
    "license_number" TEXT NOT NULL,
    "issued_on" TEXT NOT NULL,
    "expires_on" TEXT NOT NULL,
    PRIMARY KEY ("license_id"),
    UNIQUE ("agency_id", "state_code", "license_number", "line_of_business"),
    FOREIGN KEY ("associate_id") REFERENCES "Associate" ("associate_id") ON DELETE RESTRICT,
    FOREIGN KEY ("agency_id") REFERENCES "GovernmentAgency" ("agency_id") ON DELETE RESTRICT,
    FOREIGN KEY ("state_code") REFERENCES "State" ("state_code") ON DELETE RESTRICT,
    FOREIGN KEY ("line_of_business") REFERENCES "Product" ("line_of_business") ON DELETE RESTRICT,
    CONSTRAINT "ck_license_id_id" CHECK ((length("license_id") > 0 AND instr("license_id", char(0)) = 0)),
    CONSTRAINT "ck_associate_id_id" CHECK ((length("associate_id") > 0 AND instr("associate_id", char(0)) = 0)),
    CONSTRAINT "ck_agency_id_id" CHECK ((length("agency_id") > 0 AND instr("agency_id", char(0)) = 0)),
    CONSTRAINT "ck_issued_on_date" CHECK ((date("issued_on", '+0 days') IS "issued_on")),
    CONSTRAINT "ck_expires_on_date" CHECK ((date("expires_on", '+0 days') IS "expires_on")),
    CONSTRAINT ck_license_dates CHECK (expires_on > issued_on)
) STRICT;

CREATE TABLE "LicenseWritingNumber" (
    "authorization_id" TEXT NOT NULL,
    "license_id" TEXT NOT NULL,
    "writing_number_id" TEXT NOT NULL,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    PRIMARY KEY ("authorization_id"),
    UNIQUE ("license_id", "writing_number_id", "valid_from"),
    FOREIGN KEY ("license_id") REFERENCES "License" ("license_id") ON DELETE RESTRICT,
    FOREIGN KEY ("writing_number_id") REFERENCES "WritingNumber" ("writing_number_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_authorization_id_id" CHECK ((length("authorization_id") > 0 AND instr("authorization_id", char(0)) = 0)),
    CONSTRAINT "ck_license_id_id" CHECK ((length("license_id") > 0 AND instr("license_id", char(0)) = 0)),
    CONSTRAINT "ck_writing_number_id_id" CHECK ((length("writing_number_id") > 0 AND instr("writing_number_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from)
) STRICT;

CREATE TABLE "ManagerContract" (
    "manager_contract_id" TEXT NOT NULL,
    "writing_number_id" TEXT NOT NULL,
    "sit_code" TEXT NOT NULL,
    "role_id" TEXT,
    "level" TEXT NOT NULL,
    "issue_date" TEXT NOT NULL,
    "parent_contract_id" TEXT,
    "org_unit_id" TEXT NOT NULL,
    "contract_type" TEXT NOT NULL,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    "commission_code" TEXT,
    "contract_sign_date" TEXT,
    "contract_process_date" TEXT,
    PRIMARY KEY ("manager_contract_id"),
    UNIQUE ("writing_number_id", "sit_code", "level", "issue_date"),
    FOREIGN KEY ("writing_number_id") REFERENCES "WritingNumber" ("writing_number_id") ON DELETE RESTRICT,
    FOREIGN KEY ("role_id") REFERENCES "RoleType" ("role_id") ON DELETE RESTRICT,
    FOREIGN KEY ("level") REFERENCES "Level" ("level") ON DELETE RESTRICT,
    FOREIGN KEY ("parent_contract_id") REFERENCES "ManagerContract" ("manager_contract_id") ON DELETE RESTRICT,
    FOREIGN KEY ("org_unit_id") REFERENCES "OrgUnit" ("org_unit_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_manager_contract_id_id" CHECK ((length("manager_contract_id") > 0 AND instr("manager_contract_id", char(0)) = 0)),
    CONSTRAINT "ck_writing_number_id_id" CHECK ((length("writing_number_id") > 0 AND instr("writing_number_id", char(0)) = 0)),
    CONSTRAINT "ck_role_id_id" CHECK ("role_id" IS NULL OR (length("role_id") > 0 AND instr("role_id", char(0)) = 0)),
    CONSTRAINT "ck_issue_date_date" CHECK ((date("issue_date", '+0 days') IS "issue_date")),
    CONSTRAINT "ck_parent_contract_id_id" CHECK ("parent_contract_id" IS NULL OR (length("parent_contract_id") > 0 AND instr("parent_contract_id", char(0)) = 0)),
    CONSTRAINT "ck_org_unit_id_id" CHECK ((length("org_unit_id") > 0 AND instr("org_unit_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT "ck_contract_sign_date_date" CHECK ("contract_sign_date" IS NULL OR (date("contract_sign_date", '+0 days') IS "contract_sign_date")),
    CONSTRAINT "ck_contract_process_date_date" CHECK ("contract_process_date" IS NULL OR (date("contract_process_date", '+0 days') IS "contract_process_date")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from),
    CONSTRAINT ck_distinct_parent_contract CHECK (parent_contract_id IS NULL OR parent_contract_id <> manager_contract_id)
) STRICT;

CREATE TABLE "Material" (
    "material_id" TEXT NOT NULL,
    "material_name" TEXT NOT NULL,
    "description" TEXT NOT NULL,
    PRIMARY KEY ("material_id"),
    CONSTRAINT "ck_material_id_id" CHECK ((length("material_id") > 0 AND instr("material_id", char(0)) = 0))
) STRICT;

CREATE TABLE "OrgPosition" (
    "position_id" TEXT NOT NULL,
    "org_unit_id" TEXT NOT NULL,
    "role_id" TEXT NOT NULL,
    "level" TEXT NOT NULL,
    "associate_id" TEXT,
    "employee_id" TEXT,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    PRIMARY KEY ("position_id"),
    FOREIGN KEY ("org_unit_id") REFERENCES "OrgUnit" ("org_unit_id") ON DELETE RESTRICT,
    FOREIGN KEY ("role_id") REFERENCES "RoleType" ("role_id") ON DELETE RESTRICT,
    FOREIGN KEY ("level") REFERENCES "Level" ("level") ON DELETE RESTRICT,
    FOREIGN KEY ("associate_id") REFERENCES "Associate" ("associate_id") ON DELETE RESTRICT,
    FOREIGN KEY ("employee_id") REFERENCES "Employee" ("employee_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_position_id_id" CHECK ((length("position_id") > 0 AND instr("position_id", char(0)) = 0)),
    CONSTRAINT "ck_org_unit_id_id" CHECK ((length("org_unit_id") > 0 AND instr("org_unit_id", char(0)) = 0)),
    CONSTRAINT "ck_role_id_id" CHECK ((length("role_id") > 0 AND instr("role_id", char(0)) = 0)),
    CONSTRAINT "ck_associate_id_id" CHECK ("associate_id" IS NULL OR (length("associate_id") > 0 AND instr("associate_id", char(0)) = 0)),
    CONSTRAINT "ck_employee_id_id" CHECK ("employee_id" IS NULL OR (length("employee_id") > 0 AND instr("employee_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from),
    CONSTRAINT ck_one_position_occupant CHECK ((associate_id IS NULL) <> (employee_id IS NULL))
) STRICT;

CREATE TABLE "OrgUnit" (
    "org_unit_id" TEXT NOT NULL,
    "unit_type" TEXT NOT NULL,
    "unit_name" TEXT NOT NULL,
    "parent_unit_id" TEXT,
    "state_code" TEXT,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    PRIMARY KEY ("org_unit_id"),
    FOREIGN KEY ("parent_unit_id") REFERENCES "OrgUnit" ("org_unit_id") ON DELETE RESTRICT,
    FOREIGN KEY ("state_code") REFERENCES "State" ("state_code") ON DELETE RESTRICT,
    CONSTRAINT "ck_org_unit_id_id" CHECK ((length("org_unit_id") > 0 AND instr("org_unit_id", char(0)) = 0)),
    CONSTRAINT "ck_parent_unit_id_id" CHECK ("parent_unit_id" IS NULL OR (length("parent_unit_id") > 0 AND instr("parent_unit_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from),
    CONSTRAINT ck_unit_types CHECK (unit_type IN ('TERRITORY', 'STATE_OPERATION', 'STATE_DIVISION', 'REGION', 'DISTRICT')),
    CONSTRAINT ck_territory_root CHECK ((parent_unit_id IS NULL) = (unit_type = 'TERRITORY')),
    CONSTRAINT ck_distinct_parent_unit CHECK (parent_unit_id IS NULL OR parent_unit_id <> org_unit_id),
    CONSTRAINT ck_division_has_state CHECK (unit_type <> 'STATE_DIVISION' OR state_code IS NOT NULL)
) STRICT;

CREATE TABLE "PayAdvance" (
    "advance_id" TEXT NOT NULL,
    "associate_id" TEXT NOT NULL,
    "advance_name" TEXT NOT NULL,
    "amount" TEXT NOT NULL,
    PRIMARY KEY ("advance_id"),
    FOREIGN KEY ("associate_id") REFERENCES "Associate" ("associate_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_advance_id_id" CHECK ((length("advance_id") > 0 AND instr("advance_id", char(0)) = 0)),
    CONSTRAINT "ck_associate_id_id" CHECK ((length("associate_id") > 0 AND instr("associate_id", char(0)) = 0)),
    CONSTRAINT "ck_amount_decimal" CHECK ((instr("amount", char(0)) = 0 AND (CASE WHEN substr("amount", 1, 1) = '-' THEN substr("amount", 2) ELSE "amount" END) GLOB '[0-9]*' AND (CASE WHEN substr("amount", 1, 1) = '-' THEN substr("amount", 2) ELSE "amount" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("amount", 1, 1) = '-' THEN substr("amount", 2) ELSE "amount" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("amount", 1, 1) = '-' THEN substr("amount", 2) ELSE "amount" END)) - length(replace((CASE WHEN substr("amount", 1, 1) = '-' THEN substr("amount", 2) ELSE "amount" END), '.', '')) <= 1))
) STRICT;

CREATE TABLE "PhoneType" (
    "phone_type" TEXT NOT NULL,
    "description" TEXT NOT NULL,
    PRIMARY KEY ("phone_type")
) STRICT;

CREATE TABLE PhysicalRefreshRun (
 run_id TEXT PRIMARY KEY,
 refreshed_utc TEXT NOT NULL,
 source_row_count INTEGER NOT NULL CHECK(source_row_count >= 0),
 input_sha256 TEXT NOT NULL CHECK(length(input_sha256) = 64),
 definition_version TEXT NOT NULL
) STRICT;

CREATE TABLE "PlanAgency" (
    "plan_agency_id" TEXT NOT NULL,
    "plan_id" TEXT NOT NULL,
    "agency_id" TEXT NOT NULL,
    PRIMARY KEY ("plan_agency_id"),
    UNIQUE ("plan_id", "agency_id"),
    FOREIGN KEY ("plan_id") REFERENCES "ProductPlan" ("plan_id") ON DELETE RESTRICT,
    FOREIGN KEY ("agency_id") REFERENCES "GovernmentAgency" ("agency_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_plan_agency_id_id" CHECK ((length("plan_agency_id") > 0 AND instr("plan_agency_id", char(0)) = 0)),
    CONSTRAINT "ck_plan_id_id" CHECK ((length("plan_id") > 0 AND instr("plan_id", char(0)) = 0)),
    CONSTRAINT "ck_agency_id_id" CHECK ((length("agency_id") > 0 AND instr("agency_id", char(0)) = 0))
) STRICT;

CREATE TABLE PlanEvidenceMeasure (
    plan_id TEXT NOT NULL REFERENCES "ProductPlan"(plan_id),
    measure_id TEXT NOT NULL REFERENCES LakeMeasure(measure_id),
    planning_use TEXT NOT NULL CHECK (planning_use IN ('outcome', 'context')),
    PRIMARY KEY (plan_id, measure_id)
) STRICT;

CREATE TABLE PlanEvidenceScope (
    plan_id TEXT NOT NULL REFERENCES "ProductPlan"(plan_id),
    county_fips TEXT NOT NULL REFERENCES LakeCounty(county_fips),
    PRIMARY KEY (plan_id, county_fips)
) STRICT;

CREATE TABLE PlanMeasureSummary (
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

CREATE TABLE "PolicyDetail" (
    "contract_id" TEXT NOT NULL,
    "kind" TEXT NOT NULL,
    "principal" TEXT,
    "interest_rate" TEXT,
    "cash_value" TEXT,
    "transit_one_flag" INTEGER,
    "legacy_group_data" TEXT,
    "investment_code" TEXT,
    "declared_source_code" TEXT,
    "interest_type" TEXT,
    "billing_code" TEXT,
    "legal_last_name" TEXT,
    "legal_first_name" TEXT,
    "legal_middle_initial" TEXT,
    "legal_name_change_reason" TEXT,
    "mortality" TEXT,
    "pmr_d_fields" TEXT,
    "accrued_interest" TEXT,
    "paid_to_date" TEXT,
    "last_activity_date" TEXT,
    PRIMARY KEY ("contract_id"),
    FOREIGN KEY ("contract_id") REFERENCES "Contract" ("contract_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_contract_id_id" CHECK ((length("contract_id") > 0 AND instr("contract_id", char(0)) = 0)),
    CONSTRAINT "ck_principal_decimal" CHECK ("principal" IS NULL OR (instr("principal", char(0)) = 0 AND (CASE WHEN substr("principal", 1, 1) = '-' THEN substr("principal", 2) ELSE "principal" END) GLOB '[0-9]*' AND (CASE WHEN substr("principal", 1, 1) = '-' THEN substr("principal", 2) ELSE "principal" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("principal", 1, 1) = '-' THEN substr("principal", 2) ELSE "principal" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("principal", 1, 1) = '-' THEN substr("principal", 2) ELSE "principal" END)) - length(replace((CASE WHEN substr("principal", 1, 1) = '-' THEN substr("principal", 2) ELSE "principal" END), '.', '')) <= 1)),
    CONSTRAINT "ck_interest_rate_decimal" CHECK ("interest_rate" IS NULL OR (instr("interest_rate", char(0)) = 0 AND (CASE WHEN substr("interest_rate", 1, 1) = '-' THEN substr("interest_rate", 2) ELSE "interest_rate" END) GLOB '[0-9]*' AND (CASE WHEN substr("interest_rate", 1, 1) = '-' THEN substr("interest_rate", 2) ELSE "interest_rate" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("interest_rate", 1, 1) = '-' THEN substr("interest_rate", 2) ELSE "interest_rate" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("interest_rate", 1, 1) = '-' THEN substr("interest_rate", 2) ELSE "interest_rate" END)) - length(replace((CASE WHEN substr("interest_rate", 1, 1) = '-' THEN substr("interest_rate", 2) ELSE "interest_rate" END), '.', '')) <= 1)),
    CONSTRAINT "ck_cash_value_decimal" CHECK ("cash_value" IS NULL OR (instr("cash_value", char(0)) = 0 AND (CASE WHEN substr("cash_value", 1, 1) = '-' THEN substr("cash_value", 2) ELSE "cash_value" END) GLOB '[0-9]*' AND (CASE WHEN substr("cash_value", 1, 1) = '-' THEN substr("cash_value", 2) ELSE "cash_value" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("cash_value", 1, 1) = '-' THEN substr("cash_value", 2) ELSE "cash_value" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("cash_value", 1, 1) = '-' THEN substr("cash_value", 2) ELSE "cash_value" END)) - length(replace((CASE WHEN substr("cash_value", 1, 1) = '-' THEN substr("cash_value", 2) ELSE "cash_value" END), '.', '')) <= 1)),
    CONSTRAINT "ck_transit_one_flag_boolean" CHECK ("transit_one_flag" IS NULL OR ("transit_one_flag" IN (0, 1))),
    CONSTRAINT "ck_accrued_interest_decimal" CHECK ("accrued_interest" IS NULL OR (instr("accrued_interest", char(0)) = 0 AND (CASE WHEN substr("accrued_interest", 1, 1) = '-' THEN substr("accrued_interest", 2) ELSE "accrued_interest" END) GLOB '[0-9]*' AND (CASE WHEN substr("accrued_interest", 1, 1) = '-' THEN substr("accrued_interest", 2) ELSE "accrued_interest" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("accrued_interest", 1, 1) = '-' THEN substr("accrued_interest", 2) ELSE "accrued_interest" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("accrued_interest", 1, 1) = '-' THEN substr("accrued_interest", 2) ELSE "accrued_interest" END)) - length(replace((CASE WHEN substr("accrued_interest", 1, 1) = '-' THEN substr("accrued_interest", 2) ELSE "accrued_interest" END), '.', '')) <= 1)),
    CONSTRAINT "ck_paid_to_date_date" CHECK ("paid_to_date" IS NULL OR (date("paid_to_date", '+0 days') IS "paid_to_date")),
    CONSTRAINT "ck_last_activity_date_date" CHECK ("last_activity_date" IS NULL OR (date("last_activity_date", '+0 days') IS "last_activity_date")),
    CONSTRAINT ck_policy_detail_kind CHECK (kind IN ('AH', 'LIFE', 'FLEX')),
    CONSTRAINT ck_life_detail_only CHECK (kind = 'LIFE' OR (principal IS NULL AND interest_rate IS NULL AND cash_value IS NULL)),
    CONSTRAINT ck_flex_detail_only CHECK (kind = 'FLEX' OR transit_one_flag IS NULL)
) STRICT;

CREATE TABLE "PolicyEvent" (
    "event_id" TEXT NOT NULL,
    "contract_id" TEXT NOT NULL,
    "event_date" TEXT NOT NULL,
    "event_kind" TEXT NOT NULL,
    "legacy_group_data" TEXT,
    "pmr_m0_fields" TEXT,
    "pmr_m1_fields" TEXT,
    "pmr_m2_fields" TEXT,
    "pmr_m3_fields" TEXT,
    "pmr_m4_fields" TEXT,
    "pmr_m5_fields" TEXT,
    "pmr_m6_fields" TEXT,
    "pmr_m7_fields" TEXT,
    PRIMARY KEY ("event_id"),
    FOREIGN KEY ("contract_id") REFERENCES "Contract" ("contract_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_event_id_id" CHECK ((length("event_id") > 0 AND instr("event_id", char(0)) = 0)),
    CONSTRAINT "ck_contract_id_id" CHECK ((length("contract_id") > 0 AND instr("contract_id", char(0)) = 0)),
    CONSTRAINT "ck_event_date_date" CHECK ((date("event_date", '+0 days') IS "event_date"))
) STRICT;

CREATE TABLE "PositionAssistant" (
    "assistant_id" TEXT NOT NULL,
    "position_id" TEXT NOT NULL,
    "full_name" TEXT NOT NULL,
    "phone" TEXT,
    "email" TEXT,
    PRIMARY KEY ("assistant_id"),
    FOREIGN KEY ("position_id") REFERENCES "OrgPosition" ("position_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_assistant_id_id" CHECK ((length("assistant_id") > 0 AND instr("assistant_id", char(0)) = 0)),
    CONSTRAINT "ck_position_id_id" CHECK ((length("position_id") > 0 AND instr("position_id", char(0)) = 0))
) STRICT;

CREATE TABLE "PostalArea" (
    "postal_area_id" TEXT NOT NULL,
    "county_id" TEXT NOT NULL,
    "postal_code" TEXT NOT NULL,
    PRIMARY KEY ("postal_area_id"),
    UNIQUE ("county_id", "postal_code"),
    FOREIGN KEY ("county_id") REFERENCES "County" ("county_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_postal_area_id_id" CHECK ((length("postal_area_id") > 0 AND instr("postal_area_id", char(0)) = 0)),
    CONSTRAINT "ck_county_id_id" CHECK ((length("county_id") > 0 AND instr("county_id", char(0)) = 0))
) STRICT;

CREATE TABLE "PremiumCommission" (
    "allocation_id" TEXT NOT NULL,
    "premium_id" TEXT NOT NULL,
    "manager_contract_id" TEXT NOT NULL,
    "commission_rate" TEXT NOT NULL,
    "amount" TEXT NOT NULL,
    "earned_on" TEXT NOT NULL,
    "pmr_c_fields" TEXT,
    PRIMARY KEY ("allocation_id"),
    FOREIGN KEY ("premium_id") REFERENCES "ContractPremium" ("premium_id") ON DELETE RESTRICT,
    FOREIGN KEY ("manager_contract_id") REFERENCES "ManagerContract" ("manager_contract_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_allocation_id_id" CHECK ((length("allocation_id") > 0 AND instr("allocation_id", char(0)) = 0)),
    CONSTRAINT "ck_premium_id_id" CHECK ((length("premium_id") > 0 AND instr("premium_id", char(0)) = 0)),
    CONSTRAINT "ck_manager_contract_id_id" CHECK ((length("manager_contract_id") > 0 AND instr("manager_contract_id", char(0)) = 0)),
    CONSTRAINT "ck_commission_rate_decimal" CHECK ((instr("commission_rate", char(0)) = 0 AND (CASE WHEN substr("commission_rate", 1, 1) = '-' THEN substr("commission_rate", 2) ELSE "commission_rate" END) GLOB '[0-9]*' AND (CASE WHEN substr("commission_rate", 1, 1) = '-' THEN substr("commission_rate", 2) ELSE "commission_rate" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("commission_rate", 1, 1) = '-' THEN substr("commission_rate", 2) ELSE "commission_rate" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("commission_rate", 1, 1) = '-' THEN substr("commission_rate", 2) ELSE "commission_rate" END)) - length(replace((CASE WHEN substr("commission_rate", 1, 1) = '-' THEN substr("commission_rate", 2) ELSE "commission_rate" END), '.', '')) <= 1)),
    CONSTRAINT "ck_amount_decimal" CHECK ((instr("amount", char(0)) = 0 AND (CASE WHEN substr("amount", 1, 1) = '-' THEN substr("amount", 2) ELSE "amount" END) GLOB '[0-9]*' AND (CASE WHEN substr("amount", 1, 1) = '-' THEN substr("amount", 2) ELSE "amount" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("amount", 1, 1) = '-' THEN substr("amount", 2) ELSE "amount" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("amount", 1, 1) = '-' THEN substr("amount", 2) ELSE "amount" END)) - length(replace((CASE WHEN substr("amount", 1, 1) = '-' THEN substr("amount", 2) ELSE "amount" END), '.', '')) <= 1)),
    CONSTRAINT "ck_earned_on_date" CHECK ((date("earned_on", '+0 days') IS "earned_on"))
) STRICT;

CREATE TABLE "PremiumDetail" (
    "premium_id" TEXT NOT NULL,
    "kind" TEXT NOT NULL,
    "legacy_group_data" TEXT,
    "pmr_p_ah_fields" TEXT,
    "pmr_a_life_fields" TEXT,
    "pmr_b_life_fields" TEXT,
    "pmr_p_life_fields" TEXT,
    "pmr_w_fields" TEXT,
    PRIMARY KEY ("premium_id"),
    FOREIGN KEY ("premium_id") REFERENCES "ContractPremium" ("premium_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_premium_id_id" CHECK ((length("premium_id") > 0 AND instr("premium_id", char(0)) = 0)),
    CONSTRAINT ck_premium_detail_kind CHECK (kind IN ('AH', 'LIFE', 'FLEX'))
) STRICT;

CREATE TABLE "Product" (
    "line_of_business" TEXT NOT NULL,
    "description" TEXT NOT NULL,
    PRIMARY KEY ("line_of_business")
) STRICT;

CREATE TABLE "ProductGuideline" (
    "guideline_id" TEXT NOT NULL,
    "series_id" TEXT,
    "rider_id" TEXT,
    "guideline_name" TEXT NOT NULL,
    "description" TEXT NOT NULL,
    PRIMARY KEY ("guideline_id"),
    FOREIGN KEY ("series_id") REFERENCES "ProductSeries" ("series_id") ON DELETE RESTRICT,
    FOREIGN KEY ("rider_id") REFERENCES "ProductRider" ("rider_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_guideline_id_id" CHECK ((length("guideline_id") > 0 AND instr("guideline_id", char(0)) = 0)),
    CONSTRAINT "ck_series_id_id" CHECK ("series_id" IS NULL OR (length("series_id") > 0 AND instr("series_id", char(0)) = 0)),
    CONSTRAINT "ck_rider_id_id" CHECK ("rider_id" IS NULL OR (length("rider_id") > 0 AND instr("rider_id", char(0)) = 0)),
    CONSTRAINT ck_one_guideline_parent CHECK ((series_id IS NULL) <> (rider_id IS NULL))
) STRICT;

CREATE TABLE "ProductPlan" (
    "plan_id" TEXT NOT NULL,
    "series_id" TEXT NOT NULL,
    "plan_name" TEXT NOT NULL,
    "plan_code" TEXT NOT NULL,
    "description" TEXT NOT NULL,
    "base_annual_premium" TEXT,
    "ratebook_location_code" TEXT,
    "benefit" TEXT,
    PRIMARY KEY ("plan_id"),
    UNIQUE ("series_id", "plan_name"),
    FOREIGN KEY ("series_id") REFERENCES "ProductSeries" ("series_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_plan_id_id" CHECK ((length("plan_id") > 0 AND instr("plan_id", char(0)) = 0)),
    CONSTRAINT "ck_series_id_id" CHECK ((length("series_id") > 0 AND instr("series_id", char(0)) = 0)),
    CONSTRAINT "ck_base_annual_premium_decimal" CHECK ("base_annual_premium" IS NULL OR (instr("base_annual_premium", char(0)) = 0 AND (CASE WHEN substr("base_annual_premium", 1, 1) = '-' THEN substr("base_annual_premium", 2) ELSE "base_annual_premium" END) GLOB '[0-9]*' AND (CASE WHEN substr("base_annual_premium", 1, 1) = '-' THEN substr("base_annual_premium", 2) ELSE "base_annual_premium" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("base_annual_premium", 1, 1) = '-' THEN substr("base_annual_premium", 2) ELSE "base_annual_premium" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("base_annual_premium", 1, 1) = '-' THEN substr("base_annual_premium", 2) ELSE "base_annual_premium" END)) - length(replace((CASE WHEN substr("base_annual_premium", 1, 1) = '-' THEN substr("base_annual_premium", 2) ELSE "base_annual_premium" END), '.', '')) <= 1))
) STRICT;

CREATE TABLE "ProductRider" (
    "rider_id" TEXT NOT NULL,
    "plan_id" TEXT NOT NULL,
    "rider_name" TEXT NOT NULL,
    "description" TEXT NOT NULL,
    "annual_premium" TEXT,
    "rate_book_location_code" TEXT,
    PRIMARY KEY ("rider_id"),
    UNIQUE ("plan_id", "rider_name"),
    FOREIGN KEY ("plan_id") REFERENCES "ProductPlan" ("plan_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_rider_id_id" CHECK ((length("rider_id") > 0 AND instr("rider_id", char(0)) = 0)),
    CONSTRAINT "ck_plan_id_id" CHECK ((length("plan_id") > 0 AND instr("plan_id", char(0)) = 0)),
    CONSTRAINT "ck_annual_premium_decimal" CHECK ("annual_premium" IS NULL OR (instr("annual_premium", char(0)) = 0 AND (CASE WHEN substr("annual_premium", 1, 1) = '-' THEN substr("annual_premium", 2) ELSE "annual_premium" END) GLOB '[0-9]*' AND (CASE WHEN substr("annual_premium", 1, 1) = '-' THEN substr("annual_premium", 2) ELSE "annual_premium" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("annual_premium", 1, 1) = '-' THEN substr("annual_premium", 2) ELSE "annual_premium" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("annual_premium", 1, 1) = '-' THEN substr("annual_premium", 2) ELSE "annual_premium" END)) - length(replace((CASE WHEN substr("annual_premium", 1, 1) = '-' THEN substr("annual_premium", 2) ELSE "annual_premium" END), '.', '')) <= 1))
) STRICT;

CREATE TABLE "ProductSeries" (
    "series_id" TEXT NOT NULL,
    "line_of_business" TEXT NOT NULL,
    "series_name" TEXT NOT NULL,
    "description" TEXT NOT NULL,
    PRIMARY KEY ("series_id"),
    UNIQUE ("line_of_business", "series_name"),
    FOREIGN KEY ("line_of_business") REFERENCES "Product" ("line_of_business") ON DELETE RESTRICT,
    CONSTRAINT "ck_series_id_id" CHECK ((length("series_id") > 0 AND instr("series_id", char(0)) = 0))
) STRICT;

CREATE TABLE "ProductionCredit" (
    "credit_id" TEXT NOT NULL,
    "premium_id" TEXT NOT NULL,
    "org_unit_id" TEXT NOT NULL,
    "position_id" TEXT,
    "split_share" TEXT NOT NULL,
    "credited_on" TEXT NOT NULL,
    PRIMARY KEY ("credit_id"),
    FOREIGN KEY ("premium_id") REFERENCES "ContractPremium" ("premium_id") ON DELETE RESTRICT,
    FOREIGN KEY ("org_unit_id") REFERENCES "OrgUnit" ("org_unit_id") ON DELETE RESTRICT,
    FOREIGN KEY ("position_id") REFERENCES "OrgPosition" ("position_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_credit_id_id" CHECK ((length("credit_id") > 0 AND instr("credit_id", char(0)) = 0)),
    CONSTRAINT "ck_premium_id_id" CHECK ((length("premium_id") > 0 AND instr("premium_id", char(0)) = 0)),
    CONSTRAINT "ck_org_unit_id_id" CHECK ((length("org_unit_id") > 0 AND instr("org_unit_id", char(0)) = 0)),
    CONSTRAINT "ck_position_id_id" CHECK ("position_id" IS NULL OR (length("position_id") > 0 AND instr("position_id", char(0)) = 0)),
    CONSTRAINT "ck_split_share_decimal" CHECK ((instr("split_share", char(0)) = 0 AND (CASE WHEN substr("split_share", 1, 1) = '-' THEN substr("split_share", 2) ELSE "split_share" END) GLOB '[0-9]*' AND (CASE WHEN substr("split_share", 1, 1) = '-' THEN substr("split_share", 2) ELSE "split_share" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("split_share", 1, 1) = '-' THEN substr("split_share", 2) ELSE "split_share" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("split_share", 1, 1) = '-' THEN substr("split_share", 2) ELSE "split_share" END)) - length(replace((CASE WHEN substr("split_share", 1, 1) = '-' THEN substr("split_share", 2) ELSE "split_share" END), '.', '')) <= 1)),
    CONSTRAINT "ck_credited_on_date" CHECK ((date("credited_on", '+0 days') IS "credited_on")),
    CONSTRAINT ck_production_share CHECK (split_share NOT GLOB '-*' AND split_share GLOB '*[1-9]*' AND (ltrim(split_share, '0') GLOB '.[0-9]*' OR ltrim(split_share, '0') = '1' OR (ltrim(split_share, '0') GLOB '1.*' AND rtrim(ltrim(split_share, '0'), '0') = '1.')))
) STRICT;

CREATE TABLE "Prospect" (
    "prospect_id" TEXT NOT NULL,
    "associate_id" TEXT NOT NULL,
    "account_id" TEXT,
    "prospect_name" TEXT NOT NULL,
    "address" TEXT,
    "phone" TEXT,
    "contact_date" TEXT NOT NULL,
    "prospect_address1" TEXT,
    "prospect_address2" TEXT,
    "prospect_city" TEXT,
    "prospect_state" TEXT,
    "prospect_zip" TEXT,
    PRIMARY KEY ("prospect_id"),
    FOREIGN KEY ("associate_id") REFERENCES "Associate" ("associate_id") ON DELETE RESTRICT,
    FOREIGN KEY ("account_id") REFERENCES "Account" ("account_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_prospect_id_id" CHECK ((length("prospect_id") > 0 AND instr("prospect_id", char(0)) = 0)),
    CONSTRAINT "ck_associate_id_id" CHECK ((length("associate_id") > 0 AND instr("associate_id", char(0)) = 0)),
    CONSTRAINT "ck_account_id_id" CHECK ("account_id" IS NULL OR (length("account_id") > 0 AND instr("account_id", char(0)) = 0)),
    CONSTRAINT "ck_contact_date_date" CHECK ((date("contact_date", '+0 days') IS "contact_date"))
) STRICT;

CREATE TABLE "ProspectItem" (
    "item_id" TEXT NOT NULL,
    "prospect_id" TEXT NOT NULL,
    "item_name" TEXT NOT NULL,
    "description" TEXT NOT NULL,
    PRIMARY KEY ("item_id"),
    FOREIGN KEY ("prospect_id") REFERENCES "Prospect" ("prospect_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_item_id_id" CHECK ((length("item_id") > 0 AND instr("item_id", char(0)) = 0)),
    CONSTRAINT "ck_prospect_id_id" CHECK ((length("prospect_id") > 0 AND instr("prospect_id", char(0)) = 0))
) STRICT;

CREATE TABLE "RegionPostalArea" (
    "coverage_id" TEXT NOT NULL,
    "region_id" TEXT NOT NULL,
    "postal_area_id" TEXT NOT NULL,
    "valid_from" TEXT NOT NULL,
    "valid_to" TEXT,
    PRIMARY KEY ("coverage_id"),
    UNIQUE ("region_id", "postal_area_id", "valid_from"),
    FOREIGN KEY ("region_id") REFERENCES "OrgUnit" ("org_unit_id") ON DELETE RESTRICT,
    FOREIGN KEY ("postal_area_id") REFERENCES "PostalArea" ("postal_area_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_coverage_id_id" CHECK ((length("coverage_id") > 0 AND instr("coverage_id", char(0)) = 0)),
    CONSTRAINT "ck_region_id_id" CHECK ((length("region_id") > 0 AND instr("region_id", char(0)) = 0)),
    CONSTRAINT "ck_postal_area_id_id" CHECK ((length("postal_area_id") > 0 AND instr("postal_area_id", char(0)) = 0)),
    CONSTRAINT "ck_valid_from_date" CHECK ((date("valid_from", '+0 days') IS "valid_from")),
    CONSTRAINT "ck_valid_to_date" CHECK ("valid_to" IS NULL OR (date("valid_to", '+0 days') IS "valid_to")),
    CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from)
) STRICT;

CREATE TABLE "Remittance" (
    "remittance_id" TEXT NOT NULL,
    "contract_id" TEXT NOT NULL,
    "payer_id" TEXT NOT NULL,
    "institution_id" TEXT,
    "amount" TEXT NOT NULL,
    "payment_method" TEXT NOT NULL,
    "payment_date" TEXT NOT NULL,
    "remittance_freq" TEXT,
    "remittance_date" TEXT,
    PRIMARY KEY ("remittance_id"),
    FOREIGN KEY ("contract_id") REFERENCES "Contract" ("contract_id") ON DELETE RESTRICT,
    FOREIGN KEY ("payer_id") REFERENCES "Customer" ("customer_id") ON DELETE RESTRICT,
    FOREIGN KEY ("institution_id") REFERENCES "FinancialInstitution" ("institution_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_remittance_id_id" CHECK ((length("remittance_id") > 0 AND instr("remittance_id", char(0)) = 0)),
    CONSTRAINT "ck_contract_id_id" CHECK ((length("contract_id") > 0 AND instr("contract_id", char(0)) = 0)),
    CONSTRAINT "ck_payer_id_id" CHECK ((length("payer_id") > 0 AND instr("payer_id", char(0)) = 0)),
    CONSTRAINT "ck_institution_id_id" CHECK ("institution_id" IS NULL OR (length("institution_id") > 0 AND instr("institution_id", char(0)) = 0)),
    CONSTRAINT "ck_amount_decimal" CHECK ((instr("amount", char(0)) = 0 AND (CASE WHEN substr("amount", 1, 1) = '-' THEN substr("amount", 2) ELSE "amount" END) GLOB '[0-9]*' AND (CASE WHEN substr("amount", 1, 1) = '-' THEN substr("amount", 2) ELSE "amount" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("amount", 1, 1) = '-' THEN substr("amount", 2) ELSE "amount" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("amount", 1, 1) = '-' THEN substr("amount", 2) ELSE "amount" END)) - length(replace((CASE WHEN substr("amount", 1, 1) = '-' THEN substr("amount", 2) ELSE "amount" END), '.', '')) <= 1)),
    CONSTRAINT "ck_payment_date_date" CHECK ((date("payment_date", '+0 days') IS "payment_date")),
    CONSTRAINT "ck_remittance_date_date" CHECK ("remittance_date" IS NULL OR (date("remittance_date", '+0 days') IS "remittance_date"))
) STRICT;

CREATE TABLE "RoleType" (
    "role_id" TEXT NOT NULL,
    "domain" TEXT NOT NULL,
    "role_code" TEXT NOT NULL,
    "description" TEXT NOT NULL,
    PRIMARY KEY ("role_id"),
    UNIQUE ("domain", "role_code"),
    CONSTRAINT "ck_role_id_id" CHECK ((length("role_id") > 0 AND instr("role_id", char(0)) = 0))
) STRICT;

CREATE TABLE "SeriesRateRule" (
    "rule_id" TEXT NOT NULL,
    "series_id" TEXT NOT NULL,
    "rule_kind" TEXT NOT NULL,
    "rule_definition" TEXT,
    PRIMARY KEY ("rule_id"),
    FOREIGN KEY ("series_id") REFERENCES "ProductSeries" ("series_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_rule_id_id" CHECK ((length("rule_id") > 0 AND instr("rule_id", char(0)) = 0)),
    CONSTRAINT "ck_series_id_id" CHECK ((length("series_id") > 0 AND instr("series_id", char(0)) = 0)),
    CONSTRAINT ck_known_rate_rule CHECK (rule_kind IN ('RATE_TIER', 'RENEWAL_QUALIFIER'))
) STRICT;

CREATE TABLE "State" (
    "state_code" TEXT NOT NULL,
    "state_name" TEXT NOT NULL,
    PRIMARY KEY ("state_code")
) STRICT;

CREATE TABLE "UnderwritingImage" (
    "document_id" TEXT NOT NULL,
    "underwriting_id" TEXT NOT NULL,
    "image_type" TEXT NOT NULL,
    "file_location" TEXT NOT NULL,
    "received_on" TEXT NOT NULL,
    "karz" TEXT,
    PRIMARY KEY ("document_id"),
    FOREIGN KEY ("underwriting_id") REFERENCES "ContractUnderwriting" ("underwriting_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_document_id_id" CHECK ((length("document_id") > 0 AND instr("document_id", char(0)) = 0)),
    CONSTRAINT "ck_underwriting_id_id" CHECK ((length("underwriting_id") > 0 AND instr("underwriting_id", char(0)) = 0)),
    CONSTRAINT "ck_received_on_date" CHECK ((date("received_on", '+0 days') IS "received_on"))
) STRICT;

CREATE TABLE "WritingNumber" (
    "writing_number_id" TEXT NOT NULL,
    "company_code" TEXT NOT NULL,
    "writing_number" TEXT NOT NULL,
    "associate_id" TEXT NOT NULL,
    "dba_id" TEXT,
    "status" TEXT NOT NULL,
    "issued_on" TEXT NOT NULL,
    "vested_flag" INTEGER,
    "no_pay_rate_numerator" TEXT,
    "no_pay_rate_denominator" TEXT,
    "termination_date" TEXT,
    "reinstatement_date" TEXT,
    PRIMARY KEY ("writing_number_id"),
    UNIQUE ("company_code", "writing_number"),
    FOREIGN KEY ("company_code") REFERENCES "Company" ("company_code") ON DELETE RESTRICT,
    FOREIGN KEY ("associate_id") REFERENCES "Associate" ("associate_id") ON DELETE RESTRICT,
    FOREIGN KEY ("dba_id") REFERENCES "AssociateDBA" ("dba_id") ON DELETE RESTRICT,
    CONSTRAINT "ck_writing_number_id_id" CHECK ((length("writing_number_id") > 0 AND instr("writing_number_id", char(0)) = 0)),
    CONSTRAINT "ck_associate_id_id" CHECK ((length("associate_id") > 0 AND instr("associate_id", char(0)) = 0)),
    CONSTRAINT "ck_dba_id_id" CHECK ("dba_id" IS NULL OR (length("dba_id") > 0 AND instr("dba_id", char(0)) = 0)),
    CONSTRAINT "ck_issued_on_date" CHECK ((date("issued_on", '+0 days') IS "issued_on")),
    CONSTRAINT "ck_vested_flag_boolean" CHECK ("vested_flag" IS NULL OR ("vested_flag" IN (0, 1))),
    CONSTRAINT "ck_no_pay_rate_numerator_decimal" CHECK ("no_pay_rate_numerator" IS NULL OR (instr("no_pay_rate_numerator", char(0)) = 0 AND (CASE WHEN substr("no_pay_rate_numerator", 1, 1) = '-' THEN substr("no_pay_rate_numerator", 2) ELSE "no_pay_rate_numerator" END) GLOB '[0-9]*' AND (CASE WHEN substr("no_pay_rate_numerator", 1, 1) = '-' THEN substr("no_pay_rate_numerator", 2) ELSE "no_pay_rate_numerator" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("no_pay_rate_numerator", 1, 1) = '-' THEN substr("no_pay_rate_numerator", 2) ELSE "no_pay_rate_numerator" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("no_pay_rate_numerator", 1, 1) = '-' THEN substr("no_pay_rate_numerator", 2) ELSE "no_pay_rate_numerator" END)) - length(replace((CASE WHEN substr("no_pay_rate_numerator", 1, 1) = '-' THEN substr("no_pay_rate_numerator", 2) ELSE "no_pay_rate_numerator" END), '.', '')) <= 1)),
    CONSTRAINT "ck_no_pay_rate_denominator_decimal" CHECK ("no_pay_rate_denominator" IS NULL OR (instr("no_pay_rate_denominator", char(0)) = 0 AND (CASE WHEN substr("no_pay_rate_denominator", 1, 1) = '-' THEN substr("no_pay_rate_denominator", 2) ELSE "no_pay_rate_denominator" END) GLOB '[0-9]*' AND (CASE WHEN substr("no_pay_rate_denominator", 1, 1) = '-' THEN substr("no_pay_rate_denominator", 2) ELSE "no_pay_rate_denominator" END) NOT GLOB '*[^0-9.]*' AND substr((CASE WHEN substr("no_pay_rate_denominator", 1, 1) = '-' THEN substr("no_pay_rate_denominator", 2) ELSE "no_pay_rate_denominator" END), -1, 1) GLOB '[0-9]' AND length((CASE WHEN substr("no_pay_rate_denominator", 1, 1) = '-' THEN substr("no_pay_rate_denominator", 2) ELSE "no_pay_rate_denominator" END)) - length(replace((CASE WHEN substr("no_pay_rate_denominator", 1, 1) = '-' THEN substr("no_pay_rate_denominator", 2) ELSE "no_pay_rate_denominator" END), '.', '')) <= 1)),
    CONSTRAINT "ck_termination_date_date" CHECK ("termination_date" IS NULL OR (date("termination_date", '+0 days') IS "termination_date")),
    CONSTRAINT "ck_reinstatement_date_date" CHECK ("reinstatement_date" IS NULL OR (date("reinstatement_date", '+0 days') IS "reinstatement_date"))
) STRICT;

CREATE INDEX "ix_AccountAdmin_admin_id" ON "AccountAdmin" ("admin_id");

CREATE INDEX "ix_AccountAdmin_line_of_business" ON "AccountAdmin" ("line_of_business");

CREATE INDEX "ix_AccountAdmin_role_id" ON "AccountAdmin" ("role_id");

CREATE INDEX "ix_AccountAlias_account_id" ON "AccountAlias" ("account_id");

CREATE INDEX "ix_AccountAssociate_manager_contract_id" ON "AccountAssociate" ("manager_contract_id");

CREATE INDEX "ix_AccountAssociate_role_id" ON "AccountAssociate" ("role_id");

CREATE INDEX "ix_AccountBilling_billing_account_id" ON "AccountBilling" ("billing_account_id");

CREATE INDEX "ix_AccountBilling_line_of_business" ON "AccountBilling" ("line_of_business");

CREATE INDEX "ix_AccountEligibility_account_id" ON "AccountEligibility" ("account_id");

CREATE INDEX "ix_AccountMember_customer_id" ON "AccountMember" ("customer_id");

CREATE INDEX "ix_AccountProduct_line_of_business" ON "AccountProduct" ("line_of_business");

CREATE INDEX "ix_AccountRelation_master_account_id" ON "AccountRelation" ("master_account_id");

CREATE INDEX "ix_AgencyDefinition_agency_id" ON "AgencyDefinition" ("agency_id");

CREATE INDEX "ix_AssociateContest_associate_id" ON "AssociateContest" ("associate_id");

CREATE INDEX "ix_AssociateDBA_associate_id" ON "AssociateDBA" ("associate_id");

CREATE INDEX "ix_AssociateGeography_org_unit_id" ON "AssociateGeography" ("org_unit_id");

CREATE INDEX "ix_AssociateMaterial_material_id" ON "AssociateMaterial" ("material_id");

CREATE INDEX "ix_AssociatePhone_associate_id" ON "AssociatePhone" ("associate_id");

CREATE INDEX "ix_AssociatePhone_phone_type" ON "AssociatePhone" ("phone_type");

CREATE INDEX "ix_AssociateRelation_related_associate_id" ON "AssociateRelation" ("related_associate_id");

CREATE INDEX "ix_AssociateService_assignment_id" ON "AssociateService" ("assignment_id");

CREATE INDEX "ix_BenefitParty_customer_id" ON "BenefitParty" ("customer_id");

CREATE INDEX "ix_BillingAccount_geo_code" ON "BillingAccount" ("geo_code");

CREATE INDEX "ix_BillingAccount_org_unit_id" ON "BillingAccount" ("org_unit_id");

CREATE INDEX "ix_BillingAdmin_admin_id" ON "BillingAdmin" ("admin_id");

CREATE INDEX "ix_BillingAdmin_billing_account_id" ON "BillingAdmin" ("billing_account_id");

CREATE INDEX "ix_BillingEligibility_billing_account_id" ON "BillingEligibility" ("billing_account_id");

CREATE INDEX "ix_BillingRemittance_billing_account_id" ON "BillingRemittance" ("billing_account_id");

CREATE INDEX "ix_ClaimEvent_coverage_claim_id" ON "ClaimEvent" ("coverage_claim_id");

CREATE INDEX "ix_ClaimEvent_institution_id" ON "ClaimEvent" ("institution_id");

CREATE INDEX "ix_ClaimImage_claim_id" ON "ClaimImage" ("claim_id");

CREATE INDEX "ix_ClaimNote_claim_id" ON "ClaimNote" ("claim_id");

CREATE INDEX "ix_ClaimNote_contract_id" ON "ClaimNote" ("contract_id");

CREATE INDEX "ix_ClaimNote_coverage_claim_id" ON "ClaimNote" ("coverage_claim_id");

CREATE INDEX "ix_ClaimParticipant_claim_id" ON "ClaimParticipant" ("claim_id");

CREATE INDEX "ix_ClaimParticipant_claimant_id" ON "ClaimParticipant" ("claimant_id");

CREATE INDEX "ix_ClaimParticipant_contract_id" ON "ClaimParticipant" ("contract_id");

CREATE INDEX "ix_ClaimParticipant_coverage_claim_id" ON "ClaimParticipant" ("coverage_claim_id");

CREATE INDEX "ix_ClaimParticipant_covered_customer_id" ON "ClaimParticipant" ("covered_customer_id");

CREATE INDEX "ix_ClaimantImage_participant_id" ON "ClaimantImage" ("participant_id");

CREATE INDEX "ix_CommissionBeneficiary_customer_id" ON "CommissionBeneficiary" ("customer_id");

CREATE INDEX "ix_ContestCriterion_contest_id" ON "ContestCriterion" ("contest_id");

CREATE INDEX "ix_ContestScope_org_unit_id" ON "ContestScope" ("org_unit_id");

CREATE INDEX "ix_ContractBenefit_contract_id" ON "ContractBenefit" ("contract_id");

CREATE INDEX "ix_ContractBenefit_rider_id" ON "ContractBenefit" ("rider_id");

CREATE INDEX "ix_ContractParty_customer_id" ON "ContractParty" ("customer_id");

CREATE INDEX "ix_ContractParty_role_id" ON "ContractParty" ("role_id");

CREATE INDEX "ix_ContractPremium_benefit_id" ON "ContractPremium" ("benefit_id");

CREATE INDEX "ix_ContractPremium_geography_assignment_id" ON "ContractPremium" ("geography_assignment_id");

CREATE INDEX "ix_ContractPremium_sale_state_code" ON "ContractPremium" ("sale_state_code");

CREATE INDEX "ix_ContractPremium_selling_contract_id" ON "ContractPremium" ("selling_contract_id");

CREATE INDEX "ix_ContractUnderwriting_contract_id" ON "ContractUnderwriting" ("contract_id");

CREATE INDEX "ix_Contract_account_id" ON "Contract" ("account_id");

CREATE INDEX "ix_Contract_individual_company_code" ON "Contract" ("individual_company_code");

CREATE INDEX "ix_Contract_origin_membership_id" ON "Contract" ("origin_membership_id");

CREATE INDEX "ix_Contract_plan_id" ON "Contract" ("plan_id");

CREATE INDEX "ix_CoverageClaim_benefit_id" ON "CoverageClaim" ("benefit_id");

CREATE INDEX "ix_CustomerAddress_customer_id" ON "CustomerAddress" ("customer_id");

CREATE INDEX "ix_CustomerAlias_customer_id" ON "CustomerAlias" ("customer_id");

CREATE INDEX "ix_CustomerImage_customer_id" ON "CustomerImage" ("customer_id");

CREATE INDEX "ix_CustomerRelation_related_customer_id" ON "CustomerRelation" ("related_customer_id");

CREATE INDEX "ix_GovernmentAgency_state_code" ON "GovernmentAgency" ("state_code");

CREATE INDEX "ix_InvoiceActivity_detail_id" ON "InvoiceActivity" ("detail_id");

CREATE INDEX "ix_InvoiceDetail_contract_id" ON "InvoiceDetail" ("contract_id");

CREATE INDEX "ix_InvoiceDetail_premium_id" ON "InvoiceDetail" ("premium_id");

CREATE INDEX "ix_InvoiceGrouping_billing_allocation_id" ON "InvoiceGrouping" ("billing_allocation_id");

CREATE INDEX "ix_Invoice_customer_id" ON "Invoice" ("customer_id");

CREATE INDEX "ix_LegacyPolicyAccount_account_id" ON "LegacyPolicyAccount" ("account_id");

CREATE INDEX "ix_LicenseWritingNumber_writing_number_id" ON "LicenseWritingNumber" ("writing_number_id");

CREATE INDEX "ix_License_associate_id" ON "License" ("associate_id");

CREATE INDEX "ix_License_line_of_business" ON "License" ("line_of_business");

CREATE INDEX "ix_License_state_code" ON "License" ("state_code");

CREATE INDEX "ix_ManagerContract_level" ON "ManagerContract" ("level");

CREATE INDEX "ix_ManagerContract_org_unit_id" ON "ManagerContract" ("org_unit_id");

CREATE INDEX "ix_ManagerContract_parent_contract_id" ON "ManagerContract" ("parent_contract_id");

CREATE INDEX "ix_ManagerContract_role_id" ON "ManagerContract" ("role_id");

CREATE INDEX "ix_OrgPosition_associate_id" ON "OrgPosition" ("associate_id");

CREATE INDEX "ix_OrgPosition_employee_id" ON "OrgPosition" ("employee_id");

CREATE INDEX "ix_OrgPosition_level" ON "OrgPosition" ("level");

CREATE INDEX "ix_OrgPosition_org_unit_id" ON "OrgPosition" ("org_unit_id");

CREATE INDEX "ix_OrgPosition_role_id" ON "OrgPosition" ("role_id");

CREATE INDEX "ix_OrgUnit_parent_unit_id" ON "OrgUnit" ("parent_unit_id");

CREATE INDEX "ix_OrgUnit_state_code" ON "OrgUnit" ("state_code");

CREATE INDEX "ix_PayAdvance_associate_id" ON "PayAdvance" ("associate_id");

CREATE INDEX "ix_PlanAgency_agency_id" ON "PlanAgency" ("agency_id");

CREATE INDEX "ix_PolicyEvent_contract_id" ON "PolicyEvent" ("contract_id");

CREATE INDEX "ix_PositionAssistant_position_id" ON "PositionAssistant" ("position_id");

CREATE INDEX "ix_PremiumCommission_manager_contract_id" ON "PremiumCommission" ("manager_contract_id");

CREATE INDEX "ix_PremiumCommission_premium_id" ON "PremiumCommission" ("premium_id");

CREATE INDEX "ix_ProductGuideline_rider_id" ON "ProductGuideline" ("rider_id");

CREATE INDEX "ix_ProductGuideline_series_id" ON "ProductGuideline" ("series_id");

CREATE INDEX "ix_ProductionCredit_org_unit_id" ON "ProductionCredit" ("org_unit_id");

CREATE INDEX "ix_ProductionCredit_position_id" ON "ProductionCredit" ("position_id");

CREATE INDEX "ix_ProductionCredit_premium_id" ON "ProductionCredit" ("premium_id");

CREATE INDEX "ix_ProspectItem_prospect_id" ON "ProspectItem" ("prospect_id");

CREATE INDEX "ix_Prospect_account_id" ON "Prospect" ("account_id");

CREATE INDEX "ix_Prospect_associate_id" ON "Prospect" ("associate_id");

CREATE INDEX "ix_RegionPostalArea_postal_area_id" ON "RegionPostalArea" ("postal_area_id");

CREATE INDEX "ix_Remittance_contract_id" ON "Remittance" ("contract_id");

CREATE INDEX "ix_Remittance_institution_id" ON "Remittance" ("institution_id");

CREATE INDEX "ix_Remittance_payer_id" ON "Remittance" ("payer_id");

CREATE INDEX "ix_SeriesRateRule_series_id" ON "SeriesRateRule" ("series_id");

CREATE INDEX "ix_UnderwritingImage_underwriting_id" ON "UnderwritingImage" ("underwriting_id");

CREATE INDEX "ix_WritingNumber_associate_id" ON "WritingNumber" ("associate_id");

CREATE INDEX "ix_WritingNumber_dba_id" ON "WritingNumber" ("dba_id");

CREATE INDEX lake_document_by_measure
    ON LakeDocumentMeasure(measure_id, document_id);

CREATE INDEX lake_observation_by_county_measure
    ON LakeObservation(county_fips, measure_id, source_object_id);

CREATE INDEX p3_invoice_open_due
 ON Invoice(billing_account_id, due_on, invoice_id) WHERE paid_on IS NULL;

CREATE INDEX p3_membership_open_customer
 ON AccountMember(customer_id, account_id, valid_from, membership_id) WHERE valid_to IS NULL;

CREATE INDEX p3_observation_measure_rank
 ON LakeObservation(measure_id, prevalence_pct DESC, county_fips, source_object_id,
                    lower_ci_pct, upper_ci_pct);
