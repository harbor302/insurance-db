# Part III model card and interpretation

Name: Yuhan Ma  
NetID: ym3447  
Team: Yuhan Ma and Harbor Liu

## Intended task and continuity

The primary model organizes the unstructured health-topic prose collected in Part II into interpretable themes for evidence discovery. A supplementary model evaluates whether the four county context indicators support estimation of the same-year county diabetes measure. Neither model evaluates a person's health or determines coverage, eligibility, premiums, or individual risk.

The Part II snapshot contains five NLM XML response envelopes with three FullSummary records each. Part III extracts all 15 unique summaries, retaining the five canonical Part II documents exactly, and adds ten document-layer records. This is additional parsing of the frozen source snapshot, not a new acquisition or fifteen independent healthcare datasets. Each catalog row records canonical URL, source XML path/hash, document path/hash and membership in the original five. Only public-domain NLM health-topic summaries are used. Source: MedlinePlus, National Library of Medicine.

The CDC data retain 310 observations across 62 New York counties and five measures. The release is 2025, and the selected measures describe 2023. DIABETES is diagnosed adult diabetes excluding gestational diabetes; it is not limited to type 2 diabetes. The NLM type 2 summary is contextual reading and does not redefine the CDC measure.

## Primary text model

A TF-IDF vectorizer processes summary prose after removing the saved title, URL and attribution header. It uses English stop-word removal, unigrams/bigrams, min_df=2, max_df=0.9, sublinear term frequency and L2 normalization. The fitted vocabulary has 939 features. Nonnegative matrix factorization with five components, NNDSVDa initialization, coordinate descent, tolerance 1e-5 and seed 3447 converges after 27 iterations. The five-component design is fixed to the small business evidence collection; it was not tuned using a held-out score.

The learned components have the following leading terms:

| Topic | Leading terms | Human interpretation for document organization |
|---|---|---|
| T1 | type diabetes, insulin, diabetes, glucose, type | Diabetes-related educational content |
| T2 | tobacco, cigarettes, smoking, quitting, smoke | Tobacco and smoking-related content |
| T3 | activities, exercise, doing, fitness, activity | Physical-activity content |
| T4 | pressure, blood pressure, high blood, high, blood | Blood-pressure content |
| T5 | weight loss, food, obesity, loss, weight | Weight-related content |

Document-topic values in the heatmap are normalized NMF loadings, not probabilities or disease-risk scores. All 15 documents are used for this exploratory fit. Relative in-corpus Frobenius reconstruction error is 0.614215; a rank-one baseline has error 0.872978. The lower error describes additional representational capacity and is not a held-out accuracy measure. Five independently initialized fits (seeds 11, 22, 33, 44 and 55), with topics aligned by maximum cosine assignment, have mean matched cosine approximately 1.000000. This indicates numerical stability for this fixed small corpus, not validation on unseen clinical language. The source acquisition already targeted five subject areas, so recovery of these themes is expected; it does not demonstrate discovery of new disease relationships. No supervised labels, generalization accuracy, or downstream business impact are claimed.

## Supplementary county model

The regression target is DIABETES prevalence percentage. Input columns are BPHIGH, CSMOKING, LPA and OBESITY percentages, one row per county. DIABETES is excluded from input features. The estimator is a StandardScaler followed by Ridge regression. Five shuffled outer folds (seed 3447) provide exactly one out-of-fold prediction per county. Within each outer training set, three shuffled inner folds choose alpha from 0.01, 0.1, 1, 10 and 100 using mean absolute error. Standardization is fit inside the pipeline within each training fold. The baseline predicts the corresponding outer training-set mean. Neither test-fold scaling nor alpha selection accesses the outer held-out outcomes.

| Out-of-fold metric | Ridge pipeline | Training-mean baseline |
|---|---:|---:|
| MAE, percentage points | 0.352035 | 0.882030 |
| RMSE, percentage points | 0.437507 | 1.261497 |
| R-squared | 0.877096 | -0.021810 |

The final serialized pipeline is selected by five-fold CV over all 62 counties and then refitted on all 62. Its alpha is 0.01. Final artifact fitted predictions are not substituted for the reported nested out-of-fold results. `cv_splits.json` records all outer train/test county IDs; `regression_folds.csv` records inner-selected alpha and outer errors. Performance units are percentage points, not relative percentages.

The 62 records are same-year modeled aggregate estimates. Spatial correlation, common upstream modeling assumptions, and related source covariates can make random county cross-validation optimistic. Results neither establish independent clinical predictive validity nor forecast future prevalence, claims, cost or causal effects. Small sample size, one-state coverage and lack of actual insurance outcomes limit transferability. CDC confidence intervals are retained in the inherited lake; the regression does not propagate their uncertainty. No prediction intervals are claimed. A production decision would require later-year and geographically separated validation against appropriately governed observed outcomes.

