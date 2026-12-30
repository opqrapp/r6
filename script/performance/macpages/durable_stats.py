import csv
from collections import defaultdict
from math import ceil
from pathlib import Path
from statistics import median

dest = Path(__file__).resolve().parents[3] / "output/macpages"
with (dest / "durable-summary.csv").open("w") as f:
    output = csv.writer(f, lineterminator="\n")
    output.writerow(["size", "operation", "samples", "p50_ms", "p95_ms", "peak_rss_MiB", "max_sampled_footprint_MiB"])
    for size in ("small", "billion"):
        groups = defaultdict(list)
        for row in csv.DictReader((dest / f"{size}-durable.csv").open()):
            groups[row["operation"]].append(row)
        assert {k:len(v) for k,v in groups.items()} == dict(open=1, make_copy=1, insert_commit=32,
            sync_insert=32, delete_commit=32, sync_delete=32, seek_after_edits=1000)
        for name, series in groups.items():
            times = sorted(float(r["ms"]) for r in series)
            peak = [round(max(int(r[key]) for r in series)/2**20,3) for key in ("peak_rss_bytes","footprint_bytes")]
            p95 = times[ceil(len(series)*.95)-1] if len(series)>1 else ""
            output.writerow([size,name,len(series),round(median(times),6),p95,*peak])
