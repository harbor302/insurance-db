#!/usr/bin/env python3
"""Fetch a new public data-lake snapshot or verify the bundled snapshot offline."""

from argparse import ArgumentParser
import csv
from datetime import datetime, timezone
from decimal import Decimal
from hashlib import sha256
from html.parser import HTMLParser
from io import StringIO
from pathlib import Path
import re
from tempfile import TemporaryDirectory
import xml.etree.ElementTree as ET
from urllib.parse import urlencode
from urllib.request import Request, urlopen


CDC_RELEASE = 2025
CDC_OBJECT_ID = "cdc-places-ny-2025"
CDC_PATH = "raw/cdc-places/2025/ny-county-crude-prevalence.csv"
NLM_API = "https://wsearch.nlm.nih.gov/ws/query"
MEASURES = {
    "BPHIGH": ("High blood pressure among adults", "Health Outcomes",
               "high blood pressure", "highbloodpressure", "High Blood Pressure"),
    "CSMOKING": ("Current cigarette smoking among adults", "Health Risk Behaviors",
                 "smoking", "smoking", "Smoking"),
    "DIABETES": ("Diagnosed diabetes among adults", "Health Outcomes",
                 "diabetes type 2", "diabetestype2", "Diabetes Type 2"),
    "LPA": ("No leisure-time physical activity among adults", "Health Risk Behaviors",
            "exercise", "benefitsofexercise", "Benefits of Exercise"),
    "OBESITY": ("Obesity among adults", "Health Outcomes",
                "obesity", "obesity", "Obesity"),
}
CDC_COLUMNS = [
    "year", "stateabbr", "locationname", "locationid", "measureid", "measure",
    "datavaluetypeid", "data_value", "low_confidence_limit",
    "high_confidence_limit", "totalpopulation", "totalpop18plus",
]
CDC_FILTER = (
    "stateabbr='NY' AND datavaluetypeid='CrdPrv' AND measureid IN ("
    + ",".join(f"'{code}'" for code in MEASURES) + ")"
)
CDC_URL = "https://data.cdc.gov/resource/swc5-untb.csv?" + urlencode({
    "$where": CDC_FILTER,
    "$order": "locationid,measureid",
    "$limit": 2000,
    "$select": ",".join(CDC_COLUMNS),
})
FIELDS = {
    "geographies": ("county_fips", "state_abbr", "county_name"),
    "indicators": ("measure_id", "measure_name", "category", "unit"),
    "observations": (
        "county_fips", "measure_id", "release_year", "estimate_year",
        "value_type", "prevalence_pct", "lower_ci_pct", "upper_ci_pct",
        "population_total", "population_adults", "source_object_id",
    ),
    "documents": (
        "document_id", "measure_id", "title", "source_url", "source_version",
        "raw_object_id", "text_object_id",
    ),
    "objects": (
        "object_id", "relative_path", "media_type", "source_url",
        "source_version", "retrieved_utc", "byte_count", "sha256",
    ),
}


