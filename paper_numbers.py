#!/usr/bin/env python3
"""Every number the paper quotes, computed from one results folder.

    python3 paper_numbers.py results/aws/py3.14.8     # the paper's data
    python3 paper_numbers.py results                  # the earlier laptop run

Prints one section per paper section/table. Times are medians over repeats;
spread is (max - min) / median; ratios are taken between medians.
"""
import csv
import os
import statistics as st
import sys
from collections import defaultdict

D = sys.argv[1] if len(sys.argv) > 1 else "results/aws/py3.14.8"
W = 16  # the paper's worker count


def rows(name):
    with open(os.path.join(D, f"{name}.csv")) as f:
        return list(csv.DictReader(f))


def group(name, *fields):
    g = defaultdict(list)
    for r in rows(name):
        g[tuple(r[f] for f in fields)].append(r)
    return g


def med(rs, col="seconds"):
    return st.median(float(r[col]) for r in rs)


def spread(rs):
    t = [float(r["seconds"]) for r in rs]
    return (max(t) - min(t)) / st.median(t) * 100


def rng(rs):
    t = sorted(float(r["seconds"]) for r in rs)
    return f"{t[0]:.2f}-{t[-1]:.2f}"


def passes(rs):
    per = list(zip(*[[float(x) for x in r["pass_seconds"].split(";")] for r in rs]))
    return [st.median(p) for p in per]


def head(s):
    print(f"\n== {s}")


KEY = ("build", "mode", "variant", "start_method", "workers", "size")


# ---------------------------------------------------------------------------
def primes():
    g = group("primes", *KEY)
    S = "3000000"
    seq = g[("gil", "sequential", "-", "", "1", S)]
    ftseq = g[("free-threaded", "sequential", "-", "", "1", S)]
    setups = {"GIL threads": ("gil", "threads", "-", ""), "FT threads": ("free-threaded", "threads", "-", ""),
              "fork": ("gil", "processes", "-", "fork"), "forkserver": ("gil", "processes", "-", "forkserver"),
              "spawn": ("gil", "processes", "-", "spawn")}
    ws = sorted({int(k[4]) for k in g if k[1] == "threads"})
    head("Table 1: primes, median s")
    print(f"sequential: GIL {med(seq):.2f}  FT {med(ftseq):.2f}")
    for w in ws:
        print(f"w={w:<3}", "  ".join(f"{n} {med(g[(*k, str(w), S)]):.2f}" for n, k in setups.items()))
    print("spread at 16:", "  ".join(f"{n} {spread(g[(*k, str(W), S)]):.0f}%" for n, k in setups.items()))
    print("ranges at 16:", "  ".join(f"{n} {rng(g[(*k, str(W), S)])}" for n, k in setups.items()))
    base = med(seq)
    head("5.1 text")
    for n, k in setups.items():
        print(f"speedup at 16, {n}: {base / med(g[(*k, str(W), S)]):.1f}x")
    ft16, fork16 = med(g[(*setups["FT threads"], str(W), S)]), med(g[(*setups["fork"], str(W), S)])
    print(f"fork lead over FT at 16: {(ft16 / fork16 - 1) * 100:.0f}%")
    print("fork lead over FT by workers:",
          ", ".join(f"{w}: {(med(g[(*setups['FT threads'], str(w), S)]) / med(g[(*setups['fork'], str(w), S)]) - 1) * 100:.1f}%"
                    for w in ws))
    print("forkserver / spawn behind fork by workers (s):",
          ", ".join(f"{w}: {med(g[(*setups['forkserver'], str(w), S)]) - med(g[(*setups['fork'], str(w), S)]):.3f}"
                    f" / {med(g[(*setups['spawn'], str(w), S)]) - med(g[(*setups['fork'], str(w), S)]):.3f}" for w in ws))
    ft2 = med(g[(*setups["FT threads"], "2", S)])
    print("processes faster than FT at 2 workers:",
          ", ".join(f"{n} {(ft2 / med(g[(*setups[n], '2', S)]) - 1) * 100:.0f}%" for n in ("fork", "forkserver", "spawn")))
    print(f"FT 1 thread vs GIL sequential: {med(g[(*setups['FT threads'], '1', S)]) / base:.3f}x"
          f"  (FT sequential vs GIL sequential {med(ftseq) / base:.3f}x)")
    head("5.1 memory, MiB (1 -> 16 workers)")
    for n, k in setups.items():
        print(f"{n}: {med(g[(*k, '1', S)], 'peak_mem_mb'):.0f} -> {med(g[(*k, str(W), S)], 'peak_mem_mb'):.0f}")
    ftm = med(g[(*setups["FT threads"], str(W), S)], "peak_mem_mb")
    for n in ("fork", "forkserver", "spawn"):
        print(f"FT threads use {med(g[(*setups[n], str(W), S)], 'peak_mem_mb') / ftm:.1f}x less than {n} at 16")


