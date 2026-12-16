# Part III requirements, workflow, and architecture

Name: Yuhan Ma  
NetID: ym3447  
Team member: Harbor Liu (hl6597)  
Course: CSCI-GA.2433-001  
Date: December 3, 2026

## Scope and data

We built the physical database in SQLite and ran the analytics on Google Colab. The quote and policy workflow below describes the application design for Part III.

Part II supplied 104 tables, including 89 operational tables, two reporting snapshots and 13 tables for the lake and its links to insurance plans. The 2025 CDC PLACES release provided 2023 estimates for five measures across 62 New York counties. The five NLM XML files contained 15 distinct summaries, including the five texts already in the lake.

These data support document searches and comparisons among counties for one year. A forecast of future claims would need observations from several years and actual claim outcomes.

## Quote-to-policy business workflow

### Scope and actors

The customer requests an insurance quote, reviews a versioned offer, and accepts an eligible offer to obtain a policy. A licensed associate assists; an underwriter handles exceptions; the policy service validates and commits issued-policy records; a payment provider authorizes payment when the selected payment route requires it. An actuarial/product approver controls catalog and rate-book releases. The analyst's public-health models support aggregate planning and evidence retrieval; they do not make customer eligibility or premium decisions.

The modeling notation is a directed activity/state diagram: rounded boxes are activities or states, diamonds are decision gates, and labeled arrows are guarded transitions. A solid arrow denotes the normal path and a dashed arrow an exception or retry. The diagram is design documentation and does not imply a running application.

### UC-Q1: request and prepare an offer

- Trigger: a customer or authorized associate starts a request.
- Preconditions: the requested product is available, the associate has applicable writing authority, and the customer consents to provide the information required for that product.
- Main path: identify the customer or create a prospect record; select a ProductPlan and compatible ProductRider choices; collect the proposed owner, payer, and covered parties; validate dates, eligibility, membership where applicable, and required documentation; evaluate the request against an approved product/rate-book version; refer exceptions to an underwriter; produce an offer recording coverage, premium, currency, payment schedule, expiry, and exact rate/terms versions.
- Postcondition: a complete, versioned offer is available for the customer to review. No policy is issued merely because an offer exists.
- Exceptions: incomplete information returns to the information step; an unavailable product ends the request; underwriting may request evidence or decline with an accountable reason; a changed product or expired rate book requires requotation.
- Acceptance criteria: the same request and approved version reproduce the offer; incompatible riders are rejected; the record exposes assumptions, validity period, and version; personal data and technical validation errors are not exposed to unauthorized actors.

The source model contains ProductPlan.base_annual_premium and ProductRider.annual_premium, but these nullable fields do not define a complete rating algorithm. This design therefore does not invent a rate formula or report a fabricated premium quotation. A controlled product/rate-book service would supply the missing rules in a production implementation.

### UC-Q2: review, accept, and bind

- Trigger: the customer explicitly accepts an unexpired offer.
- Preconditions: the offer is approved, unchanged, and tied to the same parties and product version; required documents and signatures exist; applicable seller licensing is verified as of the sale date.
- Main path: revalidate the offer and current catalog/version; authorize the required payment route; perform final underwriting approval where required; claim an idempotency key in a future application ledger; atomically create Contract, required subtype, parties, benefits, coverage participants, premium assessments and issuance event; commit; then deliver the policy documents and capture/settle payment through a retryable post-commit process.
- Postcondition: one policy number and one consistent policy aggregate are associated with the accepted offer. The customer can retrieve the issued document and billing schedule.
- Exceptions: expired/changed offers return to requotation; failed payment authorization permits a retry or abandonment without issuing a policy; policy-write failure rolls back the database transaction and voids any unused authorization; failed document delivery retries against the same policy ID; an issuance retry returns the already-created policy, not a duplicate.
- Acceptance criteria: no duplicate policy on network retry; owner/payer and coverage roles are distinct; a covered party references the intended benefit; premiums retain seller and sales-geography attribution; all inserts commit together; no live API call holds an open database write transaction.

A future transaction/outbox ledger would support the idempotency and post-commit delivery contract. It is a proposed application artifact. Neither the existing Contract.status text column nor the Part II diagnostic view implements the workflow state machine or payment compensation by itself.

### UC-Q3: revise, decline, or abandon

A customer may revise requested coverage before acceptance, creating a new offer version and superseding the prior offer. Declined, expired, or abandoned requests preserve a reason, reviewer, timestamp, and reference to the preceding version in the future workflow ledger. They do not create active coverage. Customer appeals and corrections follow a human review route; an analytical model score is not a decline reason.

### State-transition contract

