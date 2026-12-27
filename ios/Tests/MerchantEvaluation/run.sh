#!/bin/bash
# Run from the repository root. Input is local and no statement is updated.
set -euo pipefail
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
engine=ios/StatementCore
cohorts=(fictional)
if [[ -f data/bank_transactions.csv ]]; then
    cohorts+=(corrections unseen)
fi
qa=ios/Tests/MerchantEvaluation
swiftc -module-cache-path "$scratch/cache" -whole-module-optimization "$engine"/*.swift "$qa/main.swift" -o "$scratch/test"
for test in "${cohorts[@]}"; do
    echo "$test"
    python3 "$qa/input.py" "$test" | "$scratch/test"
done
if [[ -f data/bank_transactions.csv ]]; then
    python3 "$qa/input.py" workload | "$scratch/test" --workload
fi