# ---------------------------------------------------------------------------
def bigdata():
    g = group("bigdata", *KEY)
    head("Table 2: bigdata 500 MiB, 16 workers (total, spread, pass1, pass3, MiB)")
    setups = [("Sequential, GIL", ("gil", "sequential", "list", ""), "1"),
              ("Sequential, FT", ("free-threaded", "sequential", "list", ""), "1"),
              ("FT tuple", ("free-threaded", "threads", "tuple", ""), str(W)),
              ("FT list", ("free-threaded", "threads", "list", ""), str(W)),
              ("GIL threads list", ("gil", "threads", "list", ""), str(W)),
              ("Fork init", ("gil", "processes", "init", "fork"), str(W)),
              ("Forkserver init", ("gil", "processes", "init", "forkserver"), str(W)),
              ("Spawn init", ("gil", "processes", "init", "spawn"), str(W)),
              ("Fork arg", ("gil", "processes", "arg", "fork"), str(W)),
              ("Forkserver arg", ("gil", "processes", "arg", "forkserver"), str(W)),
              ("Spawn arg", ("gil", "processes", "arg", "spawn"), str(W))]
    res = {}
    for name, k, w in setups:
        rs = g[(*k, w, "500")]
        p = passes(rs)
        res[name] = (med(rs), med(rs, "peak_mem_mb"), p)
        print(f"{name:<18} {med(rs):8.3f} {spread(rs):4.0f}% {p[0]:8.3f} {p[2]:8.3f} {med(rs, 'peak_mem_mb'):8.0f}")
    head("5.2 text")
    for s in ("10", "100", "500"):
        best = min(((n, med(g[(*k, w, s)])) for n, k, w in setups if w == str(W)), key=lambda x: x[1])
        order = sorted(((med(g[(*k, w, s)]), n) for n, k, w in setups if w == str(W)))
        print(f"{s} MiB fastest at 16: {best[0]} {best[1]:.4f}; order: " + ", ".join(f"{n} {t:.4f}" for t, n in order[:4]))
    print(f"fork init, 1 worker: {med(g[('gil', 'processes', 'init', 'fork', '1', '500')], 'peak_mem_mb'):.0f} MiB"
          if g.get(('gil', 'processes', 'init', 'fork', '1', '500')) else "fork init 1 worker: not in bigdata.csv (see mem_validation.txt)")
    sp = res["Spawn init"]
    for n in ("FT list", "FT tuple"):
        print(f"{n} vs spawn init: {sp[0] / res[n][0]:.0f}x faster, {sp[1] / res[n][1]:.0f}x less memory")
    print(f"forkserver/spawn init: {res['Forkserver init'][0]:.1f}-{res['Spawn init'][0]:.1f} s, "
          f"{res['Forkserver init'][1] / 1024:.1f}-{res['Spawn init'][1] / 1024:.1f} GiB")
    arg3 = [res[n][2][2] for n in ("Fork arg", "Forkserver arg", "Spawn arg")]
    print(f"per-task pickling, warm pass: {min(arg3):.3f}-{max(arg3):.3f} s against FT list pass 3 {res['FT list'][2][2]:.3f}"
          f", FT tuple pass 3 {res['FT tuple'][2][2]:.3f}")
    print(f"fork vs forkserver arg pass 1: {res['Fork arg'][2][0]:.3f} vs {res['Forkserver arg'][2][0]:.3f}; "
          f"pass 2: {res['Fork arg'][2][1]:.3f} vs {res['Forkserver arg'][2][1]:.3f}; "
          f"peak gap {res['Fork arg'][1] - res['Forkserver arg'][1]:.0f} MiB")
    print(f"GIL threads list {res['GIL threads list'][0]:.3f} s / {res['GIL threads list'][1]:.0f} MiB vs fork init "
          f"{res['Fork init'][0]:.3f} s")
    print(f"list vs tuple pass 1: {res['FT list'][2][0]:.3f} vs {res['FT tuple'][2][0]:.3f}; warm (pass 3) "
          f"{res['FT list'][2][2]:.3f} vs {res['FT tuple'][2][2]:.3f}")
    for w in ("4", str(W)):
        out = []
        for n, k in (("FT list", ("free-threaded", "threads", "list", "")), ("FT tuple", ("free-threaded", "threads", "tuple", "")),
                     ("forkserver init", ("gil", "processes", "init", "forkserver")), ("spawn init", ("gil", "processes", "init", "spawn")),
                     ("fork init", ("gil", "processes", "init", "fork"))):
            p = passes(g[(*k, w, "500")])
            out.append(f"{n} {p[0]:.3f}/{p[1]:.3f}/{p[2]:.3f}")
        print(f"passes at w={w}: " + "; ".join(out))
    for s in ("10", "100", "500"):
        p4 = passes(g[("free-threaded", "threads", "list", "", "4", s)])[0]
        p16 = passes(g[("free-threaded", "threads", "list", "", str(W), s)])[0]
        t16 = passes(g[("free-threaded", "threads", "tuple", "", str(W), s)])[0]
        print(f"FT list pass 1 at {s} MiB: 4 workers {p4:.3f}, 16 workers {p16:.3f} (tuple 16: {t16:.3f})")
    # one-time vs per-pass cost at 500 MiB: per pass = median pass 3, one-time = total - passes * per pass
    n = len(res["Fork init"][2])
    cost = {k: (res[k][0] - n * res[k][2][2], res[k][2][2]) for k in ("Fork init", "FT tuple", "FT list")}
    for k, (once, per) in cost.items():
        print(f"{k}: one-time {once:.3f} s, per pass {per:.3f} s")
    (fo, fp), (to, tp), (lo, lp) = cost["Fork init"], cost["FT tuple"], cost["FT list"]
    print(f"tuple lead over fork: 1 pass {(fo + fp) / (to + tp):.1f}x, many passes -> {fp / tp:.1f}x")
    print(f"passes before list catches fork: {(lo - fo) / (fp - lp):.0f}")

    head("Table 2b: 30 repeats (median, IQR, MiB, faster than fork init)")
    g2 = group("bigdata_repeat", *KEY)
    fork = g2[("gil", "processes", "init", "fork", str(W), "500")]
    for name, k in (("FT tuple", ("free-threaded", "threads", "tuple", "")), ("FT list", ("free-threaded", "threads", "list", "")),
                    ("Fork init", ("gil", "processes", "init", "fork"))):
        rs = g2[(*k, str(W), "500")]
        t = sorted(float(r["seconds"]) for r in rs)
        q = st.quantiles(t, n=4)
        print(f"{name:<10} n={len(rs)} {st.median(t):.4f}  IQR {q[0]:.4f}-{q[2]:.4f}  {med(rs, 'peak_mem_mb'):.0f} MiB"
              f"  fork/this {med(fork) / st.median(t):.2f}x  pass1 {passes(rs)[0]:.4f}")
    print(f"memory: fork init / FT tuple = {med(fork, 'peak_mem_mb') / med(g2[('free-threaded', 'threads', 'tuple', '', str(W), '500')], 'peak_mem_mb'):.2f}x")


