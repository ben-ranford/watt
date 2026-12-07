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
const sec = await getSection('Platinum / Parity additions / Proposed, not on main yet', 560, 12060);
const res=[]; const L='87:1675', D='87:1973', N='Platinum / Proposed / ';
async function promptBox(p, idx, T, o){
  const box = mkV('Prompt',4); box.paddingLeft=box.paddingRight=0; box.paddingTop=box.paddingBottom=4;
  p.insertChild(idx, box); box.layoutSizingHorizontal='FILL';
  const t=T.title.clone(); await setT(t,o.title); t.textAutoResize='WIDTH_AND_HEIGHT'; box.appendChild(t);
  const s=T.cap.clone(); await setT(s,o.sub); s.textAutoResize='HEIGHT'; box.appendChild(s); s.layoutSizingHorizontal='FILL';
  const bt=T.btn.clone(); P(bt,{Label:o.btn}); box.appendChild(bt);
}
res.push(...await addPair(sec,N+'Panel / Charger Identity USB-C',L,D, async (b)=>{
  const p=byName(b,'Status Panel','FRAME'); const T=await tmpl(p);
  await setT(tx(p,'96 W USB‑C charger'),'96 W Apple · USB-C');
  const s=T.cap.clone(); p.insertChild(4,s); await setT(s,'Serial C0X123456789'); T.done();
}));
res.push(...await addPair(sec,N+'Panel / Charger Identity MagSafe',L,D, async (b)=>{
  const p=byName(b,'Status Panel','FRAME'); const T=await tmpl(p);
  await setT(tx(p,'96 W USB‑C charger'),'140 W Apple · MagSafe');
  const s=T.cap.clone(); p.insertChild(4,s); await setT(s,'Serial C0YB7654321'); T.done();
}));
res.push(...await addPair(sec,N+'Panel / Low Power Mode Confirmed',L,D, async (b)=>{
  const p=byName(b,'Status Panel','FRAME'); const T=await tmpl(p);
  const s=T.cap.clone(); p.insertChild(1,s); await setT(s,'Low Power Mode on'); T.done();
}));
res.push(...await addPair(sec,N+'Panel / Low Power Mode Helper Setup',L,D, async (b)=>{
  const p=byName(b,'Status Panel','FRAME'); const T=await tmpl(p);
  await promptBox(p,1,T,{title:'Turn on Low Power Mode',sub:'Set up Watt’s helper to change Low Power Mode.',btn:'Set Up Helper…'}); T.done();
}));
res.push(...await addPair(sec,N+'Panel / Low Power Mode Change Failed',L,D, async (b)=>{
  const p=byName(b,'Status Panel','FRAME'); const T=await tmpl(p);
  await promptBox(p,1,T,{title:'Couldn’t turn on Low Power Mode',sub:'Low Power Mode is still off. Try again.',btn:'Try Again'}); T.done();
}));
const RL='87:1531', RD='87:1953';
async function lpmMenu(b, o){
  const row = byName(b,'Row','FRAME'); byName(row,'Submenu','FRAME').remove(); const menu=byName(row,'Menu','FRAME');
  const first = menu.children[0];
  const lpm = first.clone(); menu.insertChild(0,lpm);
  P(lpm,{Label:o.label,'Show Submenu':false,'Show Check':!!o.check,State:o.disabled?'Disabled':'Normal'});
  if (o.extra) { const e = first.clone(); menu.insertChild(1,e); P(e,{Label:o.extra,'Show Submenu':false,State:'Normal'}); }
  P(first,{State:'Highlighted'});
}
res.push(...await addPair(sec,N+'Right-click Menu / Low Power Mode On',RL,RD, async (b)=>{ await lpmMenu(b,{label:'Low Power Mode',check:true}); }));
res.push(...await addPair(sec,N+'Right-click Menu / Low Power Mode Helper Required',RL,RD, async (b)=>{ await lpmMenu(b,{label:'Low Power Mode',disabled:true,extra:'Set Up Helper…'}); }));
res.push(...await addPair(sec,N+'Right-click Menu / Low Power Mode Applying',RL,RD, async (b)=>{ await lpmMenu(b,{label:'Turning on…',disabled:true}); }));
return res.join('\n');