class SummaryTextParser(HTMLParser):
    """Remove XML response highlighting/HTML markup from one NLM summary."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.chunks = []

    def handle_starttag(self, tag, attrs):
        if tag in {"p", "h2", "h3", "h4", "tr", "br"}:
            self.chunks.append("\n")
        elif tag == "li":
            self.chunks.append("\n- ")

    def handle_endtag(self, tag):
        if tag in {"p", "h2", "h3", "h4", "ol", "ul", "table"}:
            self.chunks.append("\n\n")
        elif tag in {"td", "th"}:
            self.chunks.append(" | ")

    def handle_data(self, data):
        self.chunks.append(data)

    def text(self):
        lines = [
            re.sub(r"[ \t\r]+", " ", line).strip().rstrip("| ")
            for line in "".join(self.chunks).split("\n")
        ]
        return re.sub(r"\n{3,}", "\n\n", "\n".join(lines)).strip() + "\n"


def check(condition, message):
    if not condition:
        raise ValueError(message)


def write_file(root, relative_path, data):
    path = root / relative_path
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)


def download(url):
    req = Request(url, headers={"User-Agent": "NYU-DMS-Course-Project/1.0"})
    with urlopen(req, timeout=45) as response:
        return response.read()


def csv_bytes(table, rows):
    result = StringIO(newline="")
    writer = csv.DictWriter(result, fieldnames=FIELDS[table], lineterminator="\n")
    writer.writeheader()
    writer.writerows(rows)
    return result.getvalue().encode("utf-8")


def location_and_measure_rows(raw):
    reader = csv.DictReader(StringIO(raw.decode("utf-8-sig"), newline=""))
    check(reader.fieldnames == CDC_COLUMNS, "Unexpected CDC CSV header")
    geographies = {}
    observations = []
    keys = set()
    for row in reader:
        county = row["locationid"]
        measure = row["measureid"]
        check(re.fullmatch(r"36\d{3}", county), f"Invalid New York county FIPS: {county}")
        check(row["stateabbr"] == "NY" and row["datavaluetypeid"] == "CrdPrv",
              f"Unexpected geography or prevalence type: {county}")
        check(measure in MEASURES and row["measure"] == MEASURES[measure][0],
              f"Unexpected CDC measure: {measure}: {row['measure']}")
        check(row["year"] == "2023", f"Unexpected estimate year: {row['year']}")
        check((county, measure) not in keys, f"Duplicate county/measure: {county}/{measure}")
        keys.add((county, measure))
        geographies.setdefault(county, {
            "county_fips": county, "state_abbr": row["stateabbr"],
            "county_name": row["locationname"],
        })
        check(geographies[county]["county_name"] == row["locationname"],
              f"Inconsistent name for county FIPS {county}")
        value, lo, hi = (row[k] for k in ("data_value", "low_confidence_limit", "high_confidence_limit"))
        check(0 <= Decimal(lo) <= Decimal(value) <= Decimal(hi) <= 100,
              f"Invalid prevalence interval: {county}/{measure}")
        check(0 < int(row["totalpop18plus"]) <= int(row["totalpopulation"]),
              f"Invalid populations: {county}/{measure}")
        observations.append({
            "county_fips": county,
            "measure_id": measure,
            "release_year": CDC_RELEASE,
            "estimate_year": row["year"],
            "value_type": row["datavaluetypeid"],
            "prevalence_pct": value,
            "lower_ci_pct": lo,
            "upper_ci_pct": hi,
            "population_total": row["totalpopulation"],
            "population_adults": row["totalpop18plus"],
            "source_object_id": CDC_OBJECT_ID,
        })
    check(len(geographies) == 62 and len(keys) == 62 * len(MEASURES),
          "Expected five measures for each of the 62 New York counties")
    return list(geographies.values()), observations


def topic_summary(raw, source_url, title):
    matches = [
        doc for doc in ET.fromstring(raw).findall(".//document")
        if doc.get("url") == source_url
    ]
    check(len(matches) == 1, f"Expected one topic in NLM response: {source_url}")
    summary = matches[0].findtext("content[@name='FullSummary']")
    check(summary, f"Missing NLM topic summary: {source_url}")
    parser = SummaryTextParser()
    parser.feed(summary)
    parser.close()
    prose = parser.text()
    check(len(prose) >= 500, f"NLM topic summary unexpectedly short: {source_url}")
    return (
        f"{title}\n{source_url}\nSource: MedlinePlus, National Library of Medicine.\n"
        "\n" + prose
    ).encode("utf-8")


def raw_object_fields(root, object_id, relative_path, media_type, source_url,
                      source_version, retrieved_utc):
    content = (root / relative_path).read_bytes()
    return {
        "object_id": object_id, "relative_path": relative_path, "media_type": media_type,
        "source_url": source_url, "source_version": source_version,
        "retrieved_utc": retrieved_utc, "byte_count": len(content),
        "sha256": sha256(content).hexdigest(),
    }


def derive(root, retrieved_utc, *, fetch=False):
    source_date = datetime.fromisoformat(retrieved_utc).date().isoformat()
    if fetch:
        write_file(root, CDC_PATH, download(CDC_URL))
    geographies, observations = location_and_measure_rows((root / CDC_PATH).read_bytes())
    objects = [raw_object_fields(
        root, CDC_OBJECT_ID, CDC_PATH, "text/csv", CDC_URL,
        f"CDC PLACES {CDC_RELEASE} release", retrieved_utc,
    )]
    indicators = []
    documents = []
    for measure_id, (name, category, term, slug, title) in MEASURES.items():
        indicators.append({
            "measure_id": measure_id, "measure_name": name, "category": category,
            "unit": "percent",
        })
        doc_id = f"nlm-{slug}"
        source_url = f"https://medlineplus.gov/{slug}.html"
        version = f"MedlinePlus snapshot {source_date}"
        api_url = NLM_API + "?" + urlencode({
            "db": "healthTopics", "term": term, "retmax": 3,
        })
        xml_path = f"raw/nlm-medlineplus/{source_date}/{slug}.xml"
        text_path = f"documents/nlm-medlineplus/{source_date}/{slug}.txt"
        if fetch:
            write_file(root, xml_path, download(api_url))
        expected_text = topic_summary((root / xml_path).read_bytes(), source_url, title)
        if fetch:
            write_file(root, text_path, expected_text)
        check((root / text_path).read_bytes() == expected_text,
              f"Text object inconsistent with NLM source: {text_path}")
        objects.append(raw_object_fields(
            root, doc_id + "-xml", xml_path, "application/xml", api_url,
            version, retrieved_utc,
        ))
        objects.append(raw_object_fields(
            root, doc_id + "-txt", text_path, "text/plain; charset=utf-8",
            source_url, version, retrieved_utc,
        ))
        documents.append({
            "document_id": doc_id, "measure_id": measure_id, "title": title,
            "source_url": source_url, "source_version": version,
            "raw_object_id": doc_id + "-xml", "text_object_id": doc_id + "-txt",
        })
    tables = {
        "geographies": geographies, "indicators": indicators,
        "observations": observations, "documents": documents, "objects": objects,
    }
    files = [row["relative_path"] for row in objects]
    for table, rows in tables.items():
        path = f"curated/{table}.csv"
        expected_csv = csv_bytes(table, rows)
        if fetch:
            write_file(root, path, expected_csv)
        check((root / path).read_bytes() == expected_csv,
              f"Curated CSV inconsistent with source: {path}")
        files.append(path)
    manifest = "".join(
        f"{sha256((root / path).read_bytes()).hexdigest()}  {path}\n"
        for path in sorted(files)
    ).encode("utf-8")
    if fetch:
        write_file(root, "MANIFEST.sha256", manifest)
    check((root / "MANIFEST.sha256").read_bytes() == manifest, "Lake manifest differs")
    print(f"Verified {len(geographies)} counties, {len(indicators)} measures, "
          f"{len(observations)} observations, {len(documents)} topic documents, "
          f"and {len(files)} files.")


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("fetch", "verify"))
    parser.add_argument("--root", type=Path, help="Path to a lake snapshot")
    args = parser.parse_args()
    if args.action == "fetch":
        check(args.root, "fetch requires --root pointing to a new snapshot directory")
        args.root.mkdir(parents=True, exist_ok=True)
        outputs = ("raw", "documents", "curated", "MANIFEST.sha256")
        for name in outputs:
            check(not (args.root / name).exists(), f"Existing snapshot data: {args.root / name}")
        started = datetime.now(timezone.utc).replace(microsecond=0).isoformat()
        with TemporaryDirectory(prefix="collect-lake-", dir=args.root) as temp_dir:
            staging = Path(temp_dir)
            derive(staging, started, fetch=True)
            for name in outputs:
                (staging / name).rename(args.root / name)
    else:
        root = args.root or Path(__file__).resolve().parent
        with (root / "curated/objects.csv").open(encoding="utf-8", newline="") as file:
            row = next(csv.DictReader(file))
        derive(root, row["retrieved_utc"])


if __name__ == "__main__":
    main()
