-- Evaluate these Part I cross-row rules against a committed database snapshot.
-- Results are diagnostic; they do not abort INSERT or UPDATE.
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
