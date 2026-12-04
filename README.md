# Free-threaded CPython vs multiprocessing: benchmark kit

Compares, on four pure-Python workloads:

1. Threads on Python 3.14 (normal GIL build), the baseline that should not scale
2. Threads on Python 3.14t (free-threaded build)
3. Processes on Python 3.14 (`ProcessPoolExecutor`) under the `fork`, `spawn`
   and `forkserver` start methods

| Experiment | What it tests | Paper section |
|---|---|---|
| `primes`  | CPU-bound, independent tasks, almost no data exchanged | 5.1 |
| `bigdata` | 10/100/500 MiB shared read-only input, as a list or a tuple; processes get it per task (`arg`) or once per worker (`init`) | 5.2 |
| `shared`  | shared mutable counters: one lock, 64 sharded locks, local-then-merge; `Manager` as reference | 5.3 |
| `tiny`    | many short tasks; one reused pool vs a new pool per batch, chunksize 1 vs a sensible chunksize | 5.4 |

Wall time includes pool creation and shutdown, so process start-up cost is
counted. Sequential runs are a plain loop with no pool. Peak memory, in MiB, is the kernel's cgroup `memory.peak` for the benchmark and all
its descendants: `memwatch.py` runs each benchmark in its own systemd user scope and
reads the value afterwards. Nothing samples the benchmark while it runs, and pages
shared by several processes count once. Sampling PSS (the first method) missed
fork copy-on-write peaks: 823 MiB sampled against 1,528 MiB from the kernel in one
16-worker run (`results/aws/py3.14.8/mem_validation.txt`). `memcheck.py`
reproduces that comparison. Runs use `-W error::DeprecationWarning`, so a
fork-with-threads warning would fail the run.

Each CSV row also records the CPU model and physical core count, and whether
the GIL was still disabled at the end of the run.

## The paper's data

The paper's numbers come from `results/aws/py3.14.8/`: a full run on an AWS
`c7i.metal-24xl` bare-metal instance (Intel Xeon Platinum 8488C, 48 cores / 96
hardware threads, no hypervisor or other tenants), Python 3.14.8, at most 16 workers.
`results/aws/machine.txt` describes the machine and records the commit that ran.
`results/aws2/` is a shorter follow-up run on the same instance type, made after an
informal review (machine and commit in `results/aws2/machine.txt`).
`results/aws/py3.15.0/` is the same run on Python 3.15.0; the paper quotes it only
as a check (Sections 1, 5.2 and 7).

`python3 paper_numbers.py` prints every number the paper quotes from that folder;
`python3 paper_numbers.py <folder>` does the same for any other run.

`results/laptop/` is an earlier run on a laptop (AMD Ryzen 9 PRO 7940HS, 8 cores /
16 hardware threads). The paper does not use it.

## Run it (Ubuntu)

Your system Python is not touched. `uv` installs 3.14 and 3.14t into your home folder.

```bash
curl -LsSf https://astral.sh/uv/install.sh | sh    # once, if you don't have uv
cd freethreaded-vs-multiprocessing
./run_all.sh                     # all experiments, writes results/<experiment>.csv
./run_all.sh primes bigdata      # or just some
python3 analyze.py results       # median tables + sanity checks
```

Faster test first: `MAXW=2 REPEATS=1 ./run_all.sh tiny`

Other Python versions and output folders: `PYVER=3.15 RESULTS=results/py315 ./run_all.sh primes`.

## Full rerun, here or on a server

```bash
./reproduce.sh laptop2       # every timed experiment, Python 3.14 and 3.15
```

Writes `results/laptop2/machine.txt` (CPU, kernel, governor, commit) and
`results/laptop2/py<version>/` with the same files as `results/`, plus
`summary.txt` and figures. Run it again after an interruption: finished
experiments are skipped. Knobs: `VERSIONS`, `EXPS`, `REPEATS`, `MAXW`.
On a laptop this takes about 45 minutes per version.

