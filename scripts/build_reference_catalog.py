#!/usr/bin/env python3
"""Builds MusicLibrary.swiftpm/Sources/Resources/ReferenceCatalog.tsv from Wikidata.

Wikidata's data is CC0 (public domain), so the result can ship in the app.
The catalogue holds composers of classical, church and choral music and their
best-known works, and is kept under a size budget (5 MB by default).

Usage:  python3 scripts/build_reference_catalog.py [--max-bytes 5000000]

Output format (see ReferenceCatalog.swift):
    C <tab> Surname <tab> Forenames <tab> Years <tab> Other surnames (;)
    W <tab> Composer row number <tab> Title <tab> Catalogue <tab> Other titles (;)
"""

import argparse
import csv
import io
import os
import re
import sys
import time
import urllib.parse
import urllib.request

ENDPOINT = "https://query.wikidata.org/sparql"
USER_AGENT = "SheetMusicReferenceCatalogBuilder/1.0 (offline build script; one request at a time)"
OUTPUT = os.path.join(os.path.dirname(__file__), "..", "MusicLibrary.swiftpm", "Sources", "Resources", "ReferenceCatalog.tsv")

# Composers born from 1900 on are only kept if not tagged with popular genres
# or occupations (their "works" are mostly pop songs).
POPULAR = (
    "wd:Q37073 wd:Q11399 wd:Q8341 wd:Q11366 wd:Q131578 wd:Q484641 wd:Q9778 wd:Q11401 wd:Q83440 "
    "wd:Q131272 wd:Q45981 wd:Q187760 wd:Q850412 wd:Q9759 wd:Q83270 wd:Q105527 wd:Q183504 wd:Q186472 "
    "wd:Q49451 wd:Q1298934 wd:Q1413570 wd:Q205049 wd:Q1062400 wd:Q38848 wd:Q3071 wd:Q188450"
)
POPULAR_JOBS = "wd:Q488205 wd:Q2252262 wd:Q130857 wd:Q183945 wd:Q753110 wd:Q177220"

# Catalogues whose numbers need a prefix (Wikidata stores only the number).
CATALOGUE_PREFIXES = {
    "Bach-Werke-Verzeichnis": "BWV", "Ryom-Verzeichnis": "RV", "Köchel catalogue": "K.",
    "Köchel catalogue (6th edition)": "K.", "Deutsch catalogue": "D.", "Hoboken-Verzeichnis": "Hob.",
    "Händel-Werke-Verzeichnis": "HWV", "Wagner-Werk-Verzeichnis": "WWV",
    "Richard-Strauss-Werkverzeichnis": "TrV", "Buxtehude-Werke-Verzeichnis": "BuxWV",
    "Schütz-Werke-Verzeichnis": "SWV", "Telemann-Werke-Verzeichnis": "TWV", "Wotquenne's Catalogue": "Wq.",
    "Mendelssohn-Werkverzeichnis": "MWV", "Zimmerman catalogue": "Z.",
}

CATALOGUE_IN_TITLE = re.compile(
    r"[,(]?\s*\b(BWV|BuxWV|HWV|RV|SWV|TWV|WoO|KV|K\.|D\.|Hob\.|Op\.|op\.|Z\.|WAB|MWV|WWV|TrV|FP|Sz\.|Wq\.)\s*"
    r"([IVXLC]+[a-z]?:\s*\d+[a-z]?|\d+[a-z]?(?:\s*(?:No|Nr)\.?\s*\d+[a-z]?)?)\)?\s*$")


CACHE_DIR = None


def query(sparql, retries=4):
    """Runs a query, with a disk cache so an interrupted build can resume."""
    import hashlib
    import json
    cache_file = None
    if CACHE_DIR:
        cache_file = os.path.join(CACHE_DIR, hashlib.sha1(sparql.encode()).hexdigest() + ".json")
        if os.path.exists(cache_file):
            with open(cache_file, encoding="utf-8") as handle:
                return json.load(handle)
    rows = _query(sparql, retries)
    if cache_file:
        with open(cache_file, "w", encoding="utf-8") as handle:
            json.dump(rows, handle)
    time.sleep(2)  # Be polite to the public endpoint.
    return rows