# ---------------------------------------------------------------------------
def forkfaults():
    head("fork first pass: page faults (medians over runs)")
    g = defaultdict(list)
    for r in rows("forkfaults"):
        g[(r["setup"], r["pass"])].append(r)
    for s in ("fork", "fork+freeze", "forkserver"):
        print(s, "  ".join(f"pass {p}: {med(g[(s, p)]):.3f}s parent {med(g[(s, p)], 'parent_minflt') / 1000:.0f}k "
                            f"workers {med(g[(s, p)], 'worker_minflt') / 1000:.0f}k" for p in "123"))
    extra = med(g[("fork", "1")], "parent_minflt") - med(g[("forkserver", "1")], "parent_minflt")
    print(f"extra parent faults pass 1: {extra / 1000:.0f}k = {extra * 4 / 1024:.0f} MiB at 4 KiB")


# ---------------------------------------------------------------------------
def shared():
    head("Table 3: shared state, 16 workers (FT threads vs processes)")
    g = group("shared", *KEY)
    gl = group("shared_lists", *KEY)
    S = "2000000"
    for v, src in (("global_lock", g), ("sharded", g), ("sharded_lists", gl), ("local_merge", g)):
        ft = src[("free-threaded", "threads", v, "", str(W), S)]
        pv = "sharded" if v == "sharded_lists" else v
        pr = src[("gil", "processes", pv, "forkserver", str(W), S)]
        print(f"{v:<14} FT {med(ft):.2f} ({spread(ft):.0f}%) [{rng(ft)}]  processes {med(pr):.2f} ({spread(pr):.0f}%) [{rng(pr)}]"
              f"  processes faster by {(med(ft) / med(pr) - 1) * 100:.0f}%")
    gil = [med(g[("gil", "threads", v, "", str(W), S)]) for v in ("global_lock", "sharded", "local_merge")]
    print(f"GIL threads at 16: {min(gil):.2f}-{max(gil):.2f} s")
    ftm = [med(g[("free-threaded", "threads", v, "", str(W), S)], "peak_mem_mb") for v in ("global_lock", "sharded", "local_merge")]
    prm = [med(g[("gil", "processes", v, "forkserver", str(W), S)], "peak_mem_mb") for v in ("global_lock", "sharded", "local_merge")]
    print(f"memory: FT {st.median(ftm):.0f} MiB, processes {st.median(prm):.0f} MiB")
    man = g[("gil", "processes", "manager", "forkserver", str(W), "20000")]
    lock = g[("gil", "processes", "global_lock", "forkserver", str(W), S)]
    ups_man, ups_lock = 20000 / med(man), 2_000_000 / med(lock)
    print(f"Manager: {ups_man / 1000:.1f}k updates/s; process lock + raw array {ups_lock / 1000:.0f}k/s ({ups_lock / ups_man:.0f}x)")
    ft4 = g[("free-threaded", "threads", "sharded", "", "4", S)]
    ftl4 = gl[("free-threaded", "threads", "sharded_lists", "", "4", S)]
    print(f"FT sharded one list at 4 workers {med(ft4):.2f}, per-shard lists {med(ftl4):.2f}")


