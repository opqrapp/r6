from pathlib import Path
from statistics import median
import re

groups=[]
for label in ('old','new'):
    samples=[]
    for logfile in Path(__file__).resolve().parent.glob('remote-'+label+'-baseline-*.log'):
        data=logfile.read_text()
        assert 'PASS' in data
        values=[float(re.search(pattern,data).group(1)) for pattern in [r'generation ([0-9.]+)s',r'insert ([0-9.]+)ms',r'delete ([0-9.]+)ms',r'events=64 ([0-9.]+)ms',r'([0-9]+) +maximum resident set']]
        samples.append(values)
    assert len(samples)==3
    values=[median(v) for v in zip(*samples)]
    values[-1]/=2**20
    groups.append(values)
for key,a,b in zip(['seed_s','insert_ms','delete_ms','fetch_ms','rss_mib'],*groups):
    print(f'{key},{a:.6f},{b:.6f},{a/b:.4f}')
