#!/usr/bin/env bash
# The lxml case study (paper Section 6) on this machine: 5 timing runs, then 5 runs
# each of 16 threads on one shared tree and on private trees with the GIL forced off.
#   cloud/lxml_case.sh results/aws/py3.14.8/compat_lxml_case.txt
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=${1:?usage: cloud/lxml_case.sh <output file>}
VENV=$(mktemp -d)/venv
uv venv -q -p 3.14.8t "$VENV"
uv pip install -q -p "$VENV/bin/python" --only-binary :all: lxml==6.1.3
PY=$VENV/bin/python
: > "$OUT"
for r in 1 2 3 4 5; do "$PY" -I compat_lxml_case.py cost >> "$OUT"; done
for mode in shared private; do
  for r in 1 2 3 4 5; do
    rc=0; "$PY" -I -X gil=0 compat_lxml_case.py crash "$mode" >/dev/null 2>&1 || rc=$?
    echo "crash $mode run $r exit=$rc" >> "$OUT"
  done
done
cat "$OUT"
