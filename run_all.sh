#!/usr/bin/env bash
# Runs the experiments and writes <RESULTS>/<experiment>.csv (default results/)
#
#   ./run_all.sh                    # all experiments
#   ./run_all.sh primes bigdata     # only these
#
# Experiments:
#   primes   CPU-bound, no shared data. Threads (GIL, free-threaded) vs
#            processes under fork / spawn / forkserver.          (paper Section 5.1)
#   bigdata  large shared input, 10/100/500 MiB. Processes get the data per
#            task (arg) or once per worker (init), under each start method. (Section 5.2)
#   shared   shared mutable state: global lock / sharded locks / local-then-merge
#            on both threads and processes; Manager as reference.  (Section 5.3)
#   tiny     many short tasks; one reused pool vs a new pool per batch. (Section 5.4)
#   shared_lists, tiny_batched   follow-ups for two confounds (run by name)
#   slowdown, memcheck           single-thread cost; memory method check (run by name)
#   bigdata_repeat, scancost     30 repeats of the headline setups; scan loop cost (run by name)
#   forkfaults                   page faults behind fork's slow first pass (run by name)
#   buildconfig                  configure flags of both builds (run by name)
#   ftprocs, shared_fork, firstpass, convcost, perf   follow-ups to a review (run by name):
#     ftprocs      processes on the free-threaded build too (primes, bigdata 500 MiB, tiny)
#     shared_fork  shared-state processes under fork as well as forkserver
#     firstpass    list / list_warm / tuple first pass at 1..MAXW threads, 500 MiB
#     convcost     time of tuple(list) for the bigdata records
#     perf         hardware counters for the sequential scan; futex calls for the first pass
#
# Every run goes through memwatch.py, which reads the kernel peak memory of the
# run (cgroup memory.peak) afterwards, so nothing samples the benchmark process.
#
# Knobs (environment variables):
#   REPEATS=5        repeats per configuration; analysis uses the median
#   MAXW=$(nproc)
#   PYVER=3.14       Python version; both PYVER and PYVER+t (free-threaded) are used
#   RESULTS=results  output folder
set -euo pipefail
cd "$(dirname "$0")"

