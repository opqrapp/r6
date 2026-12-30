from pathlib import Path
from statistics import median
import csv,re,math,os
os.chdir(Path(__file__).resolve().parent)
def read(name):
    with open(name) as f: return list(csv.DictReader(f))
def med(group,key):
    return median(float(r[key]) for r in group)
def peak(file):
    return int(re.search(r'(\d+) +maximum resident set size', file.read_text())[1])/2**20
def compare(name,vals):
    a,b=vals
    print(f"{name},{a:.6f},{b:.6f},{a/b:.4f}")
full=read("full.csv")
assert len(full)==36
print("metric,old,current,ratio")
for key in ["ms","peak_rss_bytes","footprint_bytes"]:
    for step in ["model","split"]:
        compare(step+"_"+key.replace("_bytes","_MiB"),[med([r for r in full if r['model']==m and r['step']==step],key)/(1 if key=="ms" else 2**20) for m in ["swift","blood"]])
with open("durable-summary.csv","w") as out:
    out.write("operation,p50_ms,p95_ms,peak_rss_MiB\n")
for title in ['import','durable']:
    series=[read(f'{title}-{i}.csv') for i in range(1,7)]
    for op,n in (dict(import_=1) if title=='import' else dict(open=1,make_copy=1,insert_commit=32,sync_insert=32,delete_commit=32,sync_delete=32,seek_after_edits=1000)).items():
        op=op.rstrip('_')
        rows=[[r for r in s if r['operation']==op] for s in series]
        assert all(len(x)==n for x in rows)
        ms=[sorted(float(r['ms']) for r in x) for x in rows]
        p95=median(x[math.ceil(.95*n)-1] for x in ms) if n>1 else ''
        rss=median(max(int(r['peak_rss_bytes']) for r in x) for x in rows)/2**20
        with open("durable-summary.csv","a") as out:
            print(f"{op},{median(map(median,ms)):.6f},{p95},{rss:.3f}", file=out)
if Path('file-old-6.txt').exists():
    for idx,key in enumerate(['decode','encode','rss']):
        compare('file_'+key,[median(peak(path.with_suffix('.time')) if idx==2 else int(path.read_text().split()[idx])/1e6 for path in sorted(Path().glob(f'file-{m}-*.txt'))) for m in ['old','current']])
if Path('db-old-2.txt').exists() and 'splice' in Path('db-old-2.txt').read_text():
    for op in ['create','read','partial','full','list','peak','splice']:
        vals=[]
        for m in (['old'] if op=='splice' else ['old','new']):
            data=[]
            for i in [1,2]:
                path=Path(f'db-{m}-{i}.txt')
                a=[float(x.split()[1]) for x in path.read_text().splitlines() if x.startswith(op+' ')]
                if op=='peak':
                    data.append(a[0]/2**20 if m=='old' else peak(path.with_suffix('.time')))
                else:
                    assert len(a)==(1 if op=='create' else 4)
                    data.extend(a)
            vals.append(median(data))
        if op=='splice': print(f"db_splice,{vals[0]:.6f},,")
        else: compare('db_'+op,vals)
