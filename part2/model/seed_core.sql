-- Synthetic operational demonstration for the Part I insurance blueprint.
-- All identifiers, policyholders, sales, and transactions in this seed are fictional.
-- Cross-referenced data-lake anchors: State CA/NY/AL; ProductPlan PLAN_AH/PLAN_LIFE.
-- Term dates are half-open; every inherited policy keeps its original membership.
PRAGMA foreign_keys = ON;
BEGIN IMMEDIATE;

INSERT INTO "Company" (company_code, company_name) VALUES
    ('CO_W','Example West Insurer'), ('CO_E','Example East Insurer');
INSERT INTO "State" (state_code, state_name) VALUES
    ('CA','California'), ('NY','New York'), ('AL','Alabama');
INSERT INTO "Product" (line_of_business, description) VALUES
    ('AH','Accident and health'), ('LIFE','Life'), ('FSA','Flexible spending account');
INSERT INTO "ProductSeries" (series_id, line_of_business, series_name, description) VALUES
    ('SER_AH','AH','Group Health','Illustrative health catalog'),
    ('SER_LIFE','LIFE','Life','Illustrative life catalog');
INSERT INTO "ProductPlan" (plan_id, series_id, plan_name, plan_code, description) VALUES
    ('PLAN_AH','SER_AH','Example Health','DEMO_AH','Synthetic health plan'),
    ('PLAN_LIFE','SER_LIFE','Example Life','DEMO_LIFE','Synthetic life plan'),
    ('PLAN_ACCIDENT','SER_AH','Example Accident','DEMO_ACC','Synthetic accident plan');
INSERT INTO "ProductRider" (rider_id, plan_id, rider_name, description) VALUES
    ('R_DEP','PLAN_AH','Dependent coverage','Health plan dependent option'),
    ('R_SPEC','PLAN_AH','Specified disease coverage','Health plan additional benefit');
INSERT INTO "RoleType" (role_id, domain, role_code, description) VALUES
    ('ROLE_ADMIN','ACCOUNT_ADMIN','ADMIN','Business-line administrator'),
    ('ROLE_ORIGINAL','ACCOUNT_ASSOCIATE','ORIGINAL_SERVICE','Original service'),
    ('ROLE_CURRENT','ACCOUNT_ASSOCIATE','CURRENT_SERVICE','Current service'),
    ('ROLE_ASSIST','ACCOUNT_ASSOCIATE','ASSISTANT','Assistant'),
    ('ROLE_BROKER','ACCOUNT_ASSOCIATE','BROKER','Broker'),
    ('ROLE_OWNER','CONTRACT_PARTY','OWNER','Policy owner'),
    ('ROLE_PAYER','CONTRACT_PARTY','PAYER','Policy payer'),
    ('ROLE_REG_COORD','REGION','COORDINATOR','Regional production coordinator');

-- Slide 6: distinct company-qualified accounts, routing, scoped administration,
-- overlapping episodes at different employers, re-entry, and source aliases.
INSERT INTO "Account" (account_id,company_code,account_name,account_name2,address1,address2,city,state,postal_code,status,established_on) VALUES
    ('ACC_ALPHA_W','CO_W','ALPHA EMPLOYER','','1 EXAMPLE WAY','','EXAMPLE CITY','CA','90000','ACTIVE','2019-01-01'),
    ('ACC_ALPHA_E','CO_E','ALPHA EMPLOYER','','1 EXAMPLE WAY','','EXAMPLE CITY','CA','90000','ACTIVE','2019-01-01'),
    ('ACC_BETA','CO_W','BETA EMPLOYER','','2 EXAMPLE WAY','','EXAMPLE CITY','CA','90000','ACTIVE','2019-01-01'),
    ('ACC_GAMMA','CO_W','GAMMA EMPLOYER','','3 EXAMPLE WAY','','EXAMPLE CITY','CA','90000','ACTIVE','2019-01-01'),
    ('ACC_MASTER','CO_W','MASTER GROUP','','4 EXAMPLE WAY','','EXAMPLE CITY','CA','90000','ACTIVE','2019-01-01'),
    ('ACC_FLEX','CO_W','FLEX SPONSOR','','5 EXAMPLE WAY','','EXAMPLE CITY','CA','90000','ACTIVE','2019-01-01');
