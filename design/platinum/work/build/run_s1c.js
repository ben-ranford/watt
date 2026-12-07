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
const L='87:1675', D='87:1973', N='Platinum / Panel / ';
const res=[];
async function setupBox(p, T, fail){
  const box = mkV('Setup Prompt',4); box.paddingLeft=box.paddingRight=10; box.paddingTop=box.paddingBottom=8;
  const pb = byName(p,'Progress Bar'); box.strokes = pb.strokes; box.strokeWeight=1; box.strokeAlign='INSIDE';
  p.insertChild(0, box); box.layoutSizingHorizontal='FILL';
  const row = mkH('Row',8); row.primaryAxisAlignItems='SPACE_BETWEEN'; box.appendChild(row); row.layoutSizingHorizontal='FILL';
  const left = mkV('Text',2); row.appendChild(left);
  const t=T.title.clone(); await setT(t,'Finish setup'); t.textAutoResize='WIDTH_AND_HEIGHT'; left.appendChild(t);
  const s=T.cap.clone(); await setT(s,'2 steps left'); s.textAutoResize='WIDTH_AND_HEIGHT'; left.appendChild(s);
  const bt=T.btn.clone(); P(bt,{Label:'Continue…', Type:'Default'}); row.appendChild(bt);
  if (fail) { const f=T.cap.clone(); await setT(f,'Couldn’t save. Try again.'); f.textAutoResize='WIDTH_AND_HEIGHT'; box.appendChild(f); }
}
res.push(...await addPair(sec,N+'Finish Setup',L,D, async (b)=>{
  const p=byName(b,'Status Panel','FRAME'); const T=await tmpl(p);
  await setPanel(b,{detach:false,state:'Charging',reading:'+42.1 W',detail:'64% · full in about 38 min',bar:'+42.1 W'});
  rm(p,[6,7,8,9,10,11]); await setupBox(p,T,false); T.done();
}));
res.push(...await addPair(sec,N+'Finish Setup Save Failed',L,D, async (b)=>{
  const p=byName(b,'Status Panel','FRAME'); const T=await tmpl(p);
  rm(p,[6,7,8,9,10,11]); await setupBox(p,T,true); T.done();
}));
res.push(...await addPair(sec,N+'Components Off',L,D, async (b)=>{
  const p=byName(b,'Status Panel','FRAME'); rm(p,[6,7,8,9,10,11]);
}));
res.push(...await addPair(sec,N+'Helper Is Off',L,D, async (b)=>{
  const p=byName(b,'Status Panel','FRAME'); const T=await tmpl(p);
  rm(p,[8,9,10,11]); await mkTwoLineRow(p,8,T,'Helper is off','Showing Delta until it’s back.','Fix…',true); T.done();
}));
res.push(...await addPair(sec,N+'Install Helper',L,D, async (b)=>{
  const p=byName(b,'Status Panel','FRAME'); const T=await tmpl(p);
  rm(p,[8,9,10,11]); await mkTwoLineRow(p,8,T,'Components','Helper not installed','Install Helper…',false); T.done();
}));
res.push(...await addPair(sec,N+'Components Estimate',L,D, async (b)=>{
  const p=byName(b,'Status Panel','FRAME'); const T=await tmpl(p);
  rm(p,[10,11]); rowv(p,8,'CPU','9.8 W'); rowv(p,9,'GPU','4.1 W');
  const f=T.cap.clone(); await setT(f,'Apple’s power estimates. Display, SSD and Other are unavailable.'); f.textAutoResize='HEIGHT'; p.insertChild(10,f); f.layoutSizingHorizontal='FILL'; T.done();
}));
// right-click menus
const RL='87:1531', RD='87:1953', RN='Platinum / Menu Bar / Right-click Menu / ';
res.push(...await addPair(sec,RN+'Finish Setup',RL,RD, async (b)=>{
  const row = byName(b,'Row','FRAME'); const sub=byName(row,'Submenu','FRAME'); const menu=byName(row,'Menu','FRAME');
  sub.remove();
  const first = menu.children[0]; const sep = menu.children[1];
  const fin = first.clone(); const s2 = sep.clone();
  menu.insertChild(0, fin); menu.insertChild(1, s2);
  P(fin,{Label:'Finish Setup…', State:'Highlighted'}); P(first,{State:'Normal'});
}));
res.push(...await addPair(sec,RN+'Components Unavailable',RL,RD, async (b)=>{
  const row = byName(b,'Row','FRAME'); const sub=byName(row,'Submenu','FRAME'); const menu=byName(row,'Menu','FRAME');
  const sepT = menu.children[1];
  const items = [...sub.children];
  P(items[0],{Label:'Battery Delta'}); P(items[1],{Label:'Charger Input'}); P(items[2],{Label:'System Draw'});
  P(items[3],{Label:'Per Component', State:'Disabled'}); P(items[4],{Label:'Icon Only'});
  const turn = items[4].clone(); sub.appendChild(turn); P(turn,{Label:'Turn On Helper…', 'Show Check':false});
  const s1 = sepT.clone(); sub.insertChild(4, s1);
  const s2 = sepT.clone(); sub.insertChild(6, s2);
  sub.resize(250, sub.height); 
  try { sub.layoutSizingHorizontal='FIXED'; } catch(e) {}
}));
return res.join('\n');