| From | Event/guard | To | Responsible role |
|---|---|---|---|
| Draft | Required inputs incomplete | Needs information | Customer/associate |
| Draft / Needs information | Complete and product eligible | Review | Quote service |
| Review | Exception requires expert decision | Underwriting review | Underwriter |
| Review / Underwriting review | Approved rules and offer recorded | Offered | Quote service/underwriter |
| Underwriting review | Evidence incomplete | Needs information | Underwriter |
| Underwriting review | Declined with reviewed reason | Declined | Underwriter |
| Offered | Customer changes request | Draft, new offer version | Customer |
| Offered | Validity expires | Expired | Quote service |
| Offered | Customer accepts unchanged valid terms | Accepted | Customer |
| Accepted | Final validation or authorization fails | Needs information / payment retry | Policy service |
| Accepted | Preconditions pass and atomic commit succeeds | Issued | Policy service |
| Issued | Delivery fails | Issued, delivery retry | Notification service |
| Any pre-issue state | Customer withdraws | Abandoned | Customer |

These are proposed application states, not additional allowed values asserted for the inherited Contract.status column.

### Relation mapping and transaction boundary

| Workflow activity | Existing model relation(s) | Scope and limitation |
|---|---|---|
| Lead and party capture | Prospect, ProspectItem, Customer, CustomerAddress | ProspectItem describes a lead item; it is not a versioned QuoteLine table |
| Product selection | Product, ProductSeries, ProductPlan, ProductRider, ProductGuideline | Product rules and published rate-book approvals remain application responsibilities |
| Employer/group validation | Account, AccountMember, AccountBilling | Preserve dates, origin membership, product line and employee class |
| Seller validation | Associate, WritingNumber, ManagerContract, License, LicenseWritingNumber, AssociateGeography | Validate sales date, state, product line and authority; inherited diagnostics provide checks, not a workflow engine |
| Issue policy aggregate | Contract, PolicyDetail, ContractParty, ContractBenefit, BenefitDetail, BenefitParty, ContractPremium, PremiumDetail | Insert applicable subtype rows with matching kind; all FK paths and required fields checked in one transaction |
| Retain review/document references after policy creation | ContractUnderwriting, UnderwritingImage, PolicyEvent | ContractUnderwriting requires a contract FK; pre-issue review remains in the proposed application ledger and is linked at issuance |
| Bill and reconcile | Invoice, InvoiceDetail, Remittance, BillingRemittance | InvoiceDetail optionally references a specific premium; use exact-decimal monetary calculations |
| Aggregate planning evidence | ProductPlan, PlanEvidenceScope, PlanEvidenceMeasure, LakeObservation, LakeDocumentVersion | Planning results never directly update a customer's eligibility, ContractPremium, or ProductPlan price |

## Refined analytical use cases and benefit horizons

| Horizon | Decision and output | Value criterion | Evidence and release gate |
|---|---|---|---|
| Short term | A product planner retrieves and reviews the NLM topics relevant to selected county measures; fitted text features/themes organize the evidence | Every recommendation resolves to an exact source version; manual relevance review records both useful and misleading results | Small public-document corpus; no claimed clinical predictive accuracy; reviewer verifies the original text before use |
| Short term | A planner compares county prevalence and contextual measures for the current plan service area | Counties, measure definitions, estimate year and uncertainty are displayed together; original values remain distinguishable from fitted estimates | CDC estimates describe populations, not individual policyholders; cross-sectional prediction is not a future forecast |
| Medium term | Add repeated releases and more curated topics; compare baseline and candidate models for service-capacity planning | Out-of-time results improve over a simple baseline; retrieval quality is assessed on independently reviewed questions | Requires additional years, stable definitions, documented drift review and meaningful sample size |
| Long term | Combine approved, aggregated utilization/claim outcomes with external evidence to assess prevention pilots or product proposals | Demonstrated prospective or out-of-time benefit, fair access, cost effectiveness and accountable human approval | Requires approved data access, compatible cohorts and denominators, bias review, actuarial validation and governance sign-off; not implemented in this prototype |

An idea first passes four gates: available and appropriately usable data; defined population, time, and measurement semantics; a reproducible link to an EDA decision owner; and evaluation against a meaningful baseline. A missing gate defers operational adoption. Surviving ideas are prioritized by business relevance, measurable user benefit, implementation/refresh cost, and decision risk. These criteria are not claimed as measured financial returns. Document navigation can proceed as a reviewable prototype; county service planning remains exploratory until compatible outcomes and repeated releases are available. Individual pricing or eligibility is outside the present scope. A high potential benefit cannot bypass a missing-data or validation gate. The present models support analysis of public summaries and geographic context. Automated individual pricing, eligibility, diagnosis, or causal treatment recommendations are outside the stated use.

### Executed evidence-navigation example

The frozen text model transforms the query `quit smoking tobacco nicotine`, selects dominant topic T2, filters documents to that topic, and orders them by TF-IDF cosine similarity. The results are Quitting Smoking (0.348380), Smoking (0.274355), and Smoking and Youth (0.224399). The result preserves each source URL and raw/text hashes. It demonstrates a usable source-navigation path, not labeled retrieval accuracy or a clinical recommendation. An analyst must inspect the population and original wording; a youth-specific document is not automatically evidence for the CDC adult population. Five worked queries and the explicit method are saved with the strict ML audit. No model fitting or numerical result was changed to produce these examples.

