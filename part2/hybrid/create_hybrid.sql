-- SQLite logical extension to the Part I insurance schema.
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

CREATE TABLE LakeMeasure (
    measure_id TEXT PRIMARY KEY,
    measure_name TEXT NOT NULL,
    category TEXT NOT NULL,
    unit TEXT NOT NULL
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

CREATE TABLE LakePopulation (
    source_object_id TEXT NOT NULL REFERENCES LakeExtract(source_object_id),
    county_fips TEXT NOT NULL REFERENCES LakeCounty(county_fips),
    population_total INTEGER NOT NULL CHECK (population_total > 0),
    population_adults INTEGER NOT NULL CHECK (population_adults BETWEEN 1 AND population_total),
    PRIMARY KEY (source_object_id, county_fips)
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

CREATE TABLE LakeDocument (
    document_id TEXT PRIMARY KEY,
    title TEXT NOT NULL,
    canonical_url TEXT NOT NULL UNIQUE
) STRICT;

CREATE TABLE LakeDocumentVersion (
    document_id TEXT NOT NULL REFERENCES LakeDocument(document_id),
    source_version TEXT NOT NULL,
    raw_object_id TEXT NOT NULL REFERENCES LakeObject(object_id),
    text_object_id TEXT NOT NULL UNIQUE REFERENCES LakeObject(object_id),
    CHECK (raw_object_id <> text_object_id),
    PRIMARY KEY (document_id, source_version)
) STRICT;

CREATE TABLE LakeDocumentMeasure (
    document_id TEXT NOT NULL REFERENCES LakeDocument(document_id),
    measure_id TEXT NOT NULL REFERENCES LakeMeasure(measure_id),
    PRIMARY KEY (document_id, measure_id)
) STRICT;

CREATE TABLE PlanEvidenceScope (
    plan_id TEXT NOT NULL REFERENCES "ProductPlan"(plan_id),
    county_fips TEXT NOT NULL REFERENCES LakeCounty(county_fips),
    PRIMARY KEY (plan_id, county_fips)
) STRICT;

CREATE TABLE PlanEvidenceMeasure (
    plan_id TEXT NOT NULL REFERENCES "ProductPlan"(plan_id),
    measure_id TEXT NOT NULL REFERENCES LakeMeasure(measure_id),
    planning_use TEXT NOT NULL CHECK (planning_use IN ('outcome', 'context')),
    PRIMARY KEY (plan_id, measure_id)
) STRICT;

CREATE INDEX lake_observation_by_county_measure
    ON LakeObservation(county_fips, measure_id, source_object_id);
CREATE INDEX lake_document_by_measure
    ON LakeDocumentMeasure(measure_id, document_id);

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

-- Separate document lookup so multiple articles cannot multiply prevalence records.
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