INSERT INTO "BillingAccount" (billing_account_id,billing_name,address1,address2,city,state,postal_code,status) VALUES
    ('BILL_CORE','SHARED BILLING','1 EXAMPLE LOCKBOX','','EXAMPLE CITY','CA','90000','ACTIVE'),
    ('BILL_LIFE','LIFE BILLING','2 EXAMPLE LOCKBOX','','EXAMPLE CITY','CA','90000','ACTIVE'),
    ('BILL_FSA','FSA BILLING','3 EXAMPLE LOCKBOX','','EXAMPLE CITY','CA','90000','ACTIVE');
INSERT INTO "AccountBilling" (routing_id,account_id,billing_account_id,line_of_business,employee_class,relationship_type,billing_frequency,valid_from) VALUES
    ('RT_AH_ALL','ACC_ALPHA_W','BILL_CORE','AH','ALL','PREMIUM','MONTHLY','2020-01-01'),
    ('RT_AH_SAL','ACC_ALPHA_W','BILL_CORE','AH','SALARIED','PREMIUM','MONTHLY','2020-01-01'),
    ('RT_AH_HR','ACC_ALPHA_W','BILL_CORE','AH','HOURLY','PREMIUM','MONTHLY','2020-01-01'),
    ('RT_LIFE_ALL','ACC_ALPHA_W','BILL_LIFE','LIFE','ALL','PREMIUM','MONTHLY','2020-01-01'),
    ('RT_FSA_ALL','ACC_ALPHA_W','BILL_FSA','FSA','ALL','PREMIUM','MONTHLY','2020-01-01'),
    ('RT_BETA','ACC_BETA','BILL_CORE','AH','ALL','PREMIUM','MONTHLY','2020-01-01'),
    ('RT_GAMMA','ACC_GAMMA','BILL_CORE','AH','ALL','PREMIUM','MONTHLY','2020-01-01');
INSERT INTO "AccountRelation" (relation_id,member_account_id,master_account_id,relation_type,valid_from) VALUES
    ('REL_ALPHA','ACC_ALPHA_W','ACC_MASTER','MEMBER_OF','2020-01-01'),
    ('REL_BETA','ACC_BETA','ACC_MASTER','MEMBER_OF','2020-01-01'),
    ('REL_GROUP','ACC_ALPHA_W','ACC_MASTER','GROUPMASTER_MASTER','2020-01-01'),
    ('REL_FLEX','ACC_ALPHA_W','ACC_FLEX','FLEX_MASTER','2020-01-01');
INSERT INTO "Administrator" (admin_id, full_name) VALUES ('ADMIN_DEMO','Synthetic Plan Administrator');
INSERT INTO "AccountAdmin" (assignment_id,account_id,admin_id,role_id,line_of_business,valid_from) VALUES
    ('ADM_AH','ACC_ALPHA_W','ADMIN_DEMO','ROLE_ADMIN','AH','2020-01-01'),
    ('ADM_LIFE','ACC_ALPHA_W','ADMIN_DEMO','ROLE_ADMIN','LIFE','2020-01-01'),
    ('ADM_FSA','ACC_ALPHA_W','ADMIN_DEMO','ROLE_ADMIN','FSA','2020-01-01'),
    ('ADM_BETA','ACC_BETA','ADMIN_DEMO','ROLE_ADMIN','FSA','2020-01-01');
