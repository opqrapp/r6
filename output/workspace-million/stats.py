from pathlib import Path
from statistics import median
import csv

root = Path(__file__).resolve().parent

def samples(prefix):
    result = []
    for i in range(1, 7):
        rows = [line.split() for line in (root / f"{prefix}section-{i}.txt").read_text().splitlines()]
        assert [r[0] for r in rows] == ['open'] + ['load','split','insert','delete'] * (1 if prefix else 12)
        times = {r[0]: float(r[1]) for r in rows[:5]}
        times['ready'] = times['open'] + times['load']
        times['total'] = sum(float(r[1]) for r in rows[:5])
        times['peak_MiB'] = int(rows[4][2]) / 2**20
        if not prefix:
            times['peak_12_MiB'] = max(int(r[2]) for r in rows) / 2**20
            for j, key in enumerate(['first','next','last','prev']):
                times[key] = median(float(r[1]) for r in rows[1+4*j::16][int(j==0):])
        result.append(times)
    return {key: median(r[key] for r in result) for key in result[0]}

old, new = samples('old-'), samples('')
with (root / 'summary.csv').open('w') as f:
    writer = csv.writer(f, lineterminator='\n')
    writer.writerow(['metric','69264ddd','current','ratio'])
    for key, value in new.items():
        writer.writerow([key,old.get(key,''),round(value,7),round(old[key]/value,3) if key in old else ''])
