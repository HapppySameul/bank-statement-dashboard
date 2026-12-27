#!/bin/bash
# From the repository root. Aggregate output only. Do not print financial input.
set -euo pipefail
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
swiftc -module-cache-path "$scratch/cache" -whole-module-optimization ios/StatementCore/*.swift \
    ios/Tests/CategoryReplay/main.swift -o "$scratch/replay"
python3 - <<'PY' | "$scratch/replay"
import csv
import json
from decimal import Decimal

with open("data/bank_transactions.csv", encoding="utf-8-sig") as history:
    reviewed = [
        dict(date=r["date"], account=r["account_id"], text=r["raw_description"],
             debit=Decimal(r["debit"] or "0") > 0, category=r["category"])
        for r in csv.DictReader(history) if r["review_status"] == "reviewed"
    ]
print(json.dumps(reviewed))
PY
