import glob,re,os,subprocess,json
A='/cursor/stores/user/grok-bot/agents/4c94dc2d-efa6-4f56-a48b-59ec8bb3ccc1/assets/'
done=set(os.path.basename(p)[:-4] for p in glob.glob('png/*.png'))
n=0
for f in sorted(glob.glob(A+'*.txt'),key=os.path.getmtime):
    t=open(f,errors='ignore').read()
    m=re.search(r'"export":\s*\{\s*"nodeId":\s*"([^"]+)",\s*"url":\s*"([^"]+\.png)"',t)
    if not m: continue
    nid=m.group(1).replace(':','-'); url=m.group(2)
    if nid in done: continue
    r=subprocess.run(['curl','-sf','-L','-o','png/%s.png'%nid,url])
    n+=1
    if r.returncode: print('FAIL',nid,r.returncode)
print('fetched',n,'total',len(glob.glob('png/*.png')))
