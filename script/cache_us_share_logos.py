#!/usr/bin/env python3
"""Freeze a volume-ranked US stock logo reserve, without changing token pools.

Input is Nasdaq's public screener download JSON. The source does not always
publish an as-of value, so the manifest distinguishes capture time from market
date. Existing/vector artwork wins; missing emblems are cached from public logo
providers and are decoded/visually reviewed before release.
"""
import argparse
import concurrent.futures
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tempfile
from datetime import datetime, timezone

ROOT = Path(__file__).resolve().parents[1]
RESOURCES = ROOT / "Sources/MacPortfolioDashboard/Resources"
ALIASES = {"GOOGL": "GOOG", "NIO": "HK09866"}
MANIFEST = RESOURCES / "ShareLogos" / "us-volume-top100.json"
PROVENANCE = {entry["symbol"]: entry.get("source") for entry in
              (json.loads(MANIFEST.read_text())["entries"] if MANIFEST.exists() else [])}
PROVENANCE.update({
    "BFLR": "https://d1io3yog0oux5.cloudfront.net/_3047e5b3ad99945c824f4018f06c470e/fingermotion/db/3620/34137/image.svg",
    "NXAT": "https://images.squarespace-cdn.com/content/v1/685420e70d2d0338fb7a0d7c/45e525d8-8575-4a6f-85c8-2eded9bd8ff9/favicon.ico",
    "BGLC": "https://www.bionexusgenelab.com/assets/bglc-logo.svg",
    "SKHY": "https://d18r0a86za96sg.cloudfront.net/wp-content/uploads/2026/06/16103701/SK-hynix_CI-Corporate-Identity.jpg",
    "STLA": "https://www.stellantis.com/content/dam/stellantis-corporate/assets/stell-logo-blue.svg",
    "IREN": "https://iren.com/icons/logo.svg",
    "ALGS": "https://aligos.com/wp-content/uploads/2024/07/aligos_logo.png",
})


def is_stock(row):
    name = row["name"]
    return (
        re.search(r"Common Stock|Common Shares|Ordinary Shares|American Depositary|Capital Stock|Subordinate Voting", name, re.I)
        and not re.search(r"Preferred|Warrant|Rights|Units|\bETF\b|\bETN\b|\bFund\b", name, re.I)
        and re.fullmatch(r"[A-Z]+(?:[.-][A-Z])?", row["symbol"])
    )


def existing(symbol):
    for candidate in [symbol, ALIASES.get(symbol)]:
        if not candidate:
            continue
        for directory, prefix in [("ShareLogos", "share-logo"), ("Logos", "logo")]:
            for ext in ["svg", "pdf", "png", "jpg", "jpeg", "webp", "ico"]:
                path = RESOURCES / directory / f"{prefix}-{candidate.lower()}.{ext}"
                if path.exists():
                    return path


def cache(row):
    symbol = row["symbol"]
    path = existing(symbol)
    source = PROVENANCE.get(symbol) or "existing bundled artwork"
    if not path:
        urls = [
            f"https://financialmodelingprep.com/image-stock/{symbol}.png",
            f"https://companiesmarketcap.com/img/company-logos/256/{symbol}.png",
        ]
        for url in urls:
            with tempfile.TemporaryDirectory(prefix="langlicai-logo-") as temporary:
                image = Path(temporary) / "logo.png"
                result = subprocess.run(["curl", "-sSL", "--fail", "--max-time", "20", url, "-o", str(image)], capture_output=True)
                if result.returncode or not image.exists():
                    continue
                data = image.read_bytes()
                if not data.startswith(b"\x89PNG\r\n\x1a\n") or len(data) < 200:
                    continue
                path = RESOURCES / "ShareLogos" / f"share-logo-{symbol.lower()}.png"
                path.write_bytes(data)
                source = url
                break
    if not path:
        return {"symbol": symbol, "name": row["name"], "error": "No verified image download"}
    return {
        "symbol": symbol, "name": row["name"], "volume": int(row["volume"].replace(",", "") or 0),
        "file": str(path.relative_to(RESOURCES)), "source": source,
        "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("snapshot", type=Path)
    args = parser.parse_args()
    data = json.loads(args.snapshot.read_text())["data"]
    rows = sorted(filter(is_stock, data["rows"]), key=lambda row: int(row["volume"].replace(",", "") or 0), reverse=True)[:100]
    if len(rows) != 100:
        raise SystemExit("Source did not contain 100 eligible US stocks")
    with concurrent.futures.ThreadPoolExecutor(max_workers=6) as executor:
        entries = list(executor.map(cache, rows))
    for rank, entry in enumerate(entries, 1):
        entry["rank"] = rank
    manifest = {
        "capturedAt": datetime.now(timezone.utc).isoformat(),
        "marketAsOf": data.get("asOf"),
        "rankingSource": "https://api.nasdaq.com/api/screener/stocks?tableonly=true&limit=0&download=true",
        "rankingSnapshotSHA256": hashlib.sha256(args.snapshot.read_bytes()).hexdigest(),
        "scope": "Top 100 US-listed common/ordinary/ADR equities by screener volume; excludes ETFs, funds, preferreds, warrants, rights and units. Not a token pool.",
        "entries": entries,
    }
    MANIFEST.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n")
    failures = [entry for entry in entries if "error" in entry]
    print(json.dumps({"covered": 100 - len(failures), "failed": failures}, ensure_ascii=False))
    if failures:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
