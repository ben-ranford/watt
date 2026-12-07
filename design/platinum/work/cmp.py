import re,glob,collections
boards={}
for f in glob.glob('P_*.txt'):
    cur=None
    for line in open(f):
        line=line.rstrip('\n')
        if line.startswith('BOARD '):
            m=re.match(r'BOARD (\S+) (.*?) modes:(.*)',line); cur=m.group(1); boards[cur]={'name':m.group(2),'mode':m.group(3),'lines':[]}
        elif cur: boards[cur]['lines'].append(re.sub(r'\b[I]?\d+:\d+(;\d+:\d+)*\b','',line))
names={b['name']:k for k,b in boards.items()}
print(len(boards),'boards')
for n,k in names.items():
    if n.endswith('/ Light') or n.endswith('Light'):
        for suf in ['Dark','Graphite','Graphite Dark']:
            d=n.rsplit('Light',1)[0]+suf
            if d in names:
                a=boards[k]['lines']; b=boards[names[d]]['lines']
                diff=[ (x,y) for x,y in zip(a,b) if x!=y]
                print(n,'vs',suf,'lines',len(a),len(b),'diffs',len(diff))
                for x,y in diff[:4]: print('   L:',x[:200]);print('   D:',y[:200])