def _query(sparql, retries):
    data = urllib.parse.urlencode({"query": sparql}).encode()
    request = urllib.request.Request(ENDPOINT, data=data, headers={
        "Accept": "text/csv", "User-Agent": USER_AGENT, "Content-Type": "application/x-www-form-urlencoded"})
    for attempt in range(retries):
        try:
            with urllib.request.urlopen(request, timeout=300) as response:
                return list(csv.DictReader(io.StringIO(response.read().decode("utf-8"))))
        except Exception as error:  # timeouts and throttling: wait and retry
            print(f"  retry {attempt + 1}: {error}", file=sys.stderr)
            time.sleep(15 * (attempt + 1))
    raise RuntimeError("Wikidata query failed")


def composer_filter(start, end):
    return f"""
      ?c wdt:P569 ?born . FILTER(YEAR(?born) >= {start} && YEAR(?born) < {end})
      ?c wdt:P31 wd:Q5 ."""


def is_popular(row):
    """Composers tagged with popular genres or occupations (checked here, not in
    the query, which would be too slow for Wikidata)."""
    popular = {f"http://www.wikidata.org/entity/{q[3:]}" for q in (POPULAR + " " + POPULAR_JOBS).split()}
    tags = set((row.get("genres") or "").split("|")) | set((row.get("jobs") or "").split("|"))
    return bool(tags & popular)


def composers(start, end):
    if start >= 1900:
        rows = query(f"""
        SELECT ?c ?label ?family ?born ?died ?links
               (GROUP_CONCAT(DISTINCT ?g; separator="|") AS ?genres) (GROUP_CONCAT(DISTINCT ?j; separator="|") AS ?jobs) WHERE {{
          ?c wdt:P106 wd:Q36834 . {composer_filter(start, end)}
          ?c wikibase:sitelinks ?links FILTER(?links >= 4)
          ?c rdfs:label ?label FILTER(LANG(?label) = "en")
          OPTIONAL {{ ?c wdt:P570 ?died }}
          OPTIONAL {{ ?c wdt:P734 ?f . ?f rdfs:label ?family FILTER(LANG(?family) = "en") }}
          OPTIONAL {{ ?c wdt:P136 ?g }}
          OPTIONAL {{ ?c wdt:P106 ?j }}
        }} GROUP BY ?c ?label ?family ?born ?died ?links""")
        return [row for row in rows if not is_popular(row)]
    return query(f"""
    SELECT ?c ?label ?family ?born ?died ?links (GROUP_CONCAT(DISTINCT ?alt; separator="|") AS ?alts) WHERE {{
      ?c wdt:P106 wd:Q36834 . {composer_filter(start, end)}
      ?c rdfs:label ?label FILTER(LANG(?label) = "en")
      ?c wikibase:sitelinks ?links FILTER(?links >= 4)
      OPTIONAL {{ ?c wdt:P570 ?died }}
      OPTIONAL {{ ?c wdt:P734 ?f . ?f rdfs:label ?family FILTER(LANG(?family) = "en") }}
      OPTIONAL {{ ?c skos:altLabel ?alt FILTER(LANG(?alt) IN ("en", "de")) }}
    }} GROUP BY ?c ?label ?family ?born ?died ?links""")


def works(start, end, people):
    """Works by composers born in [start, end). A range that times out is split in
    two; a single year that still times out is fetched one composer at a time."""
    try:
        return query(_works_query(start, end), retries=2)
    except RuntimeError:
        if end - start > 1:
            middle = (start + end) // 2
            print(f"  splitting works {start}-{end}", file=sys.stderr)
            return works(start, middle, people) + works(middle, end, people)
    rows = []
    born = [qid for qid, person in people.items() if person["years"][:4] == str(start)]
    print(f"  works {start}: {len(born)} composers one at a time", file=sys.stderr)
    for qid in born:
        rows += query(_works_query(start, end, composer=qid.rsplit("/", 1)[-1]), retries=4)
    return rows


def _works_query(start, end, composer=None):
    # Kept byte-identical to earlier builds when no composer is given, so cached results are reused.
    who = f"VALUES ?c {{ wd:{composer} }} " if composer else ""
    return (f"""
    SELECT ?w ?label ?c ?links ?code ?catLabel (GROUP_CONCAT(DISTINCT ?alt; separator="|") AS ?alts) WHERE {{
      {who}?w wdt:P86 ?c . ?c wdt:P106 wd:Q36834 . {composer_filter(start, end)}
      ?c wikibase:sitelinks ?clinks FILTER(?clinks >= 4)
      ?w rdfs:label ?label FILTER(LANG(?label) = "en")
      ?w wikibase:sitelinks ?links
      FILTER NOT EXISTS {{ ?w wdt:P31 ?t . VALUES ?t {{ wd:Q134556 wd:Q482994 wd:Q169930 }} }}
      OPTIONAL {{ ?w p:P528 ?st . ?st ps:P528 ?code . OPTIONAL {{ ?st pq:P972 ?cat . ?cat rdfs:label ?catLabel FILTER(LANG(?catLabel) = "en") }} }}
      OPTIONAL {{ ?w skos:altLabel ?alt FILTER(LANG(?alt) = "en") }}
    }} GROUP BY ?w ?label ?c ?links ?code ?catLabel""")