INSERT INTO "AccountAlias" (alias_id,account_id,source_system,source_record_id,source_version,original_record,ingested_at) VALUES
    ('AL_W1','ACC_ALPHA_W','LegacyWest','W-002','1','{"raw_name":"ALPHA"}','2024-01-01T00:00:00Z'),
    ('AL_W2','ACC_ALPHA_W','LegacyWest','W-077','1','{"raw_name":"ALPHA"}','2024-01-01T00:00:00Z'),
    ('AL_E','ACC_ALPHA_W','LegacyEast','E-016','1','{"raw_name":"Alpha"}','2024-01-01T00:00:00Z'),
    ('AL_F','ACC_ALPHA_W','LegacyFlex','F-009','1','{"raw_name":"Alpha Benefits"}','2024-01-01T00:00:00Z');
INSERT INTO "Customer" (customer_id,customer_type,display_name) VALUES
    ('CUS_WORKER','PERSON','Synthetic Worker'),
    ('CUS_SPOUSE','PERSON','Synthetic Spouse'),
    ('CUS_TWIN_A','PERSON','Synthetic Child A'), ('CUS_TWIN_B','PERSON','Synthetic Child B'),
    ('CUS_OWNER','PERSON','Synthetic Owner'), ('CUS_TRUST','TRUST','Synthetic Family Trust'),
    ('CUS_SON','PERSON','Synthetic Son'), ('CUS_FAMILY','PERSON','Synthetic Family Member');
INSERT INTO "CustomerRelation" (relation_id,customer_id,related_customer_id,relation_type,valid_from) VALUES
    ('CREL_SON','CUS_OWNER','CUS_SON','parent_of','2021-01-01'),
    ('CREL_TRUST','CUS_TRUST','CUS_OWNER','trust_for','2021-01-01');
INSERT INTO "AccountMember" (membership_id,account_id,customer_id,valid_from,valid_to) VALUES
    ('EMP_ALPHA1','ACC_ALPHA_W','CUS_WORKER','2021-01-01','2023-04-01'),
    ('EMP_BETA','ACC_BETA','CUS_WORKER','2023-01-01',NULL),
    ('EMP_ALPHA2','ACC_ALPHA_W','CUS_WORKER','2024-01-01',NULL),
    ('EMP_SPOUSE','ACC_ALPHA_W','CUS_SPOUSE','2022-01-01',NULL);

-- Slide 7: formal and side-deal manager chains, scoped licensing, plus a
-- separate geography chain for production attribution.
INSERT INTO "Level" (level, level_name, abbreviation) VALUES
    ('EXEC','Executive','E'), ('SELLER','Seller','S');
INSERT INTO "OrgUnit" (org_unit_id, unit_type, unit_name, parent_unit_id, state_code, valid_from) VALUES
    ('ORG_T','TERRITORY','Synthetic Territory',NULL,NULL,'2020-01-01'),
    ('ORG_CA_S','STATE_OPERATION','Synthetic California Operation','ORG_T','CA','2020-01-01'),
    ('ORG_CA_V','STATE_DIVISION','Synthetic California Division','ORG_CA_S','CA','2020-01-01'),
    ('ORG_CA_R','REGION','Synthetic California Region','ORG_CA_V',NULL,'2020-01-01'),
    ('ORG_CA_D','DISTRICT','Synthetic California District','ORG_CA_R',NULL,'2020-01-01'),
    ('ORG_AL_S','STATE_OPERATION','Synthetic Alabama Operation','ORG_T','AL','2020-01-01'),
    ('ORG_AL_V','STATE_DIVISION','Synthetic Alabama Division','ORG_AL_S','AL','2020-01-01'),
    ('ORG_AL_R','REGION','Synthetic Alabama Region','ORG_AL_V',NULL,'2020-01-01'),
    ('ORG_AL_D','DISTRICT','Synthetic Alabama District','ORG_AL_R',NULL,'2020-01-01');
INSERT INTO "Associate" (associate_id, full_name, tenure_date) VALUES
    ('AS_ROOT','Synthetic Formal Manager','2020-01-01'),
    ('AS_SIDE','Synthetic Side Manager','2020-01-01'),
    ('AS_A','Synthetic Seller A','2020-01-01'),
    ('AS_B','Synthetic Seller B','2020-01-01'),
    ('AS_C','Synthetic Seller C','2020-01-01');
