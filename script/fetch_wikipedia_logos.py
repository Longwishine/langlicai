#!/usr/bin/env python3
import json
import re
import time
import urllib.parse
import urllib.request
import urllib.error
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CATALOG = ROOT / "Sources/MacPortfolioDashboard/Support/StockTokenCatalog.swift"
LOGO_DIR = ROOT / "Sources/MacPortfolioDashboard/Resources/Logos"


def request_json(url, retries=4):
    request = urllib.request.Request(
        url,
        headers={
            "User-Agent": "MacPortfolioDashboard/1.0 (local portfolio app)",
            "Accept": "application/json",
        },
    )
    for attempt in range(retries):
        try:
            with urllib.request.urlopen(request, timeout=20) as response:
                return json.loads(response.read().decode("utf-8"))
        except urllib.error.HTTPError as error:
            if error.code == 429 and attempt < retries - 1:
                time.sleep(8 * (attempt + 1))
                continue
            raise


def wikidata_search(name):
    query = urllib.parse.urlencode(
        {
            "action": "wbsearchentities",
            "format": "json",
            "language": "zh",
            "uselang": "zh",
            "type": "item",
            "limit": "1",
            "search": name,
        }
    )
    data = request_json(f"https://www.wikidata.org/w/api.php?{query}")
    results = data.get("search", [])
    return results[0]["id"] if results else None


def english_label_for_qid(qid):
    query = urllib.parse.urlencode(
        {
            "action": "wbgetentities",
            "format": "json",
            "ids": qid,
            "props": "labels",
            "languages": "en|zh",
        }
    )
    data = request_json(f"https://www.wikidata.org/w/api.php?{query}")
    labels = data.get("entities", {}).get(qid, {}).get("labels", {})
    return labels.get("en", {}).get("value")


def logo_filename_for_qid(qid):
    query = urllib.parse.urlencode(
        {
            "action": "wbgetentities",
            "format": "json",
            "ids": qid,
            "props": "claims",
        }
    )
    data = request_json(f"https://www.wikidata.org/w/api.php?{query}")
    claims = data.get("entities", {}).get(qid, {}).get("claims", {})
    for claim in claims.get("P154", []):
        value = (
            claim.get("mainsnak", {})
            .get("datavalue", {})
            .get("value")
        )
        if isinstance(value, str) and value:
            return value
    return None


def commons_logo_search(terms):
    accepted_markers = ("logo", "wordmark", "logotype")
    rejected_markers = ("building", "office", "headquarter", "store", "branch", "mascot", "pdf", "djvu")
    for term in terms:
        comparable_term = term.lower().replace("group", "").replace("company", "").strip()
        term_tokens = [token for token in re.split(r"[^a-z0-9]+", comparable_term) if len(token) >= 4]
        query = urllib.parse.urlencode(
            {
                "action": "query",
                "format": "json",
                "list": "search",
                "srnamespace": "6",
                "srlimit": "10",
                "srsearch": f"{term} logo",
            }
        )
        data = request_json(f"https://commons.wikimedia.org/w/api.php?{query}")
        for item in data.get("query", {}).get("search", []):
            title = item.get("title", "")
            lower = title.lower()
            if not any(marker in lower for marker in accepted_markers):
                continue
            if any(marker in lower for marker in rejected_markers):
                continue
            if term_tokens and not any(token in lower for token in term_tokens):
                continue
            return title.removeprefix("File:")
    return None


def commons_image_url(filename):
    query = urllib.parse.urlencode(
        {
            "action": "query",
            "format": "json",
            "titles": f"File:{filename}",
            "prop": "imageinfo",
            "iiprop": "url",
            "iiurlwidth": "240",
        }
    )
    data = request_json(f"https://commons.wikimedia.org/w/api.php?{query}")
    pages = data.get("query", {}).get("pages", {})
    for page in pages.values():
        infos = page.get("imageinfo", [])
        if infos:
            return infos[0].get("thumburl") or infos[0].get("url")
    return None


def commons_redirect_url(filename):
    return "https://commons.wikimedia.org/wiki/Special:Redirect/file/" + urllib.parse.quote(filename.replace(" ", "_"))


def catalog_symbols_and_names():
    text = CATALOG.read_text(encoding="utf-8")
    return re.findall(r'"((?:HK)?\d{5,6})": TokenProfile\(quoteSymbol: "(?:HK)?\d{5,6}", name: "([^"]+)"', text)


def download(url, symbol):
    suffix = Path(urllib.parse.urlparse(url).path).suffix.lower()
    if suffix not in {".png", ".jpg", ".jpeg", ".svg", ".webp"}:
        suffix = ".png"
    target = LOGO_DIR / f"logo-{symbol.lower()}{suffix}"
    request = urllib.request.Request(url, headers={"User-Agent": "MacPortfolioDashboard/1.0"})
    with urllib.request.urlopen(request, timeout=30) as response:
        target.write_bytes(response.read())
    return target


def main():
    LOGO_DIR.mkdir(parents=True, exist_ok=True)
    manifest_path = LOGO_DIR / "wikipedia-logo-manifest.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8")) if manifest_path.exists() else []
    saved_symbols = {item["symbol"] for item in manifest}
    for symbol, name in catalog_symbols_and_names():
        if symbol in saved_symbols:
            continue
        try:
            qid = wikidata_search(name)
            filename = logo_filename_for_qid(qid) if qid else None
            if filename is None:
                english_label = english_label_for_qid(qid) if qid else None
                terms = [name]
                if english_label and english_label != name:
                    terms.append(english_label)
                filename = commons_logo_search(terms)
            url = commons_redirect_url(filename) if filename else None
            if url:
                path = download(url, symbol)
                manifest.append({"symbol": symbol, "name": name, "qid": qid, "commons": filename, "file": str(path.name)})
                manifest_path.write_text(
                    json.dumps(manifest, ensure_ascii=False, indent=2),
                    encoding="utf-8",
                )
                print(f"saved {symbol} {name} -> {path.name}")
            else:
                print(f"missing {symbol} {name}")
        except Exception as error:
            print(f"failed {symbol} {name}: {error}")
        time.sleep(1.8)
    manifest_path.write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2),
        encoding="utf-8",
    )


if __name__ == "__main__":
    main()
