# Public health data lake

This snapshot supports the Insurance project's chronic-disease planning use case. It combines county-level estimates with a small collection of public health documents. All inputs are public and contain no policyholder records.

| Directory | Contents |
|---|---|
| `raw/cdc-places/2025/` | The original CSV returned by CDC's filtered API request |
| `raw/nlm-medlineplus/2026-11-18/` | The original XML responses from the NLM Health Topics API |
| `documents/nlm-medlineplus/2026-11-18/` | Five UTF-8 plain text summaries, extracted from the matching XML records |
| `curated/` | County, measure, estimate, document, and object metadata tables |
| `MANIFEST.sha256` | SHA-256 digest for each raw, document, and curated file |

## CDC PLACES county estimates

The [CDC PLACES County Data, 2025 release](https://data.cdc.gov/500-Cities-Places/PLACES-Local-Data-for-Better-Health-County-Data-20/swc5-untb) is publicly available. The snapshot contains 310 rows, one each for the five selected measures in every New York county (62 counties in total). The observation grain is county FIPS, measure ID, CDC release year, observation year, and prevalence type. Release year is 2025 and the underlying estimate year is 2023 for these measures. The chosen prevalence type is crude (`CrdPrv`). Values and 95% confidence limits are percentages of adults, and county population fields are counts. The published estimates describe places, not individual residents.

| Measure | Coverage |
|---|---|
| `DIABETES` | Diagnosed diabetes among adults, excluding gestational diabetes. The CDC measure does not isolate type 2 cases. |
| `OBESITY` | Obesity among adults |
| `LPA` | No leisure-time physical activity among adults |
| `CSMOKING` | Current cigarette smoking among adults |
| `BPHIGH` | High blood pressure among adults |

The original extract is structured tabular data. County FIPS is kept as a five-character text code. For indicator meaning and interpretation, see the CDC's [Health Outcomes](https://www.cdc.gov/places/measure-definitions/health-outcomes.html), [Health Risk Behaviors](https://www.cdc.gov/places/measure-definitions/health-risk-behaviors.html), and [PLACES Methodology](https://www.cdc.gov/places/methodology/index.html).

## NLM health topic documents

The [MedlinePlus Health Topics Web Service](https://medlineplus.gov/about/developers/webservices/) publishes topic summaries in semi-structured XML. One relevant record was selected from each response by its canonical topic URL. The pipeline removes HTML markup and query highlighting from the selected prose. It stores each result as a separate unstructured text object. The five summaries are [Diabetes Type 2](https://medlineplus.gov/diabetestype2.html), [Obesity](https://medlineplus.gov/obesity.html), [Benefits of Exercise](https://medlineplus.gov/benefitsofexercise.html), [Smoking](https://medlineplus.gov/smoking.html), and [High Blood Pressure](https://medlineplus.gov/highbloodpressure.html).

Source: MedlinePlus, National Library of Medicine. NLM identifies its [health-topic summaries as public-domain content](https://medlineplus.gov/about/using/usingcontent/). The project uses those summaries and excludes copyrighted encyclopedia, drug monograph, and image assets. The links support interpretation of measures. The topic on type 2 diabetes, for instance, provides context for prevention planning without changing the definition of the broader CDC estimate.

## Integration and reproducibility

- `curated/geographies.csv` identifies counties by `county_fips`.
- `curated/indicators.csv` identifies measures by `measure_id`.
- `curated/observations.csv` associates the county, measure, release, estimate year, and prevalence type with the estimate and its source object.
- `curated/documents.csv` associates each summary with its measure and the corresponding raw XML and plain text objects.
- `curated/objects.csv` resolves each object ID to a lake-relative path, media type, upstream URL, source version, batch retrieval time (UTC), size, and SHA-256.

Use the county key for geography-level planning and the measure key to find supporting documentation. The intended decision is where to review aggregate prevention and service-capacity needs. A later analysis could compare county-level indicators alongside aggregate coverage/claims counts from the enterprise data architecture. The estimates support context and planning, with individual eligibility and pricing outside this prototype.

Verify the bundled snapshot offline with Python 3:

```sh
python3 collect_lake.py verify
```

The verifier checks the complete coverage, uniqueness, estimate interval bounds, source-text derivation, curated tables, and manifest. A fresh acquisition uses the same queries and validation in a new directory:

```sh
python3 collect_lake.py fetch --root /path/to/new-lake
```

Upstream services may publish updates. Keep the bundled snapshot and its recorded hashes as the reference for this submission. The collector uses only the Python standard library and anonymous public endpoints.
