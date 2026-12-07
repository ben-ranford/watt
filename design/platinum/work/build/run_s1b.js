const PAGE = await figma.getNodeByIdAsync('85:3146');
await figma.setCurrentPageAsync(PAGE);
const LOG = [];
const sleep = (ms)=>new Promise(r=>setTimeout(r,ms));
async function loadFor(root){
  const seen = new Set();
  for (const t of root.findAll(n=>n.type==='TEXT')) {
    const f = t.fontName; if (f===figma.mixed) { for (const s of t.getRangeAllFontNames(0,t.characters.length)) { const k=s.family+s.style; if(!seen.has(k)){seen.add(k); await figma.loadFontAsync(s);} } continue; }
    const k=f.family+f.style; if(!seen.has(k)){seen.add(k); await figma.loadFontAsync(f);}
  }
}
async function setT(node, s, opts){
  await figma.loadFontAsync(node.fontName);
  node.characters = s;
  if (opts && opts.w) { node.textAutoResize='HEIGHT'; node.resize(opts.w, node.height); }
}
function byName(root, name, type){ return root.findOne(n=>n.name===name && (!type||n.type===type)); }
function allByName(root, name, type){ return root.findAll(n=>n.name===name && (!type||n.type===type)); }
function tx(root, s){ return root.findOne(n=>n.type==='TEXT' && n.characters===s); }
function P(inst, obj){
  const props = inst.componentProperties; const m = {};
  for (const k of Object.keys(obj)) {
    const key = Object.keys(props).find(x=>x===k || x.startsWith(k+'#'));
    if (!key) throw new Error('no prop '+k+' on '+inst.name+' have '+Object.keys(props).join(','));
    m[key]=obj[k];
  }
  inst.setProperties(m);
}
function statusItem(b){ return b.findOne(n=>n.type==='INSTANCE' && n.name==='Status Item'); }
function secState(sec){ let s = sec.getSharedPluginData('wattplat','st'); return s? JSON.parse(s) : {nextX:60}; }
async function getSection(name, rowH, y){
  let sec = PAGE.children.find(n=>n.type==='SECTION' && n.name===name);
  if (!sec) { sec = figma.createSection(); sec.name = name; sec.x = 0; sec.y = y; sec.resizeWithoutConstraints(400, 400); sec.setSharedPluginData('wattplat','st', JSON.stringify({nextX:60,rowH})); }
  return sec;
}
// add a Light+Dark pair cloned from base boards. edit(b, ctx) mutates each clone.
async function addPair(sec, name, lightBase, darkBase, edit){
  const st = secState(sec); const rowH = st.rowH;
  const lb = await figma.getNodeByIdAsync(lightBase); const db = await figma.getNodeByIdAsync(darkBase);
  const out = [];
  let w = 0;
  for (const [mode, base] of [['Light', lb], ['Dark', db]]) {
    const c = base.clone();
    c.name = name + ' / ' + mode;
    sec.appendChild(c);
    await loadFor(c);
    await edit(c, {dark: mode==='Dark', mode});
    c.x = st.nextX; c.y = mode==='Light' ? 80 : 80 + rowH;
    w = Math.max(w, c.width);
    out.push(c.id+' '+c.name+' '+Math.round(c.width)+'x'+Math.round(c.height));
  }
  st.nextX += w + 80;
  sec.setSharedPluginData('wattplat','st', JSON.stringify(st));
  sec.resizeWithoutConstraints(st.nextX, 80 + rowH*2 + 40);
  return out;
}
async function resetSection(sec){
  for (const c of [...sec.children]) c.remove();
  const st = secState(sec); st.nextX = 60; sec.setSharedPluginData('wattplat','st', JSON.stringify(st));
}
function rm(p, idxs){ [...idxs].sort((a,b)=>b-a).forEach(i=>p.children[i].remove()); }
async function setPanel(b,o){
  const p=byName(b,'Status Panel','FRAME'); let hdr=p.children[0];
  const detach = !!o.detach;
  if (detach) hdr = hdr.detachInstance(); else P(hdr,{Reading:o.reading, Detail:o.detail});
  const st = hdr.findOne(n=>n.name==='State'&&n.type==='TEXT'); await setT(st,o.state);
  if (detach) { await setT(hdr.findOne(n=>n.name==='Reading'&&n.type==='TEXT'), o.reading); await setT(hdr.findOne(n=>n.name==='Detail'&&n.type==='TEXT'), o.detail); }
  if (o.detach) { const d=hdr.findOne(n=>n.name==='Detail'&&n.type==='TEXT'); d.textAutoResize='HEIGHT'; d.resize(260,d.height); }
  if (o.warn) {
    const ic = await figma.getNodeByIdAsync('I92:5382;15:21');
    const g = hdr.findOne(n=>n.type==='INSTANCE'&&n.name==='Watt / Glyph / Bolt');
    g.swapComponent(ic.mainComponent); g.rescale(0.5);
  }
  P(statusItem(b),{Reading:o.bar});
  return p;
}
function rowv(p,i,label,value){ P(p.children[i],{Label:label,Value:value}); }
async function tmpl(p){ // templates cloned from pristine panel
  const T = { title: tx(p,'Battery').clone(), cap: tx(p,'96 W USB‑C charger').clone(), btn: p.children[p.children.length-1].children[0].clone(), alert: (await figma.getNodeByIdAsync('I92:5382;15:21')).mainComponent };
  for (const k of ['title','cap','btn']) PAGE.appendChild(T[k]);
  T.done = ()=>{ for (const k of ['title','cap','btn']) T[k].remove(); };
  return T;
}
function mkH(name, gap){ const f=figma.createFrame(); f.name=name; f.fills=[]; f.layoutMode='HORIZONTAL'; f.itemSpacing=gap||8; f.counterAxisAlignItems='CENTER'; f.primaryAxisSizingMode='AUTO'; f.counterAxisSizingMode='AUTO'; return f; }
function mkV(name, gap){ const f=figma.createFrame(); f.name=name; f.fills=[]; f.layoutMode='VERTICAL'; f.itemSpacing=gap||2; f.primaryAxisSizingMode='AUTO'; f.counterAxisSizingMode='AUTO'; return f; }
async function mkTwoLineRow(p, idx, T, title, sub, btn, warn){
  const row = mkH('Row', 8); row.primaryAxisAlignItems='SPACE_BETWEEN';
  p.insertChild(idx,row); row.layoutSizingHorizontal='FILL';
  const left = mkV('Text',2); row.appendChild(left);
  const t = T.title.clone(); await setT(t,title); t.textAutoResize='WIDTH_AND_HEIGHT';
  if (warn) { const h=mkH('Title',4); left.appendChild(h); const g=T.alert.createInstance(); h.appendChild(g); g.rescale(0.5); h.appendChild(t); } else left.appendChild(t);
  if (sub) { const s=T.cap.clone(); await setT(s,sub); s.textAutoResize='WIDTH_AND_HEIGHT'; left.appendChild(s); }
  if (btn) { const bt=T.btn.clone(); P(bt,{Label:btn}); row.appendChild(bt); }
  return row;
}
const sec = await getSection('Platinum / Parity additions / Menu bar & status panel', 560, 6900);
await resetSection(sec);
const L='87:1675', D='87:1973', N='Platinum / Panel / ';
const res=[];
const rowsStd = (p)=>{ rowv(p,2,'Charger input','65.0 W'); rowv(p,4,'System draw','22.9 W'); };
res.push(...await addPair(sec,N+'Full on Adapter',L,D, async (b)=>{
  const p=await setPanel(b,{detach:true,state:'Full',reading:'22.9 W',detail:'100% · running straight off the charger',bar:'0.0 W'});
  rowsStd(p); rm(p,[6,7,8,9,10,11]);
}));
res.push(...await addPair(sec,N+'Charging Paused',L,D, async (b)=>{
  const p=await setPanel(b,{detach:true,state:'Holding at 80%',reading:'0.0 W',detail:'Because Optimised Battery Charging is on. Charging resumes before you usually unplug.',bar:'0.0 W'});
  rowv(p,2,'Charger input','22.9 W'); rowv(p,4,'System draw','22.9 W'); rm(p,[6,7,8,9,10,11]);
}));
res.push(...await addPair(sec,N+'Charger Cannot Keep Up',L,D, async (b)=>{
  const p=await setPanel(b,{detach:true,warn:true,state:'Charger can’t keep up',reading:'−6.3 W',detail:'Because your Mac draws 71.3 W and this charger gives 65.0 W. The battery covers the rest.',bar:'−6.3 W'});
  rowv(p,2,'Charger input','65.0 W'); rowv(p,4,'System draw','71.3 W'); rm(p,[6,7,8,9,10,11]);
}));
res.push(...await addPair(sec,N+'No Reading',L,D, async (b)=>{
  const p=byName(b,'Status Panel','FRAME'); const T=await tmpl(p);
  await setPanel(b,{detach:true,warn:true,state:'No reading',reading:'− − W',detail:'Usually right after wake. Watt? tries again every few seconds.',bar:'− − W'});
  rm(p,[2,3,4,5,6,7,8,9,10,11]);
  await mkTwoLineRow(p,2,T,'Try now',null,'Try Again',false);
  T.done();
}));
res.push(...await addPair(sec,N+'Desktop Mac',L,D, async (b)=>{
  const p=await setPanel(b,{detach:true,state:'Drawing',reading:'38.2 W',detail:'No battery, so it’s all draw',bar:'38.2 W'});
  rm(p,[2,3,4,5,6]);
}));
return res.join('\n');
