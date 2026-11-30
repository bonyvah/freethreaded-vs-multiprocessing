#!/usr/bin/env bash
# Full rerun of every timed experiment on this machine, for each Python version,
# into results/<label>/py<version>/. The same script runs on a laptop and on a
# cloud server.
#
#   ./reproduce.sh laptop2           # results/laptop2/py3.14/..., results/laptop2/py3.15/...
#   ./reproduce.sh aws
#
# Knobs (environment variables):
#   VERSIONS="3.14 3.15"   Python versions; each runs as PYVER and PYVER+t
#   EXPS="..."             experiments (names as in run_all.sh); default: all timed ones
#   REPEATS, MAXW          passed to run_all.sh
#
# Not included: compat.py (library compatibility). It depends on PyPI, not on the
# machine, so the laptop results stand.
#
# If the run stops (SSH drop, reboot), run the same command again: experiments
# that already have a complete CSV in the output folder are skipped.
set -euo pipefail
cd "$(dirname "$0")"

LABEL=${1:?usage: ./reproduce.sh <label>   e.g. laptop2 or aws}
VERSIONS=${VERSIONS:-3.14 3.15}
EXPS=${EXPS:-buildconfig primes bigdata bigdata_repeat shared shared_lists tiny tiny_batched slowdown scancost forkfaults memcheck}
OUT=results/$LABEL

# --- checks before spending hours ------------------------------------------
command -v uv >/dev/null || { echo "uv not found: curl -LsSf https://astral.sh/uv/install.sh | sh"; exit 1; }
uv python install 3.14 >/dev/null
PY=$(uv python find 3.14)
# memwatch.py needs a systemd user session with the memory controller (cgroup v2)
row=$("$PY" -I memwatch.py -- "$PY" -I -c 'print("x")' 2>&1) || {
  echo "memwatch.py failed: $row"
  echo "Needs 'systemd-run --user' (log in over SSH, or: sudo loginctl enable-linger \$USER)"
  exit 1
}
[[ $row == x,* ]] || { echo "memwatch.py gave unexpected output: $row"; exit 1; }

mkdir -p "$OUT"

# --- describe the machine, once ---------------------------------------------
if [ ! -f "$OUT/machine.txt" ]; then
  {
    echo "date: $(date -Is)"
    echo "commit: $(git rev-parse HEAD 2>/dev/null || echo none)$(git diff --quiet 2>/dev/null || echo ' (with uncommitted changes)')"
    echo "kernel: $(uname -r)"
    grep -m1 PRETTY_NAME /etc/os-release || true
    # AWS instance type, if on EC2 (IMDSv2; times out at once elsewhere)
    tok=$(curl -s -m 1 -X PUT http://169.254.169.254/latest/api/token \
      -H "X-aws-ec2-metadata-token-ttl-seconds: 60" 2>/dev/null || true)
    if [ -n "$tok" ]; then
      echo "ec2 instance type: $(curl -s -m 1 -H "X-aws-ec2-metadata-token: $tok" \
        http://169.254.169.254/latest/meta-data/instance-type)"
    fi
    echo "governor: $(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || echo n/a)"
    echo "smt active: $(cat /sys/devices/system/cpu/smt/active 2>/dev/null || echo n/a)"
    echo "power profile: $(powerprofilesctl get 2>/dev/null || echo n/a)"
    echo
    lscpu
    echo
    free -m
  } > "$OUT/machine.txt"
fi

# --- run --------------------------------------------------------------------
# done.txt lists the experiments that finished; a failed one stops the script
# (set -e, pipefail) and is not listed, so a rerun starts it again from scratch.
for v in $VERSIONS; do
  dir=$OUT/py$v
  mkdir -p "$dir"
  touch "$dir/done.txt"
  for e in $EXPS; do
    if grep -qx "$e" "$dir/done.txt"; then
      echo "== py$v $e: already done, skipped"
      continue
    fi
    RESULTS=$dir PYVER=$v ./run_all.sh "$e" 2>&1 | tee -a "$OUT/run.log"
    echo "$e" >> "$dir/done.txt"
  done
  if uv run -q --no-project --python 3.14 --with matplotlib figures.py "$dir" >/dev/null 2>&1; then
    echo "figures -> $dir"
  fi
  python3 analyze.py "$dir" > "$dir/summary.txt"
done

tar czf "results/$LABEL.tar.gz" -C results "$LABEL"
echo "All done: $OUT  (archive results/$LABEL.tar.gz)"