## EDA and decision integration

`plan_analytics.csv` follows the existing PLAN_AH scope to Kings (36047) and New York (36061). It carries the original CDC source object, release and estimate year, out-of-fold prediction, observed estimate, error and the canonical diabetes context document. The document ID resolves to its text hash and topic loadings. The county model estimates a quantity already published in this snapshot; its prototype purpose is to evaluate the analytics method, not replace observed source estimates.

Kings has a published modeled estimate of 12.0%, an out-of-fold estimate of 10.657884% and an error of 1.342116 percentage points, substantially larger than the overall MAE. New York has 8.9%, 9.085081% and 0.185081 percentage points, respectively. The Kings miss illustrates why a small average error is insufficient for automatic decisions. An analyst reviews observed estimates and source uncertainty first, uses the model only as an exploratory comparison, and opens the linked health-topic documents to formulate prevention/service-capacity questions. These outputs justify further review, not a particular medical intervention or rate change.

Short-term value is searchable evidence and a reproducible plan-level review packet. Medium-term work adds multiple releases/geographies and governed coverage/claims aggregates, then evaluates temporal and geographic holdouts. Long-term work requires prospective benefit evaluation, data-quality monitoring, documented human approval, drift review and appropriate subgroup assessment before operational decision support. Streaming would be justified by a genuine low-latency source; the present releases are batch data.

## Execution and checks

The two estimator artifacts were actually fitted, saved and reloaded. An executed standard-library check independently recomputed both sets of county metrics, verified 32 generated output hashes, and confirmed that all 62 counties occur in exactly one disjoint outer test fold. Both figures were visually inspected. A separate free Google Colab CPU verification notebook loaded the exact submitted local model bytes, recomputed NMF reconstruction error and county metrics, checked all 32 output hashes, 15 document digests, 75 document-topic scores and disjoint outer folds, and successfully reloaded both estimators. Model and verifier hashes in the downloaded receipt match the submitted files; no retraining occurred in this verification run. All four notebook code cells executed without errors. The receipt and executed notebook were downloaded and checked before the task runtime was explicitly disconnected and deleted; the Reconnect state was captured. The complete validation passed. Packaged records appear under validation/ml/ and cloud/model-verification/.

A supplemental audit also passed on the frozen artifacts without training them again. It checked all 37 Part II files before/after execution, resolved all 15 consumed data inputs, verified 11 lake-object digests and the five canonical text files, and matched all 310 feature/target values to both raw and curated CDC rows. Both estimators reloaded with matching package versions and no version warnings. All 62 final fitted values exactly matched reconstruction from the exported scaling/coefficient table; an independent Ridge normal-equation calculation agreed with the saved coefficients to within 2.8e-15. All 62 held-out fold/baseline assignments, both plan-level OOF rows, 60 topic term/rank/weight pairs and 75 document-topic scores passed. These artifact checks do not convert final fitted values into a held-out evaluation. The receipt and dependency manifest are in `validation/ml/strict-audit/`; the original 32 hashed ML outputs and training source remain unchanged.

## Worked evidence retrieval

The same supplemental audit demonstrates five fixed queries using the frozen models. The saved TF-IDF and NMF estimators identify the query's dominant topic, then TF-IDF cosine ranks documents with that dominant topic. For `quit smoking tobacco nicotine`, topic T2 is selected and the first three documents are Quitting Smoking (cosine 0.348380), Smoking (0.274355) and Smoking and Youth (0.224399). `validation/ml/strict-audit/retrieval_examples.csv` preserves the query, score, source URL and both document/XML digests for every returned result.

These are worked examples on the fitted corpus, not labeled relevance tests. Similarities and topic shares are not probabilities. An analyst still inspects the source: for example, the broad query `body weight obesity food` ranks Weight Loss Surgery above Obesity, showing that lexical similarity cannot determine which source is appropriate for a particular decision. A real interface should let the analyst revise the query or browse other topics and should report insufficient vocabulary coverage for a query outside the fitted vocabulary. No treatment recommendation follows from the ranking.

## Sources

- Part II frozen lake and logical model, supplied by the team.
- Scikit-learn NMF documentation: https://scikit-learn.org/stable/modules/decomposition.html#nmf
- Scikit-learn cross-validation guidance: https://scikit-learn.org/stable/modules/cross_validation.html
- NLM public-domain summaries and attribution: https://medlineplus.gov/about/using/usingcontent/
