from pathlib import Path
from statistics import median
import csv

root = Path(__file__).resolve().parent

def samples(prefix):
    result = []
    for i in range(1, 7):
        rows = [line.split() for line in (root / f"{prefix}section-{i}.txt").read_text().splitlines()]
        assert [r[0] for r in rows] == ['open','load','split'] + ['insert','delete'] * 12 + ['load'] * (0 if prefix else 11)
        times = {r[0]: float(r[1]) for r in rows[:5]}
        times['ready'] = times['open'] + times['load']
        times['total'] = sum(float(r[1]) for r in rows[:5])
        times['peak_MiB'] = int(rows[4][2]) / 2**20
        for k in ('insert','delete'):
            times['repeat_'+k] = median([float(r[1]) for r in rows if r[0] == k][1:])
        times['peak_12_MiB'] = max(int(r[2]) for r in rows[:27]) / 2**20
        if not prefix:
            for j, key in enumerate(['next','last','prev','first']):
                times[key] = median(float(r[1]) for r in rows[27+j::4])
            times['peak_navigation_MiB'] = max(int(r[2]) for r in rows) / 2**20
        result.append(times)
    return {key: median(r[key] for r in result) for key in result[0]}

old, new = samples('old-'), samples('')
with (root / 'summary.csv').open('w') as f:
    writer = csv.writer(f, lineterminator='\n')
    writer.writerow(['metric','69264ddd','current','ratio'])
    for key, value in new.items():
        writer.writerow([key,old.get(key,''),round(value,7),round(old[key]/value,3) if key in old else ''])
