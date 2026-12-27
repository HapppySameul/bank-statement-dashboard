"""Local fixture selection only. Pipe directly to the native evaluator."""
import csv
import hashlib
import json
import re
import sys
import unicodedata
from collections import defaultdict
from pathlib import Path

def key(name):
    normal = unicodedata.normalize("NFKD", name.casefold())
    letters = "".join(ch for ch in normal if not unicodedata.combining(ch))
    return re.sub(r"[^a-z0-9]+", " ", letters).strip()

def unfamiliar(history):
    manual = sorted(r["date"] for r in history if r["review_status"] == "reviewed")
    boundary = manual[len(manual) // 2]
    excluded = {"", "card purchase", "paypal", "square", "card", "unknown", "eftpos", "unknown merchant"}
    excluded.update(key(r["merchant"]) for r in history if r["date"] >= boundary or
                    r["review_status"] == "reviewed" or r["category_source"] != "merchant_alias")
    candidates = [r for r in history if r["category_source"] == "merchant_alias" and
                  r["review_status"] == "auto" and r["kind"] == "expense" and key(r["merchant"]) not in excluded]
    labels = defaultdict(set)
    for record in candidates:
        labels[key(record["merchant"])].add(record["category"])
    return [r for r in candidates if len(labels[key(r["merchant"])]) == 1]

def examples(source):
    if source == "fictional":
        with Path(__file__).with_name("unseen.tsv").open(encoding="utf-8") as fixture:
            return [dict(description=name, category=cat, debit=sign=="-", group=idx)
                    for idx, (cat, sign, name) in enumerate(csv.reader(fixture, delimiter="\t"))]
    with open("data/bank_transactions.csv", encoding="utf-8-sig") as file:
        history = list(csv.DictReader(file))
    if source == "workload":
        return [dict(description=row["raw_description"], category="", debit=float(row["debit"] or 0) > 0, group=i)
                for i, row in enumerate(history)]
    if source == "unseen":
        rows = unfamiliar(history)
        digest = hashlib.sha256(json.dumps(sorted(r["transaction_id"] for r in rows)).encode()).hexdigest()
        print("Local reference fingerprint", digest[:14], file=sys.stderr)
    elif source == "corrections":
        rows = [r for r in history if r["review_status"] == "reviewed"]
    else:
        raise ValueError("Unknown cohort")
    groups = {}
    return [dict(description=r["raw_description"], category=r["category"], debit=float(r["debit"] or "0") > 0,
                 group=groups.setdefault(key(r["merchant"]),len(groups))) for r in rows]

if __name__ == "__main__":
    if sys.stdout.isatty():
        sys.exit("Pipe input to the native evaluator using run.sh.")
    print(json.dumps(examples(sys.argv[1])))