def add_person(people, row):
    surname, forenames = split_name(clean(row["label"]), clean(row.get("family")))
    if not surname or len(surname) < 2:
        return
    # Someone with two family names ("Vaughan Williams") comes back once per name:
    # keep the longest that the name ends with.
    existing = people.get(row["c"])
    if existing:
        label = re.sub(r"\s*\(.*?\)\s*", " ", clean(row["label"])).strip()
        for combined in (f"{existing['surname']} {surname}", f"{surname} {existing['surname']}"):
            if label.endswith(" " + combined):
                surname, forenames = combined, label[: -len(combined)].strip()
                break
        else:
            if len(existing["surname"]) > len(surname):
                return
    others = set()
    for alt in (row.get("alts") or "").split("|"):
        alt_surname, _ = split_name(clean(alt), "")
        if alt_surname and alt_surname.lower() != surname.lower() and len(alt_surname) > 3:
            others.add(alt_surname)
    # "Vaughan-Williams" among the other names, with "Ralph Vaughan Williams" as the
    # name: the surname is "Vaughan Williams".
    name = re.sub(r"\s*\(.*?\)\s*", " ", clean(row["label"])).strip()
    for other in sorted(others):
        spaced = other.replace("-", " ")
        if "-" in other and spaced.endswith(surname) and spaced != surname and name.endswith(" " + spaced):
            surname, forenames = spaced, name[: -len(spaced)].strip()
            others.discard(other)
            break
    born, died = year(row.get("born")), year(row.get("died"))
    people[row["c"]] = {
        "surname": surname, "forenames": forenames, "years": f"{born}–{died}" if died else born,
        "others": sorted(others)[:4], "links": int(row.get("links") or 0),
    }


def composer_details(qids):
    """Details of specific composers, for those a range query left out."""
    values = " ".join("wd:" + qid.rsplit("/", 1)[-1] for qid in qids)
    return query(f"""
    SELECT ?c ?label ?family ?born ?died ?links (GROUP_CONCAT(DISTINCT ?alt; separator="|") AS ?alts)
           (GROUP_CONCAT(DISTINCT ?g; separator="|") AS ?genres) (GROUP_CONCAT(DISTINCT ?j; separator="|") AS ?jobs) WHERE {{
      VALUES ?c {{ {values} }}
      # Many names now only have a "mul" (all languages) label, not an English one.
      OPTIONAL {{ ?c rdfs:label ?en FILTER(LANG(?en) = "en") }}
      OPTIONAL {{ ?c rdfs:label ?mul FILTER(LANG(?mul) = "mul") }}
      BIND(COALESCE(?en, ?mul) AS ?label) FILTER(BOUND(?label))
      OPTIONAL {{ ?c wdt:P569 ?born }}
      OPTIONAL {{ ?c wdt:P570 ?died }}
      OPTIONAL {{ ?c wikibase:sitelinks ?links }}
      OPTIONAL {{ ?c wdt:P734 ?f . OPTIONAL {{ ?f rdfs:label ?fen FILTER(LANG(?fen) = "en") }}
                 OPTIONAL {{ ?f rdfs:label ?fmul FILTER(LANG(?fmul) = "mul") }} BIND(COALESCE(?fen, ?fmul) AS ?family) }}
      OPTIONAL {{ ?c skos:altLabel ?alt FILTER(LANG(?alt) IN ("en", "de", "mul")) }}
      OPTIONAL {{ ?c wdt:P136 ?g }}
      OPTIONAL {{ ?c wdt:P106 ?j }}
    }} GROUP BY ?c ?label ?family ?born ?died ?links""")


def year(value):
    match = re.match(r"-?(\d{3,4})", value or "")
    return match.group(1) if match else ""