INSERT INTO "WritingNumber" (writing_number_id,company_code,writing_number,associate_id,status,issued_on) VALUES
    ('WN_ROOT','CO_W','W-001','AS_ROOT','ACTIVE','2020-01-01'),
    ('WN_SIDE','CO_W','W-002','AS_SIDE','ACTIVE','2020-01-01'),
    ('WN_A','CO_W','W-003','AS_A','ACTIVE','2020-01-01'),
    ('WN_B','CO_W','W-004','AS_B','ACTIVE','2020-01-01'),
    ('WN_B_E','CO_E','W-004','AS_B','ACTIVE','2020-01-01'),
    ('WN_C','CO_W','W-005','AS_C','ACTIVE','2020-01-01');
INSERT INTO "GovernmentAgency" (agency_id,name,state_code) VALUES
    ('AG_CA','Synthetic CA Licensing Office','CA'), ('AG_AL','Synthetic AL Licensing Office','AL');
INSERT INTO "License" (license_id,associate_id,agency_id,state_code,line_of_business,license_number,issued_on,expires_on) VALUES
    ('LIC_A_CA','AS_A','AG_CA','CA','AH','DEMO-CA-A','2020-01-01','2030-01-01'),
    ('LIC_B_AL','AS_B','AG_AL','AL','AH','DEMO-AL-B','2020-01-01','2030-01-01'),
    ('LIC_B_CA','AS_B','AG_CA','CA','AH','DEMO-CA-B','2020-01-01','2030-01-01'),
    ('LIC_C_CA','AS_C','AG_CA','CA','AH','DEMO-CA-C','2020-01-01','2030-01-01');
INSERT INTO "LicenseWritingNumber" (authorization_id,license_id,writing_number_id,valid_from,valid_to) VALUES
    ('AUTH_A','LIC_A_CA','WN_A','2020-01-01','2030-01-01'),
    ('AUTH_B','LIC_B_AL','WN_B','2020-01-01','2030-01-01'),
    ('AUTH_B_E','LIC_B_CA','WN_B_E','2020-01-01','2030-01-01'),
    ('AUTH_C','LIC_C_CA','WN_C','2020-01-01','2030-01-01');
INSERT INTO "ManagerContract" (manager_contract_id,writing_number_id,sit_code,level,issue_date,parent_contract_id,org_unit_id,contract_type,valid_from) VALUES
    ('MC_ROOT','WN_ROOT','SitCode0','EXEC','2020-01-01',NULL,'ORG_T','ROOT','2020-01-01'),
    ('MC_SIDE_ROOT','WN_SIDE','SitCodeA','EXEC','2020-01-01',NULL,'ORG_T','ROOT','2020-01-01'),
    ('MC_A','WN_A','SitCode0','SELLER','2020-01-01','MC_ROOT','ORG_CA_D','SELLER','2020-01-01'),
    ('MC_B','WN_B','SitCode0','SELLER','2020-01-01','MC_ROOT','ORG_AL_D','SELLER','2020-01-01'),
    ('MC_B_SIDE','WN_B','SitCodeA','SELLER','2020-01-01','MC_SIDE_ROOT','ORG_AL_D','SELLER','2020-01-01'),
    ('MC_C','WN_C','SitCode0','SELLER','2020-01-01','MC_ROOT','ORG_CA_D','SELLER','2020-01-01');
INSERT INTO "AssociateGeography" (assignment_id,associate_id,org_unit_id,valid_from) VALUES
    ('GEO_A','AS_A','ORG_CA_D','2020-01-01'),
    ('GEO_B','AS_B','ORG_AL_D','2020-01-01'),
    ('GEO_C','AS_C','ORG_CA_D','2020-01-01');
INSERT INTO "OrgPosition" (position_id,org_unit_id,role_id,level,associate_id,valid_from) VALUES
    ('POS_AL_R','ORG_AL_R','ROLE_REG_COORD','EXEC','AS_SIDE','2020-01-01');