REPEATS=${REPEATS:-5}
MAXW=${MAXW:-$(nproc)}
PYVER=${PYVER:-3.14}
RESULTS=${RESULTS:-results}
EXPS=("$@")
[ ${#EXPS[@]} -eq 0 ] && EXPS=(primes bigdata shared tiny)

uv python install "$PYVER" "${PYVER}t" >/dev/null
PY=$(uv python find "$PYVER")
PYT=$(uv python find "${PYVER}t")
echo "GIL build:           $PY"
echo "Free-threaded build: $PYT"
mkdir -p "$RESULTS"

# 1, 2, 4, 8, ... up to MAXW, plus MAXW itself if it is not a power of two
ALLW=()
w=1
while [ "$w" -le "$MAXW" ]; do ALLW+=("$w"); w=$((w * 2)); done
[ "${ALLW[-1]}" -ne "$MAXW" ] && ALLW+=("$MAXW")
SMS=(fork spawn forkserver)

OUT=""
N=0
TOTAL=0
# run <python> <bench.py args...>   one run, one CSV row appended to $OUT
run() {
  local py=$1; shift
  N=$((N + 1))
  printf '[%d/%d] %-10s %s ' "$N" "$TOTAL" "$(basename "$py")" "$*"
  # -W error::DeprecationWarning makes a fork-with-threads warning fail loudly
  "$PY" -I memwatch.py -- "$py" -I -W error::DeprecationWarning bench.py "$@" \
    | tee -a "$OUT" | awk -F, '{printf "%ss  %sMB\n", $13, $NF}'
}

start() {  # start <experiment> <runs per repeat>
  OUT=$RESULTS/$1.csv
  N=0
  TOTAL=$(( REPEATS * $2 ))
  "$PY" -I bench.py --header > "$OUT"
  echo "== $1: $TOTAL runs -> $OUT"
}

exp_primes() {
  start primes $(( 2 + ${#ALLW[@]} * (2 + ${#SMS[@]}) ))
  for r in $(seq "$REPEATS"); do
    run "$PY"  --workload primes --mode sequential
    run "$PYT" --workload primes --mode sequential
    for w in "${ALLW[@]}"; do
      # setups interleaved so heat/throttling hits all of them equally
      run "$PY"  --workload primes --mode threads --workers "$w"
      run "$PYT" --workload primes --mode threads --workers "$w"
      for sm in "${SMS[@]}"; do
        run "$PY" --workload primes --mode processes --workers "$w" --start-method "$sm"
      done
    done
  done
}

exp_bigdata() {
  local sizes=(10 100 500) ws=(4 "$MAXW")
  # each run scans the data 3 times with one pool (bench.py --passes default);
  # pass 1 is cold, passes 2-3 warm. list vs tuple: see bench.py docstring.
  start bigdata $(( ${#sizes[@]} * (2 + ${#ws[@]} * (3 + 2 * ${#SMS[@]})) ))
  for r in $(seq "$REPEATS"); do
    for s in "${sizes[@]}"; do
      run "$PY"  --workload bigdata --mode sequential --size "$s"
      run "$PYT" --workload bigdata --mode sequential --size "$s"
      for w in "${ws[@]}"; do
        run "$PY"  --workload bigdata --mode threads --variant list  --workers "$w" --size "$s"
        run "$PYT" --workload bigdata --mode threads --variant list  --workers "$w" --size "$s"
        run "$PYT" --workload bigdata --mode threads --variant tuple --workers "$w" --size "$s"
        for v in arg init; do
          for sm in "${SMS[@]}"; do
            run "$PY" --workload bigdata --mode processes --variant "$v" --start-method "$sm" --workers "$w" --size "$s"
          done
        done
      done
    done
  done
}

exp_shared() {
  local ws=(1 4 "$MAXW") vs=(global_lock sharded local_merge) size=2000000
  start shared $(( 2 + ${#ws[@]} * (3 * ${#vs[@]} + 1) ))
  for r in $(seq "$REPEATS"); do
    run "$PY"  --workload shared --mode sequential --variant local_merge --size "$size"
    run "$PYT" --workload shared --mode sequential --variant local_merge --size "$size"
    for w in "${ws[@]}"; do
      for v in "${vs[@]}"; do
        run "$PY"  --workload shared --mode threads   --variant "$v" --workers "$w" --size "$size"
        run "$PYT" --workload shared --mode threads   --variant "$v" --workers "$w" --size "$size"
        run "$PY"  --workload shared --mode processes --variant "$v" --workers "$w" --size "$size"
      done
      # Manager is ~100x slower per update; smaller size, compare as updates/second
      run "$PY" --workload shared --mode processes --variant manager --workers "$w" --size $(( size / 100 ))
    done
  done
}

exp_tiny() {
  local iters=(100 1000 10000) ws=(4 "$MAXW") tasks=20000 batches=20
  start tiny $(( ${#iters[@]} * ${#ws[@]} * 3 * (2 + ${#SMS[@]}) ))
  for r in $(seq "$REPEATS"); do
    for it in "${iters[@]}"; do
      for w in "${ws[@]}"; do
        local big=$(( tasks / (w * 4) ))  # a sensible chunksize, as a careful user would pick
        for cfg in "reuse 1" "reuse $big" "fresh 1"; do
          set -- $cfg
          local common=(--workload tiny --variant "$1" --chunksize "$2" --batches "$batches" --tasks "$tasks" --size "$it" --workers "$w")
          run "$PY"  "${common[@]}" --mode threads
          run "$PYT" "${common[@]}" --mode threads
          for sm in "${SMS[@]}"; do
            run "$PY" "${common[@]}" --mode processes --start-method "$sm"
          done
        done
      done
    done
  done
}

# --- follow-up runs for two confounds found in shared/tiny ---------------
# shared: does the free-threaded list's internal lock explain why sharding
# barely helps threads? Compare one list vs one list per shard.
exp_shared_lists() {
  local ws=(4 "$MAXW") size=2000000
  start shared_lists $(( ${#ws[@]} * 4 ))
  for r in $(seq "$REPEATS"); do
    for w in "${ws[@]}"; do
      run "$PYT" --workload shared --mode threads   --variant sharded       --workers "$w" --size "$size"
      run "$PYT" --workload shared --mode threads   --variant sharded_lists --workers "$w" --size "$size"
      run "$PY"  --workload shared --mode threads   --variant sharded_lists --workers "$w" --size "$size"
      run "$PY"  --workload shared --mode processes --variant sharded       --workers "$w" --size "$size"
    done
  done
}

# tiny: threads with tasks batched by hand (ThreadPoolExecutor.map ignores
# chunksize) vs processes with the same chunksize.
exp_tiny_batched() {
  local iters=(100 1000 10000) ws=(4 "$MAXW") tasks=20000
  start tiny_batched $(( ${#iters[@]} * ${#ws[@]} * 5 ))
  for r in $(seq "$REPEATS"); do
    for it in "${iters[@]}"; do
      for w in "${ws[@]}"; do
        local big=$(( tasks / (w * 4) ))
        local common=(--workload tiny --variant reuse --chunksize "$big" --tasks "$tasks" --size "$it" --workers "$w")
        run "$PY"  "${common[@]}" --mode threads
        run "$PYT" "${common[@]}" --mode threads
        for sm in "${SMS[@]}"; do
          run "$PY" "${common[@]}" --mode processes --start-method "$sm"
        done
      done
    done
  done
}

# Single-thread cost per kind of operation, 3 rounds per build, alternating.
exp_slowdown() {
  local out=$RESULTS/slowdown.csv
  echo "build,kernel,median_ns_per_iter,spread_pct" > "$out"
  for r in 1 2 3; do
    "$PY"  -I slowdown.py | tail -n +2 >> "$out"
    "$PYT" -I slowdown.py | tail -n +2 >> "$out"
    echo "slowdown round $r done"
  done
}

# Sampled PSS vs kernel memory.peak: why memwatch.py does not sample.
exp_memcheck() {
  local out=$RESULTS/mem_validation.txt
  : > "$out"
  check() {
    local label=$1; shift
    for r in 1 2 3; do
      printf '%s: ' "$label" >> "$out"
      systemd-run --user --scope -q -p MemoryAccounting=yes "$PY" -I memcheck.py "$@" >> "$out"
    done
  }
  local b=(-I bench.py --workload bigdata --size 500)
  for w in 1 4 8 16; do
    check "fork init w=$w" "$PY" "${b[@]}" --mode processes --variant init --start-method fork --workers "$w"
  done
  check "fork arg w=16"   "$PY"  "${b[@]}" --mode processes --variant arg --start-method fork --workers 16
  check "spawn init w=16" "$PY"  "${b[@]}" --mode processes --variant init --start-method spawn --workers 16
  check "FT list w=16"    "$PYT" "${b[@]}" --mode threads --variant list --workers 16
  check "FT tuple w=16"   "$PYT" "${b[@]}" --mode threads --variant tuple --workers 16
  echo "memcheck done -> $out"
}

# 30 repeats of the setups behind the headline ratios, since one slow run moves a 0.06 s setup a lot.
exp_bigdata_repeat() {
  local REPEATS=30 b=(--workload bigdata --size 500 --workers "$MAXW")
  start bigdata_repeat 3
  for r in $(seq "$REPEATS"); do
    run "$PYT" "${b[@]}" --mode threads --variant tuple
    run "$PYT" "${b[@]}" --mode threads --variant list
    run "$PY"  "${b[@]}" --mode processes --variant init --start-method fork
  done
}

# The scan loop one operation at a time, on both builds.
exp_scancost() {
  local out=$RESULTS/scancost.csv
  echo "build,size_mib,kernel,median_ns_per_record,first_ns_per_record,spread_pct" > "$out"
  for r in 1 2 3; do
    "$PY"  scancost.py | tail -n +2 >> "$out"
    "$PYT" scancost.py | tail -n +2 >> "$out"
  done
  { "$PY" scancost.py --ops; "$PYT" scancost.py --ops; } > "$RESULTS/scancost_ops.txt"
  echo "scancost done -> $out"
}

# Page faults per pass: why fork is slower than forkserver in the first bigdata/arg pass.
exp_forkfaults() {
  "$PY" forkfaults.py 3 > "$RESULTS/forkfaults.csv"
  echo "forkfaults done -> $RESULTS/forkfaults.csv"
}

# The configure flags each interpreter was built with.
exp_buildconfig() {
  local cfg='import sysconfig; print(sysconfig.get_config_var("CONFIG_ARGS"))'
  { echo "# GIL build"; "$PY" -I -c "$cfg"; echo "# free-threaded build"; "$PYT" -I -c "$cfg"; } > "$RESULTS/build_config.txt"
  echo "buildconfig done -> $RESULTS/build_config.txt"
}

# --- follow-ups to a review ---------------------------------------------------
# Processes on the free-threaded build as well, so thread-vs-process ratios can
# be read without the change of build. Standard-build fork runs interleaved as anchor.
exp_ftprocs() {
  local iters=(100 1000 10000) tasks=20000 big=$(( 20000 / (MAXW * 4) ))
  local b=(--workload bigdata --size 500 --workers "$MAXW")
  start ftprocs $(( ${#ALLW[@]} * (2 + ${#SMS[@]}) + 7 + ${#iters[@]} * 3 ))
  for r in $(seq "$REPEATS"); do
    for w in "${ALLW[@]}"; do
      run "$PYT" --workload primes --mode threads --workers "$w"
      run "$PY"  --workload primes --mode processes --workers "$w" --start-method fork
      for sm in "${SMS[@]}"; do
        run "$PYT" --workload primes --mode processes --workers "$w" --start-method "$sm"
      done
    done
    run "$PYT" "${b[@]}" --mode threads --variant tuple
    run "$PYT" "${b[@]}" --mode threads --variant list
    run "$PY"  "${b[@]}" --mode processes --variant init --start-method fork
    run "$PYT" "${b[@]}" --mode processes --variant init --start-method fork
    run "$PY"  "${b[@]}" --mode processes --variant arg --start-method fork
    run "$PYT" "${b[@]}" --mode processes --variant arg --start-method fork
    run "$PYT" "${b[@]}" --mode processes --variant arg --start-method forkserver
    for it in "${iters[@]}"; do
      local common=(--workload tiny --variant reuse --chunksize "$big" --tasks "$tasks" --size "$it" --workers "$MAXW")
      run "$PYT" "${common[@]}" --mode threads
      run "$PY"  "${common[@]}" --mode processes --start-method fork
      run "$PYT" "${common[@]}" --mode processes --start-method fork
    done
  done
}

# Table 3 with processes under fork too (the paper's first run used forkserver only).
exp_shared_fork() {
  local vs=(global_lock sharded local_merge) size=2000000
  start shared_fork $(( ${#vs[@]} * 4 ))
  for r in $(seq "$REPEATS"); do
    for v in "${vs[@]}"; do
      run "$PYT" --workload shared --mode threads   --variant "$v" --workers "$MAXW" --size "$size"
      run "$PY"  --workload shared --mode processes --variant "$v" --workers "$MAXW" --size "$size" --start-method forkserver
      run "$PY"  --workload shared --mode processes --variant "$v" --workers "$MAXW" --size "$size" --start-method fork
      run "$PYT" --workload shared --mode processes --variant "$v" --workers "$MAXW" --size "$size" --start-method fork
    done
  done
}

# First pass against thread count; list_warm is the list after one untimed scan
# by a single worker thread, to test whether the first-pass cost is per element.
exp_firstpass() {
  local vs=(list list_warm tuple)
  start firstpass $(( ${#ALLW[@]} * ${#vs[@]} ))
  for r in $(seq "$REPEATS"); do
    for w in "${ALLW[@]}"; do
      for v in "${vs[@]}"; do
        run "$PYT" --workload bigdata --mode threads --variant "$v" --workers "$w" --size 500
      done
    done
  done
}

# One-off cost of the tuple advice: tuple(list) for the bigdata records.
exp_convcost() {
  local out=$RESULTS/convcost.csv
  echo "build,size_mib,records,median_s,min_s,max_s" > "$out"
  for r in 1 2 3; do
    "$PY"  convcost.py | tail -n +2 >> "$out"
    "$PYT" convcost.py | tail -n +2 >> "$out"
  done
  echo "convcost done -> $out"
}

# Hardware counters (needs perf and sudo; skipped otherwise).
#  scan:  sequential bigdata 500 MiB with 1 and 21 passes; the difference is 20 passes
#         of the scan alone, without building the data.
#  futex: futex system calls in a 1-pass, MAXW-thread run of list / list_warm / tuple.
exp_perf() {
  local out=$RESULTS/perf.txt
  if ! command -v perf >/dev/null || ! sudo -n true 2>/dev/null; then
    echo "perf: perf or passwordless sudo missing, skipped" | tee "$out"; return
  fi
  : > "$out"
  local ev=cycles,instructions,cache-references,cache-misses,LLC-load-misses,dTLB-load-misses
  for r in 1 2 3; do
    for py in "$PY" "$PYT"; do
      for p in 1 21; do
        echo "# scan $(basename "$py") passes=$p round=$r" >> "$out"
        sudo perf stat -x, -e "$ev" -o "$out.tmp" -- "$py" -I bench.py --workload bigdata --mode sequential \
          --size 500 --passes "$p" > /dev/null
        grep -v '^#' "$out.tmp" | grep -v '^$' >> "$out"
      done
    done
    for v in list list_warm tuple; do
      echo "# futex $v w=$MAXW round=$r" >> "$out"
      sudo perf stat -x, -e syscalls:sys_enter_futex -o "$out.tmp" -- "$PYT" -I bench.py --workload bigdata \
        --mode threads --variant "$v" --workers "$MAXW" --size 500 --passes 1 > /dev/null
      grep -v '^#' "$out.tmp" | grep -v '^$' >> "$out"
    done
    echo "perf round $r done"
  done
  rm -f "$out.tmp"
  echo "perf done -> $out"
}

for e in "${EXPS[@]}"; do "exp_$e"; done
echo "Done."
