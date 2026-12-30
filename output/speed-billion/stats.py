import csv,statistics as s
from pathlib import Path
for size in ['small','billion']:
    for model in ['swift','blood']:
        rows=list(csv.DictReader(Path(f'{model}-{size}.csv').open()))
        n=int(rows[0]['rows'])//256
        assert len(rows)==1003 and [int(r['page']) for r in rows]==[(i*104729)%n for i in range(1000)]+[0,n//2,n-1]
        print(size,model)
        for metric in ['load_ns','split_ns','ms']:
            a=sorted(float(r[metric])/(1 if metric=='ms' else 1e6) for r in rows[:1000])
            print(metric,round(s.median(a),6),round(a[949],6))
        for key in ('peak_rss_bytes','footprint_bytes'):
            print(key,round(max(int(row[key]) for row in rows)/1048576,3))
    t=[int(r[3])/1e6 for r in csv.reader(Path(f'layout-{size}.csv').open())]
    assert len(t)==1003
    print('CoreText',s.median(t[:1000]),sorted(t[:1000])[949])
for r in csv.DictReader(open('summary.csv')):
    print(r['metric'],r['version'],round(float(r['median_run_p50']),5))
