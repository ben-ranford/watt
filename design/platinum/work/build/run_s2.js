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
const sec = await getSection('Platinum / Parity additions / First run', 460, 8340);
const res=[]; const N='Platinum / First Run / ';
const WL='89:2441',WD='89:3194', OL='89:2526',OD='89:3204', AL='89:2694',AD='89:3225', PL='89:2873',PD='89:3249', TL='89:2982',TD='89:3276', CL='89:3112',CD='89:3298';
const sh = (b)=>b.findOne(n=>n.type==='INSTANCE'&&n.name==='Watt / Step Header');
const btnRow = (b)=>byName(b,'Buttons','FRAME');
const btns = (b)=>btnRow(b).children.filter(c=>c.type==='INSTANCE');
res.push(...await addPair(sec,N+'1b Welcome Desktop',WL,WD, async (b)=>{
  P(sh(b),{Message:'Watt? sits in your menu bar and shows what your Mac is using.'});
}));
res.push(...await addPair(sec,N+'2c Helper Install Offer',OL,OD, async (b)=>{
  P(sh(b),{Message:'The helper lets Watt? show how much power your CPU, GPU and Neural Engine use. macOS only shares those readings with tools that have administrator access, so it asks for your password once. It also keeps Watt? in a protected folder, so only genuine Watt? updates can replace it. Everything else works without it.'});
  P(btns(b)[1],{Label:'Install Helper…'});
}));
res.push(...await addPair(sec,N+'2d Helper Installing',OL,OD, async (b)=>{
  P(sh(b),{Message:'The helper lets Watt? show how much power your CPU, GPU and Neural Engine use. macOS only shares those readings with tools that have administrator access, so it asks for your password once. It also keeps Watt? in a protected folder, so only genuine Watt? updates can replace it. Everything else works without it.'});
  P(btns(b)[1],{Label:'Install Helper…', State:'Disabled'});
}));
res.push(...await addPair(sec,N+'3b Allow the Helper with Cancel',AL,AD, async (b)=>{
  const r=btnRow(b); const def=btns(b)[0]; const c=def.clone(); r.insertChild(r.children.indexOf(def),c); P(c,{Type:'Normal',Label:'Cancel'});
}));
res.push(...await addPair(sec,N+'5b Pick the Number No Battery',PL,PD, async (b)=>{
  P(sh(b),{Message:'No battery here, so it’s Draw or Components.'});
  const content = byName(b,'Content','FRAME');
  const opt = (name)=>content.children.find(c=>c.name==='Option · '+name);
  const o = {delta:opt('Delta'),charger:opt('Charger'),draw:opt('Draw'),comp:opt('Components')};
  const set = async (f,label,val,desc,state)=>{ const rb=f.children[0]; P(rb,{Label:label,Value:val}); if(state) P(rb,{State:state}); const d=f.findOne(n=>n.type==='TEXT'); await setT(d,desc); };
  await set(o.draw,'System Draw','On','What your Mac uses right now. 38.2 W');
  await set(o.comp,'Per Component','Off','Optional CPU and GPU readings.');
  await set(o.delta,'Battery Delta','Off','This Mac doesn’t have a battery.','Disabled');
  await set(o.charger,'Charger Input','Off','This Mac doesn’t have a battery.','Disabled');
  content.insertChild(1,o.draw); content.insertChild(2,o.comp); content.insertChild(3,o.delta); content.insertChild(4,o.charger);
}));
res.push(...await addPair(sec,N+'6b That’s It Save Failed',TL,TD, async (b)=>{
  const content = byName(b,'Content','FRAME'); const login=byName(content,'Login','FRAME');
  const src = await figma.getNodeByIdAsync('89:2957'); const cap = src.clone();
  const wrap = mkH('Error',0); wrap.paddingLeft=44;
  content.insertChild(content.children.indexOf(login)+1, wrap); wrap.layoutSizingHorizontal='FILL';
  wrap.appendChild(cap); await setT(cap,'Couldn’t save your preferences. Try again.'); cap.textAutoResize='WIDTH_AND_HEIGHT';
}));
res.push(...await addPair(sec,N+'0 Setup Unavailable',TL,TD, async (b)=>{
  const content = byName(b,'Content','FRAME'); byName(content,'Login','FRAME').remove();
  P(b.findOne(n=>n.type==='INSTANCE'&&n.name==='Title Bar'),{Title:'Setup'});
  P(sh(b),{Title:'This step isn’t available.', Message:'Close the window and Watt? keeps running.'});
  P(btns(b)[0],{Label:'Close'});
}));
res.push(...await addPair(sec,N+'8b Setup Can Wait Save Failed',CL,CD, async (b)=>{
  const cm = byName(b,'Coach Mark','FRAME'); const body = cm.children[1]; const cap = body.clone();
  cm.insertChild(2, cap); await setT(cap,'Couldn’t save. Try again.');
}));
return res.join('\n');