# ---------------------------------------------------------------------------
def tiny():
    head("Table 4: chunked tasks, 16 workers")
    g = group("tiny_batched", "build", "mode", "start_method", "workers", "size")
    cols = (("FT", ("free-threaded", "threads", "")), ("GIL threads", ("gil", "threads", "")),
            ("fork", ("gil", "processes", "fork")), ("forkserver", ("gil", "processes", "forkserver")),
            ("spawn", ("gil", "processes", "spawn")))
    sp = []
    for it in ("100", "1000", "10000"):
        vals = {n: g[(*k, str(W), it)] for n, k in cols}
        sp += [spread(v) for v in vals.values()]
        print(f"{it:>6} " + "  ".join(f"{n} {med(v):.4f}" for n, v in vals.items()))
        ft = med(vals["FT"])
        print("       FT faster than: " + ", ".join(f"{n} {med(vals[n]) / ft:.2f}x" for n in ("fork", "forkserver", "spawn")))
        print(f"       per task (GIL threads / 20000): {med(vals['GIL threads']) / 20000 * 1e6:.1f} us")
    print(f"spread range: {min(sp):.0f}-{max(sp):.0f}%")
    head("5.4 unchunked and pool creation (tiny.csv, 16 workers)")
    g = group("tiny", "build", "mode", "start_method", "workers", "size", "variant", "chunksize")
    for it in ("100",):
        ft = g[("free-threaded", "threads", "", str(W), it, "reuse", "1")]
        fk = g[("gil", "processes", "fork", str(W), it, "reuse", "1")]
        print(f"unchunked {it} iters: FT {med(ft):.2f} s, fork {med(fk):.2f} s")
        fkc = group("tiny_batched", "build", "mode", "start_method", "workers", "size")[("gil", "processes", "fork", str(W), it)]
        print(f"chunked fork / unchunked FT threads: FT slower by {med(ft) / med(fkc):.1f}x")
    for n, k in (("FT", ("free-threaded", "threads", "")), ("GIL threads", ("gil", "threads", "")),
                 ("fork", ("gil", "processes", "fork")), ("forkserver", ("gil", "processes", "forkserver")),
                 ("spawn", ("gil", "processes", "spawn"))):
        per = []
        for it in ("100", "1000", "10000"):
            fresh = med(g[(*k, str(W), it, "fresh", "1")])
            reuse = med(g[(*k, str(W), it, "reuse", "1")])
            per.append((fresh - reuse) / 20 * 1000)
        mem = med(g[(*k, str(W), "100", "reuse", "1")], "peak_mem_mb")
        memc = med(group("tiny_batched", "build", "mode", "start_method", "workers", "size")[(*k, str(W), "100")], "peak_mem_mb")
        print(f"{n}: new pool costs " + "/".join(f"{x:.1f}" for x in per) + f" ms (100/1k/10k iters);"
              f" memory chunked {memc:.0f} MiB, unchunked {mem:.0f} MiB")


