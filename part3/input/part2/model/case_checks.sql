-- Read-only representability checks against the synthetic fixture.
-- A/S/P/C labels trace the Part I report's coverage of slides 6–9.
-- These checks exercise equivalent scenarios, not oracles for every mutation
-- or for the exact names and all hierarchy levels in the original slide examples.
WITH RECURSIVE
requested_classes(employee_class) AS (VALUES ('SALARIED'), ('HOURLY'), ('OTHER')),
route_choice AS (
    SELECT req.employee_class AS requested_class, r.employee_class AS selected_class,
           r.billing_account_id,
           row_number() OVER (
               PARTITION BY req.employee_class
               ORDER BY (r.employee_class = req.employee_class) DESC
           ) AS precedence
    FROM requested_classes AS req
    JOIN "AccountBilling" AS r
      ON r.employee_class IN (req.employee_class, 'ALL')
    WHERE r.account_id = 'ACC_ALPHA_W'
      AND r.line_of_business = 'AH' AND r.relationship_type = 'PREMIUM'
      AND r.valid_from <= '2024-05-01'
      AND (r.valid_to IS NULL OR '2024-05-01' < r.valid_to)
),
manager_path(leaf_id, node_id, parent_id) AS (
    SELECT manager_contract_id, manager_contract_id, parent_contract_id
    FROM "ManagerContract"
    WHERE manager_contract_id IN ('MC_B', 'MC_B_SIDE')
    UNION
    SELECT p.leaf_id, m.manager_contract_id, m.parent_contract_id
    FROM manager_path AS p
    JOIN "ManagerContract" AS m ON p.parent_id = m.manager_contract_id
),
cases(case_id, passed) AS (
    SELECT 'A01', COUNT(DISTINCT line_of_business) = 3 AND COUNT(DISTINCT billing_account_id) = 3
      FROM "AccountBilling" WHERE account_id = 'ACC_ALPHA_W' AND employee_class = 'ALL'
    UNION ALL
    SELECT 'A02', COUNT(*) = 3 AND SUM(billing_account_id = 'BILL_CORE') = 3
           AND SUM(requested_class = selected_class) = 2
           AND SUM(requested_class = 'OTHER' AND selected_class = 'ALL') = 1
      FROM route_choice WHERE precedence = 1
    UNION ALL
    SELECT 'A03', COUNT(DISTINCT account_id) = 3 AND COUNT(*) = 5
      FROM "AccountBilling" WHERE billing_account_id = 'BILL_CORE'
    UNION ALL
    SELECT 'A04', COUNT(DISTINCT member_account_id) = 2
      FROM "AccountRelation" WHERE master_account_id = 'ACC_MASTER' AND relation_type = 'MEMBER_OF'
    UNION ALL
    SELECT 'A05', COUNT(DISTINCT master_account_id) = 2
      FROM "AccountRelation" WHERE member_account_id = 'ACC_ALPHA_W'
        AND relation_type IN ('GROUPMASTER_MASTER','FLEX_MASTER') AND valid_to IS NULL
    UNION ALL
    SELECT 'A06', COUNT(DISTINCT line_of_business) = 3
      FROM "AccountAdmin" WHERE account_id = 'ACC_ALPHA_W'
    UNION ALL
    SELECT 'A07', COUNT(DISTINCT account_id) = 2
      FROM "AccountAdmin" WHERE admin_id = 'ADMIN_DEMO' AND line_of_business = 'FSA'
    UNION ALL
    SELECT 'A08', COUNT(DISTINCT customer_id) = 2
      FROM "AccountMember" WHERE account_id = 'ACC_ALPHA_W'
    UNION ALL
    SELECT 'A09', EXISTS (
      SELECT 1 FROM "Contract" AS c
      JOIN "AccountMember" AS origin ON c.origin_membership_id = origin.membership_id
      JOIN "AccountMember" AS next ON next.customer_id = origin.customer_id
       AND next.account_id <> origin.account_id
      WHERE c.contract_id = 'POL_KEITH' AND c.account_id = origin.account_id
        AND origin.valid_to = '2023-04-01' AND next.valid_from = '2023-01-01'
        AND next.valid_to IS NULL
    )
    UNION ALL
    SELECT 'A10', COUNT(DISTINCT account_id) = 2
      FROM "AccountMember" WHERE customer_id = 'CUS_WORKER' AND valid_from <= '2023-02-01'
        AND (valid_to IS NULL OR '2023-02-01' < valid_to)
    UNION ALL
    SELECT 'A11', EXISTS (
      SELECT 1 FROM "AccountMember" AS initial
      JOIN "AccountMember" AS later ON later.account_id = initial.account_id
       AND later.customer_id = initial.customer_id AND later.membership_id <> initial.membership_id
      JOIN "Contract" AS c ON c.origin_membership_id = initial.membership_id
      JOIN "LegacyPolicyAccount" AS old ON old.contract_id = c.contract_id AND old.account_id = initial.account_id
      WHERE c.contract_id = 'POL_KEITH' AND later.valid_from >= initial.valid_to
        AND date(initial.valid_to, '+13 months') <= '2024-05-15'
    )
    UNION ALL
    SELECT 'A12', COUNT(DISTINCT source_system) = 3
      FROM "AccountAlias" WHERE account_id = 'ACC_ALPHA_W'
    UNION ALL
    SELECT 'A13', COUNT(DISTINCT source_record_id) = 2 AND COUNT(DISTINCT original_record) = 1
      FROM "AccountAlias" WHERE account_id = 'ACC_ALPHA_W' AND source_system = 'LegacyWest'
    UNION ALL
    SELECT 'A14', EXISTS (
      SELECT 1 FROM "Account" AS a
      JOIN "Account" AS b ON a.company_code < b.company_code
       AND a.account_name = b.account_name AND a.account_name2 = b.account_name2
       AND a.address1 = b.address1 AND a.address2 = b.address2
       AND a.city = b.city AND a.state = b.state AND a.postal_code = b.postal_code
      WHERE a.account_name = 'ALPHA EMPLOYER'
    )
    UNION ALL
    SELECT 'S01', COUNT(DISTINCT account_id) = 2
      FROM "AccountAssociate" WHERE manager_contract_id = 'MC_A'
    UNION ALL
    SELECT 'S02', COUNT(DISTINCT role_id) = 4
      FROM "AccountAssociate" WHERE account_id = 'ACC_ALPHA_W' AND valid_to IS NULL
    UNION ALL
    SELECT 'S03', COUNT(DISTINCT w.writing_number_id) = 2 AND COUNT(DISTINCT l.state_code) = 2
      FROM "WritingNumber" AS w
      JOIN "LicenseWritingNumber" AS auth ON auth.writing_number_id = w.writing_number_id
      JOIN "License" AS l ON l.license_id = auth.license_id AND l.associate_id = w.associate_id
      WHERE w.associate_id = 'AS_B' AND l.line_of_business = 'AH'
    UNION ALL
    SELECT 'S04', COUNT(DISTINCT sit_code) = 2 AND SUM(sit_code = 'SitCode0') = 1
      FROM "ManagerContract" WHERE writing_number_id = 'WN_B'
    UNION ALL
    SELECT 'S05', EXISTS (
      SELECT 1 FROM "ContractPremium" AS p
      JOIN "ManagerContract" AS m ON m.manager_contract_id = p.selling_contract_id
      JOIN "LicenseWritingNumber" AS a ON a.writing_number_id = m.writing_number_id
      JOIN "License" AS l ON l.license_id = a.license_id AND l.state_code = p.sale_state_code
      JOIN "ContractBenefit" AS b ON b.benefit_id = p.benefit_id
      JOIN "Contract" AS c ON c.contract_id = b.contract_id
      JOIN "ProductPlan" AS plan ON plan.plan_id = c.plan_id
      JOIN "ProductSeries" AS ser ON ser.series_id = plan.series_id AND ser.line_of_business = l.line_of_business
      WHERE p.premium_id = 'PRE_Y2' AND p.sale_state_code = 'AL' AND m.sit_code = 'SitCodeA'
        AND a.valid_from <= p.app_signed_on AND (a.valid_to IS NULL OR p.app_signed_on < a.valid_to)
        AND l.issued_on <= p.app_signed_on AND p.app_signed_on < l.expires_on
        AND EXISTS (SELECT 1 FROM manager_path WHERE leaf_id = 'MC_B' AND node_id = 'MC_ROOT')
        AND EXISTS (SELECT 1 FROM manager_path WHERE leaf_id = 'MC_B_SIDE' AND node_id = 'MC_SIDE_ROOT')
        AND NOT EXISTS (SELECT 1 FROM manager_path WHERE leaf_id = 'MC_B_SIDE' AND node_id = 'MC_ROOT')
    )
    UNION ALL
    SELECT 'S06', COUNT(*) = 2 AND SUM(path.node_id IS NOT NULL) = 2
      FROM "PremiumCommission" AS comm
      JOIN "ContractPremium" AS p ON p.premium_id = comm.premium_id
      LEFT JOIN manager_path AS path ON path.leaf_id = p.selling_contract_id AND path.node_id = comm.manager_contract_id
      WHERE comm.premium_id = 'PRE_Y2'
    UNION ALL
    SELECT 'S07', COUNT(*) = 2
           AND SUM(unit.org_unit_id = geo.org_unit_id AND credit.position_id IS NULL) = 1
           AND SUM(unit.org_unit_id = district.parent_unit_id AND pos.org_unit_id = unit.org_unit_id) = 1
      FROM "ProductionCredit" AS credit
      JOIN "ContractPremium" AS p ON p.premium_id = credit.premium_id
      JOIN "AssociateGeography" AS geo ON geo.assignment_id = p.geography_assignment_id
      JOIN "OrgUnit" AS district ON district.org_unit_id = geo.org_unit_id
      JOIN "OrgUnit" AS unit ON unit.org_unit_id = credit.org_unit_id
      LEFT JOIN "OrgPosition" AS pos ON pos.position_id = credit.position_id
      WHERE credit.premium_id = 'PRE_Y2'
    UNION ALL
    SELECT 'S08', COUNT(DISTINCT related_associate_id) = 2
      FROM "AssociateRelation" WHERE associate_id = 'AS_A' AND relation_type = 'BROKER_FOR'
    UNION ALL
    SELECT 'S09', COUNT(DISTINCT relation_type) = 2
      FROM "AssociateRelation" WHERE associate_id = 'AS_A' AND related_associate_id = 'AS_B'
        AND relation_type IN ('BROKER_FOR','RECRUITED')
    UNION ALL
    SELECT 'P01', COUNT(DISTINCT b.benefit_id) = 3 AND COUNT(DISTINCT p.premium_id) = 4
           AND SUM(b.benefit_id = 'BEN_Y1') = 2
      FROM "ContractBenefit" AS b
      JOIN "ContractPremium" AS p ON p.benefit_id = b.benefit_id
      WHERE b.contract_id = 'POL_KEITH'
    UNION ALL
    SELECT 'P02', EXISTS (
      SELECT 1 FROM "ContractBenefit" AS b
      JOIN "ContractPremium" AS p ON p.benefit_id = b.benefit_id
      JOIN "BenefitParty" AS bp ON bp.benefit_id = b.benefit_id
      WHERE b.contract_id = 'POL_KEITH' AND bp.customer_id = 'CUS_WORKER'
        AND p.selling_contract_id = 'MC_A' AND p.app_signed_on = '2022-02-01'
    )
    UNION ALL
    SELECT 'P03', EXISTS (
      SELECT 1 FROM "ContractBenefit" AS b
      JOIN "ContractPremium" AS p ON p.benefit_id = b.benefit_id
      JOIN "BenefitParty" AS bp ON bp.benefit_id = b.benefit_id
      WHERE b.contract_id = 'POL_KEITH' AND bp.customer_id = 'CUS_SPOUSE'
        AND p.selling_contract_id = 'MC_B_SIDE' AND p.app_signed_on = '2023-02-01'
    )
    UNION ALL
    SELECT 'P04', COUNT(DISTINCT bp.customer_id) = 2
      FROM "ContractBenefit" AS b
      JOIN "ContractPremium" AS p ON p.benefit_id = b.benefit_id
      JOIN "BenefitParty" AS bp ON bp.benefit_id = b.benefit_id
      WHERE b.contract_id = 'POL_KEITH' AND b.benefit_id = 'BEN_Y3'
        AND p.selling_contract_id = 'MC_C' AND p.app_signed_on = '2024-02-01'
        AND bp.customer_id IN ('CUS_TWIN_A','CUS_TWIN_B')
    UNION ALL
    SELECT 'C01', COUNT(*) = 4 AND SUM(customer_type = 'TRUST' AND date_of_birth IS NULL) = 1
      FROM "Customer" WHERE customer_id IN ('CUS_OWNER','CUS_SON','CUS_FAMILY','CUS_TRUST')
    UNION ALL
    SELECT 'C02', COUNT(*) = 3
      FROM "ContractParty" AS p JOIN "RoleType" AS r ON r.role_id = p.role_id
      WHERE (p.contract_id = 'POL_WARBUCKS' AND p.customer_id = 'CUS_OWNER' AND r.role_code = 'OWNER')
         OR (p.contract_id = 'POL_WARBUCKS' AND p.customer_id = 'CUS_TRUST' AND r.role_code = 'PAYER')
         OR (p.contract_id = 'POL_LIFE' AND p.customer_id = 'CUS_OWNER' AND r.role_code = 'OWNER')
    UNION ALL
    SELECT 'C03', COUNT(*) = 3 AND SUM(bp.benefit_id = 'BEN_H') = 2
           AND SUM(bp.benefit_id = 'BEN_D' AND bp.customer_id = 'CUS_SON') = 1
      FROM "BenefitParty" AS bp
      JOIN "ContractBenefit" AS b ON b.benefit_id = bp.benefit_id
      WHERE b.contract_id = 'POL_WARBUCKS' AND bp.party_role = 'COVERED_PARTY'
    UNION ALL
    SELECT 'C04', COUNT(DISTINCT bp.customer_id) = 2
      FROM "BenefitParty" AS bp
      JOIN "ContractBenefit" AS b ON b.benefit_id = bp.benefit_id
      WHERE b.contract_id = 'POL_ACCIDENT'
        AND bp.customer_id IN ('CUS_SON','CUS_FAMILY') AND bp.party_role = 'COVERED_PARTY'
    UNION ALL
    SELECT 'C05', EXISTS (
      SELECT 1 FROM "AccountMember" AS a
      JOIN "AccountMember" AS b ON b.customer_id = a.customer_id AND a.account_id <> b.account_id
      JOIN "AccountMember" AS c ON c.account_id = a.account_id AND c.customer_id <> a.customer_id
      WHERE a.membership_id = 'EMP_ALPHA2' AND a.valid_to IS NULL AND b.valid_to IS NULL AND c.valid_to IS NULL
    )
    UNION ALL
    SELECT 'C06', COUNT(*) = 3 AND SUM(associate_id = 'AS_A') = 2 AND SUM(customer_id = 'CUS_SON') = 2
      FROM "CommissionBeneficiary" WHERE associate_id IN ('AS_A','AS_B')
    UNION ALL
    SELECT 'X_CLAIM', EXISTS (
      SELECT 1 FROM "ClaimParticipant" AS cp
      JOIN "CoverageClaim" AS cc ON cc.coverage_claim_id = cp.coverage_claim_id AND cc.claim_id = cp.claim_id
      JOIN "Claim" AS c ON c.claim_id = cc.claim_id
      JOIN "ContractBenefit" AS b ON b.benefit_id = cc.benefit_id AND b.contract_id = cp.contract_id
      JOIN "BenefitParty" AS bp ON bp.benefit_id = b.benefit_id AND bp.customer_id = cp.covered_customer_id
      WHERE cp.claim_id = 'CLAIM_DEMO' AND cp.claimant_id <> cp.covered_customer_id
        AND bp.party_role = 'COVERED_PARTY' AND bp.valid_from <= c.claim_date
        AND (bp.valid_to IS NULL OR c.claim_date < bp.valid_to)
    )
    UNION ALL
    SELECT 'X_PAYMENT', EXISTS (
      SELECT 1 FROM "InvoiceGrouping" AS g
      JOIN "Invoice" AS i ON i.invoice_id = g.invoice_id
      JOIN "BillingRemittance" AS a ON a.allocation_id = g.billing_allocation_id AND a.billing_account_id = i.billing_account_id
      JOIN "Remittance" AS r ON r.remittance_id = a.remittance_id AND r.payer_id = i.customer_id
      JOIN "InvoiceDetail" AS d ON d.invoice_id = i.invoice_id AND d.contract_id = r.contract_id
      JOIN "ContractParty" AS p ON p.contract_id = r.contract_id AND p.customer_id = r.payer_id
      JOIN "RoleType" AS rt ON rt.role_id = p.role_id AND rt.role_code = 'PAYER'
      WHERE i.invoice_id = 'INV_H' AND r.amount = a.allocated_amount
        AND a.allocated_amount = g.applied_amount AND g.applied_amount = d.subtotal
    )
    UNION ALL
    SELECT 'X_ACCOUNT_SNAPSHOT', COUNT(DISTINCT s.observed_at) = 2 AND COUNT(DISTINCT s.annualized_premuim) = 2
      FROM "AccountReportingSnapshot" AS s JOIN "Account" AS a ON a.account_id = s.account_id
      WHERE a.account_id = 'ACC_ALPHA_W' AND s.source_system = 'LegacyWest'
    UNION ALL
    SELECT 'X_CONTRACT_SNAPSHOT', EXISTS (
      SELECT 1 FROM "ContractBillingSnapshot" AS s JOIN "Contract" AS c ON c.contract_id = s.contract_id
      WHERE c.contract_id = 'POL_WARBUCKS' AND s.snapshot_billing_method = 'DIRECT'
        AND s.modal_premium = '64.00'
    )
)
SELECT case_id, passed FROM cases ORDER BY case_id;
