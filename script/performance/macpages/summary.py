"""Medians of six process-level statistics, with all 1,000 seeks per process."""
import csv
import sys
from pathlib import Path
from statistics import median


def group(path, model, total):
    with path.open() as f:
        rows = list(csv.DictReader(f))
    pages = total // 256
    order = [(i * 104729) % pages for i in range(1000)] + [0, pages // 2, pages - 1]
    assert [int(row["page"]) for row in rows] == order
    assert all(row["model"] == ("swift" if model == "swift" else "mac") and int(row["rows"]) == total for row in rows)
    result = []
    for row in rows[:1000]:
        read, split, encode = (int(row[key]) / 1e6 for key in ("load_ns", "split_ns", "encode_ns"))
        result.append(dict(load=read, split=split, encode=encode, model=read + split, utf8=read + split + encode))
    peak, footprint = (max(int(r[key]) for r in rows) / 2**20 for key in ("peak_rss_bytes", "footprint_bytes"))
    return result, peak, footprint


folder = Path(sys.argv[1])
out = csv.writer(sys.stdout, lineterminator="\n")
out.writerow(["rows", "access", "metric", "unit", "swift_median", "mac_median", "ratio", "swift_p95", "mac_p95"])
for label, total in (("small", 10240), ("billion", 1_000_000_000)):
    for access in ("mac", "isolated"):
        groups = [[group(folder / f"{m}-{label}-{i}.csv", m, total) for i in range(1, 7)] for m in ("swift", access)]
        for key in ("load", "split", "encode", "model", "utf8"):
            samples = [[sorted(r[key] for r in rows) for rows, _, _ in version] for version in groups]
            a, b = (median(map(median, v)) for v in samples)
            p, q = (median(t[949] for t in v) for v in samples)
            out.writerow([total, access, key, "ms", f"{a:.6f}", f"{b:.6f}", f"{a/b:.3f}", f"{p:.6f}", f"{q:.6f}"])
        for index, key in ((1, "peak_rss"), (2, "max_sampled_footprint")):
            a, b = (median(stats[index] for stats in version) for version in groups)
            out.writerow([total, access, key, "MiB", f"{a:.3f}", f"{b:.3f}", f"{a/b:.3f}", "", ""])