INSERT INTO "AccountAssociate" (assignment_id,account_id,manager_contract_id,role_id,valid_from) VALUES
    ('ASGN_ORIG','ACC_ALPHA_W','MC_A','ROLE_ORIGINAL','2021-01-01'),
    ('ASGN_CURR','ACC_ALPHA_W','MC_B','ROLE_CURRENT','2021-01-01'),
    ('ASGN_HELP','ACC_ALPHA_W','MC_C','ROLE_ASSIST','2021-01-01'),
    ('ASGN_BROK','ACC_ALPHA_W','MC_B_SIDE','ROLE_BROKER','2021-01-01'),
    ('ASGN_BETA','ACC_BETA','MC_A','ROLE_CURRENT','2021-01-01');
INSERT INTO "AssociateRelation" (relation_id,associate_id,related_associate_id,relation_type,valid_from) VALUES
    ('AREL_BROKER','AS_A','AS_B','BROKER_FOR','2021-01-01'),
    ('AREL_BROKER2','AS_A','AS_C','BROKER_FOR','2021-01-01'),
    ('AREL_REC','AS_A','AS_B','RECRUITED','2021-01-01');
INSERT INTO "CommissionBeneficiary" (entitlement_id,associate_id,customer_id,share,valid_from) VALUES
    ('ENT_A1','AS_A','CUS_SPOUSE','0.60','2022-01-01'),
    ('ENT_A2','AS_A','CUS_SON','0.40','2022-01-01'),
    ('ENT_B1','AS_B','CUS_SON','1.00','2022-01-01');

-- Slides 8–9: one policy evolves over several enrollment years; every premium
-- keeps its own seller and date. Separate contracts retain their parties.
INSERT INTO "Contract" (contract_id,contract_number,plan_id,individual_company_code,account_id,origin_membership_id,policy_kind,status,issue_date,billing_method) VALUES
    ('POL_KEITH','DEMO-01','PLAN_AH',NULL,'ACC_ALPHA_W','EMP_ALPHA1','AH','ACTIVE','2022-02-01','PAYROLL'),
    ('POL_WARBUCKS','DEMO-02','PLAN_AH','CO_W',NULL,NULL,'AH','ACTIVE','2022-03-01','DIRECT'),
    ('POL_LIFE','DEMO-03','PLAN_LIFE','CO_E',NULL,NULL,'LIFE','PENDING','2022-03-01','DIRECT'),
    ('POL_ACCIDENT','DEMO-04','PLAN_ACCIDENT','CO_W',NULL,NULL,'AH','PENDING','2022-03-01','DIRECT');
INSERT INTO "LegacyPolicyAccount" (legacy_link_id,contract_id,account_id,source_system,valid_from) VALUES
    ('LEG_KEITH','POL_KEITH','ACC_ALPHA_W','LegacyWest','2022-02-01');
INSERT INTO "PolicyDetail" (contract_id,kind) VALUES
    ('POL_KEITH','AH'), ('POL_WARBUCKS','AH'), ('POL_LIFE','LIFE'), ('POL_ACCIDENT','AH');
INSERT INTO "ContractParty" (party_id,contract_id,customer_id,role_id,valid_from) VALUES
    ('PTY_K','POL_KEITH','CUS_WORKER','ROLE_OWNER','2022-02-01'),
    ('PTY_W','POL_WARBUCKS','CUS_OWNER','ROLE_OWNER','2022-03-01'),
    ('PTY_TRUST','POL_WARBUCKS','CUS_TRUST','ROLE_PAYER','2022-03-01'),
    ('PTY_L','POL_LIFE','CUS_OWNER','ROLE_OWNER','2022-03-01'),
    ('PTY_AC','POL_ACCIDENT','CUS_OWNER','ROLE_OWNER','2022-03-01');