def split_name(label, family):
    label = re.sub(r"\s*\(.*?\)\s*", " ", label).strip()
    if family and label.endswith(family):
        return family, label[: -len(family)].strip()
    parts = label.split()
    if not parts:
        return "", ""
    if len(parts) == 1:
        return parts[0], ""
    # "Ludwig van Beethoven": particles stay with the forenames in the library's style.
    return parts[-1], " ".join(parts[:-1])


def clean(text):
    return re.sub(r"[\t\n\r]+", " ", text or "").strip()


def catalogue_for(title, code, catalogue):
    match = CATALOGUE_IN_TITLE.search(title)
    if match:
        prefix = match.group(1)
        prefix = {"op.": "Op.", "KV": "K."}.get(prefix, prefix)
        return title[: match.start()].strip(" ,"), f"{prefix} {match.group(2)}".replace("  ", " ")
    prefix = CATALOGUE_PREFIXES.get(catalogue or "")
    if prefix and code and re.match(r"^\d", code):
        return title, f"{prefix} {code}"
    return title, ""


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--max-bytes", type=int, default=5_000_000)
    parser.add_argument("--output", default=OUTPUT)
    parser.add_argument("--cache", default=os.path.join("/tmp", "reference-catalog-cache"),
                        help="folder for cached query results, so a rerun resumes")
    args = parser.parse_args()
    global CACHE_DIR
    CACHE_DIR = args.cache
    os.makedirs(CACHE_DIR, exist_ok=True)

    # Small ranges keep each query under the endpoint's time limit.
    ranges = ([(1000, 1500), (1500, 1600)] + [(year, year + 10) for year in range(1600, 1900, 10)]
              + [(year, year + 5) for year in range(1900, 2010, 5)])

    people = {}
    for start, end in ranges:
        rows = composers(start, end)
        print(f"composers {start}-{end}: {len(rows)}", file=sys.stderr)
        for row in rows:
            add_person(people, row)

    work_rows = []
    for start, end in ranges:
        rows = works(start, end, people)
        print(f"works {start}-{end}: {len(rows)}", file=sys.stderr)
        work_rows += rows

    # Wikidata sometimes returns a composer list with people missing (Stanford
    # once went missing from the 1850s). Fetch anyone whose works came back but
    # who isn't in the lists.
    missing = sorted({row["c"] for row in work_rows} - set(people))
    print(f"rescuing {len(missing)} composers missing from the lists", file=sys.stderr)
    for start in range(0, len(missing), 150):
        for row in composer_details(missing[start:start + 150]):
            if int(year(row.get("born")) or 0) >= 1900 and is_popular(row):
                continue
            add_person(people, row)

    pieces = {}
    for row in work_rows:
        if row["c"] not in people:
            continue
        title, catalogue = catalogue_for(clean(row["label"]), clean(row.get("code")), clean(row.get("catLabel")))
        if len(title) < 3 or re.match(r"^Q\d+$", title):
            continue
        key = row["w"]
        links = int(row["links"] or 0)
        existing = pieces.get(key)
        if existing and (existing["catalogue"] or not catalogue):
            continue
        others = [clean(a) for a in (row.get("alts") or "").split("|") if clean(a) and clean(a) != title][:3]
        pieces[key] = {"composer": row["c"], "title": title, "catalogue": catalogue,
                       "others": others, "links": links}

    # Most-linked works first, until the size budget is used.
    used_composers = sorted(people, key=lambda c: (-people[c]["links"], people[c]["surname"]))
    index = {c: i for i, c in enumerate(used_composers)}
    lines = [
        "\t".join(["C", people[c]["surname"], people[c]["forenames"], people[c]["years"], ";".join(people[c]["others"])])
        for c in used_composers
    ]
    size = sum(len(line.encode()) + 1 for line in lines)
    work_lines = []
    for work in sorted(pieces.values(), key=lambda w: (-w["links"] - (2 if w["catalogue"] else 0), w["title"])):
        line = "\t".join(["W", str(index[work["composer"]]), work["title"], work["catalogue"], ";".join(work["others"])])
        size += len(line.encode()) + 1
        if size > args.max_bytes:
            break
        work_lines.append(line)
    work_lines.sort(key=lambda line: (int(line.split("\t")[1]), line.split("\t")[2].lower()))

    os.makedirs(os.path.dirname(args.output), exist_ok=True)
    with open(args.output, "w", encoding="utf-8") as handle:
        handle.write("\n".join(lines + work_lines) + "\n")
    print(f"wrote {len(lines)} composers and {len(work_lines)} works ({size} bytes) to {args.output}", file=sys.stderr)


if __name__ == "__main__":
    main()