## Reference architecture and DIKW

The architecture preserves the separation between operational insurance facts and public analytical evidence. Its implementation inventory must identify the executed local database, fitted models, and actual cloud run separately from prospective production services. Google Colab executed the Part III batch demonstration on a Google-hosted CPU notebook runtime: XML extraction/filtering, model training, stored output artifacts, and displayed plots. The saved four-cell training notebook and downloaded outputs document the run. A separate hosted verification reloaded the exact submitted model artifacts and checked their metrics and hashes without retraining. Both temporary runtimes were explicitly released, with retained execution and shutdown evidence. This educational cloud prototype does not establish production distributed processing capacity or cloud-scale performance.

| Domain | Prototype responsibility | Growth path |
|---|---|---|
| Business | Analyst selects plan/county/measure questions; product reviewer considers evidence; underwriting and actuarial approvers control customer/rate decisions | Document decisions, accountable owners, success measures and post-launch review |
| Application | Versioned collection and validation; relational loading; training/scoring; result publication; human review | Scheduled ingestion jobs, controlled model registry, monitored APIs and explicit quote/policy workflow service |
| Data | Immutable raw CDC CSV and NLM XML; extracted text; normalized observations/catalog; original operational schema | Additional jurisdictions, releases, modalities and data contracts with cataloged licensing and lineage |
| Information | Product-plan/measure/county joins, published confidence intervals, document versions, materialized analytical outputs | Governed analytical mart with compatible release/cohort/period keys |
| Knowledge | Fitted text structure and evaluated exploratory models, with limitations and reference documents | Independent validation, drift detection, subgroup review and calibrated uncertainty where supported |
| Wisdom | Human decision records explaining acceptance/rejection of a pilot or product proposal | Monitored outcomes and revision of policies; no automatic individual action from public aggregate models |
| Infrastructure | SQLite relational prototype; versioned local lake; inherited private Drive storage; Google Colab CPU batch analytics with separate execution evidence | Azure SQL/PostgreSQL plus ADLS Gen2 and managed batch analytics are prospective alternatives, not claimed deployments |

### Data movement, lineage, and publication

1. Preserve each incoming object under a source/release or retrieval-version path; record source URL, timestamp, bytes and SHA-256 before transformation.
2. Validate schema, required metadata, county/measure coverage, uniqueness, confidence-limit ordering and hashes. Quarantine failures; never silently replace the accepted snapshot.
3. Publish normalized catalog and observations in a transaction. A document version resolves to raw XML and text objects. PlanEvidenceScope and PlanEvidenceMeasure connect analytical context to the Part I ProductPlan.
4. Train on a declared corpus/data snapshot. Record algorithm, parameters, environment, code digest, input hashes, random state, validation split and metrics. Persist model and derived result artifacts under an immutable run ID.
5. Expose a model result with its run ID, geography or document ID, source version, metric definition, and limitations. Keep observed CDC estimates and modeled estimates in distinct columns/artifacts.
6. Require reviewer approval before applying insights to a business proposal. Operational records remain authoritative and are not overwritten by an analytical refresh.

### Governance and operations

| Control | Owner | Required action / evidence |
|---|---|---|
| Data quality and provenance | Data steward | Review schema changes, source licenses, hashes, missingness and definition drift at ingestion |
| Operational integrity | Database owner | Enable FKs, validate affected business invariants within the application transaction, maintain tested backups and refresh logs |
| Least privilege | System administrator | Restrict operational DB and cloud folders; training receives only approved public data or appropriately aggregated inputs |
| Model validation | Analyst and independent reviewer | Check leakage, baselines, out-of-sample method, corpus size, uncertainty and whether the conclusion exceeds the data |
| Decision authority | Product/actuarial/underwriting approver | Record rationale; do not convert a county prevalence or text theme directly into individual premiums or rejection |
| Lifecycle | Platform owner | Record each run, retain reproducible artifacts, release temporary compute, monitor costs and remove stale unpublished outputs |
| Drift and rollback | Data/model steward | Compare new source coverage, feature distributions and output quality; hold release if criteria fail; retain the preceding accepted version |
| Auditability | Team reviewer | Link report claims to saved execution output; classify each item as implemented, demonstrated on a fixture, proposed, or unresolved |

At the present scale, batch computation and a single SQLite store are reasonable. A production expansion would first define workload/service requirements, increase test coverage, and measure concurrency and recovery needs before selecting a distributed or cloud database. Writer contention or recovery requirements exceeding the agreed service target would trigger consideration of a server database; source-volume or refresh-duration growth would trigger evaluation of distributed object analytics. Streaming requires an actual low-latency source and an explicit latency requirement. No arbitrary scale threshold is represented as an empirical result. Raw object paths can be partitioned by source, release and jurisdiction; database partitioning and clustering need evidence from the chosen DBMS and workload. A conceptual growth plan must not be reported as deployed infrastructure.
