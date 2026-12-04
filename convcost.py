#!/usr/bin/env python3
"""Cost of converting the bigdata records from a list to a tuple.

    python convcost.py            # CSV: build,size_mib,records,median_s,min_s,max_s

The records are built as a list (as bench.py does), then tuple(records) is
timed REPEATS times, in the thread that built the list. This is the one-off
cost of the "keep large read-only data in a tuple" advice.
"""
import statistics as st
import time

from bench import build_info, make_records

REPEATS = 7

print("build,size_mib,records,median_s,min_s,max_s")
build, _ = build_info()
for size in (10, 100, 500):
    records = make_records(size)
    times = []
    for _ in range(REPEATS):
        t0 = time.perf_counter()
        t = tuple(records)
        times.append(time.perf_counter() - t0)
        del t
    print(f"{build},{size},{len(records)},{st.median(times):.5f},{min(times):.5f},{max(times):.5f}")
    del records