INSERT INTO "ContractBenefit" (benefit_id,contract_id,rider_id,benefit_kind,description,valid_from) VALUES
    ('BEN_Y1','POL_KEITH',NULL,'BASE','Initial worker coverage','2022-02-01'),
    ('BEN_Y2','POL_KEITH','R_DEP','DEPENDENT','Spouse coverage','2023-02-01'),
    ('BEN_Y3','POL_KEITH','R_DEP','DEPENDENT','Children coverage','2024-02-01'),
    ('BEN_H','POL_WARBUCKS',NULL,'BASE','Household health coverage','2022-03-01'),
    ('BEN_D','POL_WARBUCKS','R_SPEC','SPECIFIED_DISEASE','Single family member benefit','2024-01-01'),
    ('BEN_L','POL_LIFE',NULL,'BASE','Individual life coverage','2022-03-01'),
    ('BEN_AC','POL_ACCIDENT',NULL,'BASE','Household accident coverage','2022-03-01');
INSERT INTO "BenefitDetail" (benefit_id,kind) VALUES
    ('BEN_Y1','AH'), ('BEN_Y2','AH'), ('BEN_Y3','AH'),
    ('BEN_H','AH'), ('BEN_D','AH'), ('BEN_L','LIFE'), ('BEN_AC','AH');
INSERT INTO "BenefitParty" (benefit_party_id,benefit_id,customer_id,party_role,valid_from) VALUES
    ('BP_Y1','BEN_Y1','CUS_WORKER','COVERED_PARTY','2022-02-01'),
    ('BP_Y2','BEN_Y2','CUS_SPOUSE','COVERED_PARTY','2023-02-01'),
    ('BP_Y3A','BEN_Y3','CUS_TWIN_A','COVERED_PARTY','2024-02-01'),
    ('BP_Y3B','BEN_Y3','CUS_TWIN_B','COVERED_PARTY','2024-02-01'),
    ('BP_HA','BEN_H','CUS_SON','COVERED_PARTY','2022-03-01'),
    ('BP_HB','BEN_H','CUS_FAMILY','COVERED_PARTY','2022-03-01'),
    ('BP_D','BEN_D','CUS_SON','COVERED_PARTY','2024-01-01'),
    ('BP_L','BEN_L','CUS_OWNER','COVERED_PARTY','2022-03-01'),
    ('BP_ACA','BEN_AC','CUS_SON','COVERED_PARTY','2022-03-01'),
    ('BP_ACB','BEN_AC','CUS_FAMILY','COVERED_PARTY','2022-03-01');
INSERT INTO "ContractPremium" (premium_id,benefit_id,premium_code,sale_state_code,geography_assignment_id,annualized_amount,app_signed_on,processed_on,selling_contract_id) VALUES
    ('PRE_Y1','BEN_Y1','BASE-ANNUAL','CA','GEO_A','1200.00','2022-02-01','2022-02-02','MC_A'),
    ('PRE_Y1_RENEW','BEN_Y1','BASE-ANNUAL','CA','GEO_A','1320.00','2023-02-01','2023-02-02','MC_A'),
    ('PRE_Y2','BEN_Y2','DEP-ANNUAL','AL','GEO_B','360.00','2023-02-01','2023-02-02','MC_B_SIDE'),
    ('PRE_Y3','BEN_Y3','DEP-ANNUAL','CA','GEO_C','480.00','2024-02-01','2024-02-02','MC_C'),
    ('PRE_H','BEN_H','BASE-ANNUAL','CA','GEO_A','768.00','2022-03-01','2022-03-02','MC_A'),
    ('PRE_D','BEN_D','DREAD-ANNUAL','CA','GEO_C','96.00','2024-01-01','2024-01-02','MC_C');
INSERT INTO "PremiumDetail" (premium_id,kind) VALUES
    ('PRE_Y1','AH'), ('PRE_Y1_RENEW','AH'), ('PRE_Y2','AH'), ('PRE_Y3','AH'), ('PRE_H','AH'), ('PRE_D','AH');