# ---------------------------------------------------------------------------
def single():
    head("5.5 single-thread operations (FT / GIL, median of rounds)")
    g = defaultdict(list)
    for r in rows("slowdown"):
        g[(r["build"], r["kernel"])].append(float(r["median_ns_per_iter"]))
    for k in sorted({k for _, k in g}):
        print(f"{k:<14} {st.median(g[('free-threaded', k)]) / st.median(g[('gil', k)]):.2f}x")
    head("5.5 sequential scan of shared data (bigdata, FT / GIL)")
    b = group("bigdata", *KEY)
    for s in ("10", "100", "500"):
        gil = b[("gil", "sequential", "list", "", "1", s)]
        ft = b[("free-threaded", "sequential", "list", "", "1", s)]
        ratios = sorted(float(f["seconds"]) / float(gr["seconds"]) for f, gr in zip(ft, gil))
        print(f"{s} MiB: FT {med(ft):.3f} s vs GIL {med(gil):.3f} s = {med(ft) / med(gil):.2f}x;"
              f" per-run ratios {ratios[0]:.1f}-{ratios[-1]:.1f}")
    head("5.5 scan cost, ns per record (median over rounds)")
    g = defaultdict(list)
    for r in rows("scancost"):
        g[(r["build"], r["size_mib"], r["kernel"])].append(float(r["median_ns_per_record"]))
    for s in ("10", "100", "500"):
        line = []
        for k in ("k4_compare", "k5_value", "k6_add", "k7_scan", "k8_scan_shared"):
            a, b2 = st.median(g[("free-threaded", s, k)]), st.median(g[("gil", s, k)])
            line.append(f"{k} {a:.0f}/{b2:.0f}={a / b2:.2f}x")
        print(f"{s} MiB: " + "  ".join(line))


