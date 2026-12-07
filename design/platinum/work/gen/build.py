import json,re,os
W='/workspace/watt-platinum-spec/'
pairs=json.load(open(W+'work/pairs.json'))
idx=json.load(open(W+'work/board_index.json'))
byid={b['node']:b for b in idx}
FILE='9DKDgUfEqidZdZQEVlQgLS'
def link(n): return f'https://www.figma.com/design/{FILE}/?node-id={n.replace(":","-")}'
def P(base):
    k='Platinum / '+base
    v=pairs[k]; s=[]
    for m in ('Light','Dark','Graphite','Graphite Dark'):
        if m in v: s.append(f'{m[0] if m in ("Light","Dark") else ("G" if m=="Graphite" else "GD")} `{v[m]}`')
    return ' / '.join(s)
def fn(n): return byid[n]['file'].replace('assets/','')

# ---------- tokens
tok=open(W+'work/tokens.txt').read().split('\n')
prims={};colors=[];metrics=[];types=[]
sec=None
for l in tok:
    if l.startswith('COLLECTION'):
        sec=l.split()[2]; continue
    if ' | ' not in l: continue
    p=[x.strip() for x in l.split(' | ')]
    if sec=='Primitives': prims[p[0]]=p[2].split('=')[1]
    elif sec=='Color':
        vals={}
        for x in p[2:]:
            m,v=x.split('=',1); vals[m]=v.split(' >')[0]
        alias=p[2].split(' >')[1] if ' >' in p[2] else ''
        colors.append((p[0],vals,alias))
    elif sec=='Metrics': metrics.append((p[0],p[2].split('=')[1]))
    elif sec=='Type': types.append((p[0],p[2].split('=')[1]))
ct='| Token | Blue (light) | Graphite (light) | Blue Dark | Graphite Dark | Light alias |\n|---|---|---|---|---|---|\n'
for n,v,a in colors:
    ct+=f"| `{n}` | `{v['Blue']}` | `{v['Graphite']}` | `{v['Blue Dark']}` | `{v['Graphite Dark']}` | {('`'+a+'`') if a else ''} |\n"
pt='| Primitive | Hex |\n|---|---|\n'+''.join(f'| `{k}` | `{v}` |\n' for k,v in prims.items())
mt='| Token | Value (pt) |\n|---|---|\n'+''.join(f'| `{k}` | {v} |\n' for k,v in metrics)
tt='| Token | Value |\n|---|---|\n'+''.join(f'| `{k}` | {v} |\n' for k,v in types)

# ---------- board index tables
def table_for(prefixes):
    rows=[]
    for base,v in pairs.items():
        short=base.replace('Platinum / ','')
        if any(short.startswith(p) for p in prefixes):
            rows.append(short)
    return rows
def boardsize(n):
    return ''
open(W+'work/gen/tokens_md.txt','w').write(json.dumps(dict(ct=ct,pt=pt,mt=mt,tt=tt)))
