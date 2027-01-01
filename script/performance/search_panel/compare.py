"""Build two Blood desktop cores and compare CPU work on the same search gestures."""
import csv
import math
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
FONTS = ROOT / "apps/desktop/Vendor/NanumSquareNeo"
ROUNDS = 6
CASES = ("first", "last", "narrow", "history", "scene", "move", "query", "refresh",
         "request", "receive", "reflow", "explorer", "inbox", "settings", "trash", "shortcuts",
         "organizations", "palette", "update", "file")


def build(ref, out):
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        archive = Path(tmp) / "source.tar"
        subprocess.run(["git", "archive", "-o", archive, ref, "apps/desktop/BloodUI",
                        "packages", "docs/ui-glossary.md"], cwd=ROOT, check=True)
        subprocess.run(["tar", "-xf", archive, "-C", tmp], check=True)
        for source, label in ((tmp, "before"), (ROOT, "after")):
            subprocess.run(["bash", HERE / "build.sh", source, out / label], cwd=ROOT, check=True)


def measure(out):
    reference = None
    for n in range(ROUNDS):
        order = ("before", "after") if n % 2 == 0 else ("after", "before")
        for label in order:
            stem = out / f"{label}-{n + 1}"
            trace = stem.with_suffix(".jsonl")
            with stem.with_suffix(".csv").open("wb") as data, trace.open("wb") as controls:
                subprocess.run([out / label, FONTS], stdout=data, stderr=controls, check=True)
            if reference is None:
                reference = trace.read_bytes()
            if not reference or trace.read_bytes() != reference:
                raise ValueError(f"Control labels, geometry or actions differ in {trace}")


def quantile(values, fraction):
    return sorted(values)[math.ceil(fraction * len(values)) - 1]


def report(out):
    times = {name: [[], []] for name in CASES}
    reference = None
    for version, label in enumerate(("before", "after")):
        for n in range(ROUNDS):
            with (out / f"{label}-{n + 1}.csv").open() as data:
                rows = list(csv.DictReader(data))
            outputs = [(r["scenario"], r["iteration"], r["output"]) for r in rows]
            if reference is None:
                reference = outputs
            if outputs != reference:
                raise ValueError(f"Different frame counts or selections in {label}-{n + 1}")
            for row in rows:
                times[row["scenario"]][version].append(int(row["ns"]) / 1000)
    print("scenario,before_p50_us,after_p50_us,before_p95_us,after_p95_us,delta_p50_pct")
    for scenario, (before, after) in times.items():
        if len(before) != len(after) or len(after) != 300 * ROUNDS:
            raise ValueError(f"Missing samples for {scenario}")
        a, b = statistics.median(before), statistics.median(after)
        print(f"{scenario},{a:.3f},{b:.3f},{quantile(before, .95):.3f},"
              f"{quantile(after, .95):.3f},{100 * (b / a - 1):+.2f}")


if __name__ == "__main__":
    (ROOT / ".build").mkdir(exist_ok=True)
    folder = Path(tempfile.mkdtemp(prefix="search-panel-", dir=ROOT / ".build"))
    print(f"Samples in {folder}", file=sys.stderr)
    build(sys.argv[1] if len(sys.argv) > 1 else "19b12dd4", folder)
    measure(folder)
    report(folder)