def compat():
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "results", "compat.jsonl")
    snap = os.path.join(os.path.dirname(path), "top-pypi-snapshot.json")
    if not (os.path.exists(path) and os.path.exists(snap)):
        return
    import json
    head("Table 5 / Section 6: compiled packages among those that installed (free-threaded build)")
    top = {r["project"].lower() for r in json.load(open(snap))["rows"][:100]}
    ft = [json.loads(l) for l in open(path)]
    ft = [r for r in ft if r["build"] != "gil" and r["install"] == "ok"]
    for name, sel in (("top 100", lambda r: r["package"].lower() in top), ("hand-picked", lambda r: r["package"].lower() not in top),
                      ("all", lambda r: True)):
        rs = [r for r in ft if sel(r)]
        print(f"{name}: installed {len(rs)}, compiled {sum(1 for r in rs if r['import'].get('compiled'))}")


def followups():
    """Follow-up run (results/aws2/py3.14.8): printed with the paper's default folder only."""
    F = os.path.join(os.path.dirname(os.path.abspath(__file__)), "results", "aws2", "py3.14.8")
    if os.path.abspath(D) != os.path.abspath(os.path.join(os.path.dirname(F), "..", "aws", "py3.14.8")) or not os.path.isdir(F):
        return

    def load(name, *fields):
        g = defaultdict(list)
        with open(os.path.join(F, f"{name}.csv")) as f:
            for r in csv.DictReader(f):
                g[tuple(r[x] for x in fields)].append(r)
        return g

    k5 = ("workload", "build", "mode", "variant", "start_method", "workers", "size")
    g = load("ftprocs", *k5)
    head("Follow-up: processes on the free-threaded build (aws2/ftprocs)")
    print("GIL off in every free-threaded row:", all(r["gil_enabled"] == "False" for k, v in g.items() if k[1] == "free-threaded" for r in v))
    for w in ("1", "2", "4", "8", "16"):
        ft = med(g[("primes", "free-threaded", "threads", "-", "", w, "3000000")])
        gf = med(g[("primes", "gil", "processes", "-", "fork", w, "3000000")])
        fp = [med(g[("primes", "free-threaded", "processes", "-", sm, w, "3000000")]) for sm in ("fork", "forkserver", "spawn")]
        print(f"primes w={w}: FT threads {ft:.3f}, GIL fork {gf:.3f}, FT fork/forkserver/spawn {fp[0]:.3f}/{fp[1]:.3f}/{fp[2]:.3f};"
              f" FT threads faster than FT fork by {(fp[0] / ft - 1) * 100:.1f}%")
    big = {}
    for name, k in (("FT tuple", ("free-threaded", "threads", "tuple", "")), ("FT list", ("free-threaded", "threads", "list", "")),
                    ("GIL fork init", ("gil", "processes", "init", "fork")), ("FT fork init", ("free-threaded", "processes", "init", "fork")),
                    ("GIL fork arg", ("gil", "processes", "arg", "fork")), ("FT fork arg", ("free-threaded", "processes", "arg", "fork")),
                    ("FT forkserver arg", ("free-threaded", "processes", "arg", "forkserver"))):
        rs = g[("bigdata", *k, "16", "500")]
        big[name] = (med(rs), passes(rs))
        pp = big[name][1]
        print(f"{name:<18} {med(rs):.3f} s  passes {pp[0]:.3f}/{pp[1]:.3f}/{pp[2]:.3f}  {med(rs, 'peak_mem_mb'):.0f} MiB")
    print(f"FT tuple vs FT fork init: {big['FT fork init'][0] / big['FT tuple'][0]:.1f}x total, "
          f"{big['FT fork init'][1][2] / big['FT tuple'][1][2]:.1f}x warm pass")
    for it in ("100", "1000", "10000"):
        a = [med(g[("tiny", b, mo, "reuse", sm, "16", it)]) for b, mo, sm in
             (("free-threaded", "threads", ""), ("gil", "processes", "fork"), ("free-threaded", "processes", "fork"))]
        print(f"tiny {it} iters: FT threads {a[0]:.4f}, GIL fork {a[1]:.4f}, FT fork {a[2]:.4f}; FT fork / FT threads {a[2] / a[0]:.2f}x")

    head("Follow-up: shared state at 16 workers, processes under fork too (aws2/shared_fork)")
    g = load("shared_fork", "build", "mode", "variant", "start_method", "workers")
    for v in ("global_lock", "sharded", "local_merge"):
        out = []
        for lab, k in (("FT threads", ("free-threaded", "threads", v, "")), ("GIL forkserver", ("gil", "processes", v, "forkserver")),
                       ("GIL fork", ("gil", "processes", v, "fork")), ("FT fork", ("free-threaded", "processes", v, "fork"))):
            rs = g[(*k, "16")]
            out.append(f"{lab} {med(rs):.3f} [{rng(rs)}] {med(rs, 'peak_mem_mb'):.0f} MiB")
        print(f"{v}: " + " | ".join(out))

    head("Follow-up: first pass vs threads, 500 MiB, free-threaded (aws2/firstpass; pass 1 / pass 3)")
    g = load("firstpass", "variant", "workers")
    for w in ("1", "2", "4", "8", "16"):
        print(f"w={w:<3}" + "  ".join(f"{v} {passes(g[(v, w)])[0]:.3f}/{passes(g[(v, w)])[2]:.3f}" for v in ("list", "list_warm", "tuple")))

    head("Follow-up: tuple(list) conversion, median of 3 rounds (aws2/convcost)")
    c = defaultdict(list)
    with open(os.path.join(F, "convcost.csv")) as f:
        for r in csv.DictReader(f):
            c[(r["build"], r["size_mib"])].append(float(r["median_s"]))
    for k in sorted(c):
        print(f"{k[0]} {k[1]} MiB: {st.median(c[k]) * 1000:.1f} ms")

    head("Follow-up: perf counters (aws2/perf.txt)")
    scan = defaultdict(lambda: defaultdict(list))
    fut = defaultdict(list)
    for blk in open(os.path.join(F, "perf.txt")).read().split("# ")[1:]:
        lines = blk.strip().split("\n")
        h = lines[0].split()
        vals = {l.split(",")[2]: l.split(",")[0] for l in lines[1:] if l.count(",") > 3}
        if h[0] == "scan":
            for e, v in vals.items():
                if v[:1].isdigit():
                    scan[(h[1], h[2])][e].append(int(v))
        else:
            fut[h[1]].append(int(vals["syscalls:sys_enter_futex"]))
    per = {}
    for py in ("python3.14", "python3.14t"):
        per[py] = {e: (st.median(scan[(py, "passes=21")][e]) - st.median(scan[(py, "passes=1")][e])) / 20
                   for e in scan[(py, "passes=1")]}
        print(f"{py} per scan pass: " + ", ".join(f"{e} {v / 1e6:.2f}M" for e, v in per[py].items()))
    a, b = per["python3.14"], per["python3.14t"]
    print(f"FT/GIL per pass: cycles {b['cycles'] / a['cycles']:.2f}x, instructions {b['instructions'] / a['instructions']:.2f}x, "
          f"IPC {a['instructions'] / a['cycles']:.2f} vs {b['instructions'] / b['cycles']:.2f}, "
          f"LLC-load-misses {b['LLC-load-misses'] / a['LLC-load-misses']:.1f}x")
    print("futex calls, 1 pass, 16 threads (median): " + ", ".join(f"{k} {st.median(v):.0f}" for k, v in fut.items()))


SECTIONS = [primes, bigdata, forkfaults, shared, tiny, single, compat, followups]

if __name__ == "__main__":
    print(f"# {D}")
    for f in SECTIONS:
        f()
