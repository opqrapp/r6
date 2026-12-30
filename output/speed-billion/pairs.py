from pathlib import Path
from statistics import median
import csv

for size in ['small','billion']:
    for model in ['swift','blood']:
        groups=[]
        for i in range(1,7):
            with Path(f'pairs/{model}-{size}-{i}.csv').open() as source:
                rows=list(csv.DictReader(source))
            n=int(rows[0]['rows'])//256
            assert len(rows)==1003
            assert n==(40 if size=='small' else 3906250)
            assert [int(r['page']) for r in rows]==[(i*104729)%n for i in range(1000)]+[0,n//2,n-1]
            groups.append(rows[:1000])
        print(size,model)
        for key in ('load_ns','split_ns','ms'):
            series=[sorted(float(r[key])/(1 if key=='ms' else 1e6) for r in group) for group in groups]
            print(key,'median %.6f p95 %.6f'%(median(map(median,series)),median(rs[949] for rs in series)))
        for key in ('peak_rss_bytes','footprint_bytes'):
            peaks=[max(int(r[key]) for r in group)/1048576 for group in groups]
            print(key,'median %.3f max %.3f'%(median(peaks),max(peaks)))
