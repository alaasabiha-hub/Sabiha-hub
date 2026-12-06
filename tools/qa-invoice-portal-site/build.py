#!/usr/bin/env python3
"""Prepare a Cloudflare Pages direct-upload bundle for isolated QA invoices."""

from __future__ import annotations

import argparse
import json
import re
import shutil
import zipfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
SITE = Path(__file__).resolve().parent
DEFAULT_CONFIG = Path.home() / "Desktop" / "Sabiha Hub QA Password Reset Upload" / "config.js"
DEFAULT_OUTPUT = Path.home() / "Desktop" / "Sabiha Hub QA Invoice Portal Upload"
EXPECTED_URL = "https://aspijgoujajgyfgvdcav.supabase.co"
EXPECTED_PAGES_HOST = "sabiha-hub-qa-invoices.pages.dev"


def read_public_qa_config(source: Path) -> dict[str, str]:
    raw = source.read_text(encoding="utf-8")
    match = re.fullmatch(
        r"\s*window\.SABIHA_RECOVERY_CONFIG\s*=\s*(\{.*\})\s*;?\s*",
        raw,
        re.DOTALL,
    )
    if not match:
        raise SystemExit("The existing public QA configuration is not recognized.")
    config = json.loads(match.group(1))
    if config.get("supabaseUrl") != EXPECTED_URL:
        raise SystemExit("Refusing to prepare a bundle for a non-QA Supabase project.")
    key = config.get("publishableKey", "")
    if not isinstance(key, str) or not key.startswith("sb_publishable_"):
        raise SystemExit("A publishable QA key is required; secret keys are rejected.")
    return {"supabaseUrl": EXPECTED_URL, "publishableKey": key}


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--config", type=Path, default=DEFAULT_CONFIG)
    parser.add_argument("--out", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--host", default=EXPECTED_PAGES_HOST)
    args = parser.parse_args()
    if args.host != EXPECTED_PAGES_HOST:
        raise SystemExit("Only the dedicated QA invoice Pages host is allowed.")

    config = read_public_qa_config(args.config)
    if args.out.exists():
        shutil.rmtree(args.out)
    args.out.mkdir(parents=True)
    for name in ("index.html", "styles.css", "portal.js", "_headers"):
        shutil.copy2(SITE / name, args.out / name)
    shutil.copy2(ROOT / "assets" / "sabiha_brand_approved.png", args.out / "sabiha-logo.png")
    (args.out / "config.js").write_text(
        "window.SABIHA_INVOICE_CONFIG = "
        + json.dumps(config, separators=(",", ":"))
        + ";\n",
        encoding="utf-8",
    )

    archive = args.out.with_suffix(".zip")
    archive.unlink(missing_ok=True)
    with zipfile.ZipFile(archive, "w", compression=zipfile.ZIP_DEFLATED) as bundle:
        for path in sorted(args.out.rglob("*")):
            if path.is_file():
                bundle.write(path, path.relative_to(args.out))
    print(f"Prepared isolated QA Pages upload at: {archive}")
    print(f"Expected Pages host: {args.host}")
    print("Only the QA Supabase URL and publishable key are included.")


if __name__ == "__main__":
    main()