INSERT INTO "PremiumCommission" (allocation_id,premium_id,manager_contract_id,commission_rate,amount,earned_on) VALUES
    ('PC_Y2_SELLER','PRE_Y2','MC_B_SIDE','0.10','36.00','2023-02-02'),
    ('PC_Y2_MGR','PRE_Y2','MC_SIDE_ROOT','0.025','9.00','2023-02-02');
INSERT INTO "ProductionCredit" (credit_id,premium_id,org_unit_id,position_id,split_share,credited_on) VALUES
    ('PD_Y2_DIST','PRE_Y2','ORG_AL_D',NULL,'1.00','2023-02-02'),
    ('PD_Y2_REG','PRE_Y2','ORG_AL_R','POS_AL_R','1.00','2023-02-02');

-- Additional small transactional slice for a trust-paid invoice and a claim.
-- Claim records use synthetic identities and have no link to individual public data.
INSERT INTO "Invoice" (invoice_id,invoice_number,billing_account_id,customer_id,issued_on,due_on,paid_on) VALUES
    ('INV_H','DEMO-INV-01','BILL_CORE','CUS_TRUST','2024-05-01','2024-05-31','2024-05-05');
INSERT INTO "InvoiceDetail" (detail_id,invoice_id,line_number,contract_id,premium_id,subtotal) VALUES
    ('INV_LINE_H','INV_H',1,'POL_WARBUCKS','PRE_H','64.00');
INSERT INTO "Remittance" (remittance_id,contract_id,payer_id,amount,payment_method,payment_date) VALUES
    ('REM_H','POL_WARBUCKS','CUS_TRUST','64.00','ELECTRONIC','2024-05-05');
INSERT INTO "BillingRemittance" (allocation_id,remittance_id,billing_account_id,allocated_amount) VALUES
    ('ALLOC_H','REM_H','BILL_CORE','64.00');
INSERT INTO "InvoiceGrouping" (grouping_id,invoice_id,billing_allocation_id,applied_amount) VALUES
    ('GRP_H','INV_H','ALLOC_H','64.00');
INSERT INTO "Claim" (claim_id,claim_number,claim_date) VALUES
    ('CLAIM_DEMO','DEMO-CLAIM-01','2024-05-15');
INSERT INTO "CoverageClaim" (coverage_claim_id,claim_id,benefit_id) VALUES
    ('COV_CLAIM_DEMO','CLAIM_DEMO','BEN_H');
INSERT INTO "ClaimParticipant" (participant_id,claim_id,contract_id,coverage_claim_id,claimant_id,covered_customer_id) VALUES
    ('PART_CLAIM_DEMO','CLAIM_DEMO','POL_WARBUCKS','COV_CLAIM_DEMO','CUS_OWNER','CUS_SON');
INSERT INTO "ClaimNote" (note_id,claim_id,contract_id,coverage_claim_id,note_text,recorded_on) VALUES
    ('NOTE_CLAIM_DEMO','CLAIM_DEMO','POL_WARBUCKS','COV_CLAIM_DEMO','Synthetic coverage verification complete.','2024-05-15');
INSERT INTO "ClaimEvent" (event_id,coverage_claim_id,occurred_on,event_type) VALUES
    ('EVENT_CLAIM_DEMO','COV_CLAIM_DEMO','2024-05-15','OPENED');

-- Source reporting snapshots retained at their observation grain.
-- Values are synthetic source observations, with no inferred pricing formula.
INSERT INTO "AccountReportingSnapshot" (account_id,source_system,observed_at,annualized_premuim,total_policy_count) VALUES
    ('ACC_ALPHA_W','LegacyWest','2023-01-01T00:00:00Z','1200.00','1'),
    ('ACC_ALPHA_W','LegacyWest','2024-01-01T00:00:00Z','1680.00','1');
INSERT INTO "ContractBillingSnapshot" (contract_id,source_system,observed_at,snapshot_billing_method,modal_premium) VALUES
    ('POL_WARBUCKS','LegacyWest','2024-05-01T00:00:00Z','DIRECT','64.00');

COMMIT;