For a dedicated cloud server (AWS bare metal), see [`cloud/README.md`](cloud/README.md).

One run by hand:

```bash
python3.14 memwatch.py -- python3.14 -I bench.py --workload bigdata \
    --mode processes --variant init --start-method spawn --workers 16 --size 100
```

`results/laptop/v1_sampled_pss/` holds the first laptop run, measured with the
sampled PSS method the paper rejects.

`figures.py` draws the paper's figures (`fig1_primes.png`, `fig2_bigdata.png`) from
`results/aws/py3.14.8/`; `figures.py <folder>` draws them from another results folder into it.

`slowdown.py` times single operations in one thread on each build, for the
single-thread slowdown. `compat.py` is the library compatibility study.
`scancost.py` times the scan loop one operation at a time, on real records and on
records sharing one float and string, to find the cost of scanning data on the
free-threaded build.
`forkfaults.py` counts page faults per pass, to explain why the first pass under
fork is slower when data is sent with each task.

## Where each paper result comes from

Paths are in `results/aws/py3.14.8/` unless they start with `results/`.

| Paper | Data | Made by |
|---|---|---|
| Table 1, Fig. 1 | `primes.csv` | `./run_all.sh primes` |
| Table 2, Fig. 2 | `bigdata.csv` | `./run_all.sh bigdata` |
| Table 2b (30-repeat headline ratios) | `bigdata_repeat.csv` | `./run_all.sh bigdata_repeat` |
| Fork first-pass faults | `forkfaults.csv` | `./run_all.sh forkfaults` |
| Table 3 | `shared.csv`, `shared_lists.csv` | `./run_all.sh shared shared_lists` |
| Table 4 | `tiny_batched.csv`; pool cost and unchunked times from `tiny.csv` | `./run_all.sh tiny tiny_batched` |
| Single-thread overhead | `slowdown.csv`, `primes.csv`, `bigdata.csv`, `scancost.csv`, `scancost_ops.txt` | `./run_all.sh slowdown scancost` |
| Table 5 | `results/compat.jsonl`, `results/top-pypi-snapshot.json` | `python3 compat.py --work <scratch dir>` |
| `lxml` case | `compat_lxml_case.txt` | `cloud/lxml_case.sh <output file>` |
| Rejecting sampled memory | `mem_validation.txt` | `./run_all.sh memcheck` |
| Build flags | `build_config.txt` | `./run_all.sh buildconfig` |
| Python 3.15.0 check | `results/aws/py3.15.0/` | `python3 paper_numbers.py results/aws/py3.15.0` |
| Follow-ups: processes on the free-threaded build, Table 3 under fork, first pass vs threads, `tuple()` cost, perf counters | `results/aws2/py3.14.8/` (`ftprocs.csv`, `shared_fork.csv`, `firstpass.csv`, `convcost.csv`, `perf.txt`) | `EXPS="ftprocs shared_fork firstpass convcost perf" VERSIONS=3.14.8 ./reproduce.sh aws2` |

The benchmark rows come from `./reproduce.sh aws` (see `cloud/README.md`), which
runs the same `run_all.sh` experiments into `results/aws/`.

`compat.py` installs packages from PyPI, so it needs network access and a scratch
folder (`--work`). It ran on the laptop: which packages install and whether the GIL
stays on does not depend on the machine. The other experiments are local. The 16 packages beyond the top
100 are the entries in `compat_probe.py`'s `SMOKES` that are not in the snapshot's
top 100.

## For clean numbers on a laptop

- Plug the charger in and set the power mode to Performance (`powerprofilesctl set performance`)
- Close the browser and other heavy apps
- Don't touch the laptop while it runs

## Known limitations

- One machine for the paper's numbers (48 cores, at most 16 workers)
- `memory.peak` includes kernel memory charged to the group (page tables, a little
  page cache), about 5 MB in an empty run
- `bigdata` sizes are MiB of Python objects on the GIL build (302.2 B per
  record); the same records take 350.4 B each on the free-threaded build
