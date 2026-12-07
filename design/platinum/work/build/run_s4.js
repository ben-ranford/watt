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
const sec = await getSection('Platinum / Parity additions / Updates, What’s New & dialogs', 440, 10860);
const res=[]; const N='Platinum / ';
const sh = (b)=>b.findOne(n=>n.type==='INSTANCE'&&n.name==='Watt / Step Header');
const btnRow = (b)=>byName(b,'Buttons','FRAME')||byName(b,'Row','FRAME');
const btns = (b)=>btnRow(b).children.filter(c=>c.type==='INSTANCE');
const capSrc = await figma.getNodeByIdAsync('90:3972');
const pbSrc = await figma.getNodeByIdAsync('92:5001'); const monoSrc = await figma.getNodeByIdAsync('92:5004');
const secLabelSrc = await figma.getNodeByIdAsync('92:4902');
function hideTitle(b){ const t=sh(b).findOne(n=>n.type==='TEXT'&&n.name==='Title'); t.visible=false; }
async function cap(parent, idx, text, indent){
  const t = capSrc.clone(); const w = mkH('Note',0); if (indent) w.paddingLeft=indent; parent.insertChild(idx,w); w.layoutSizingHorizontal='FILL';
  w.appendChild(t); await setT(t,text); t.textAutoResize='HEIGHT'; t.layoutSizingHorizontal='FILL'; return w;
}
const AV=['92:4822','92:5644'], DL=['92:4921','92:5661'], RD=['92:5009','92:5674'], UT=['92:5094','92:5685'], HC=['92:5262','92:5706'], WN=['92:4645','92:5619'];
const DR=['92:5347','92:5717'];
res.push(...await addPair(sec,N+'Update / 2b Available Save Failed',AV[0],AV[1], async (b)=>{
  const c=byName(b,'Content','FRAME'); await cap(c,c.children.length,'Couldn’t save your choice. Try again.',0);
}));
res.push(...await addPair(sec,N+'Update / 2c Available No Notes',AV[0],AV[1], async (b)=>{
  const ind=byName(b,'Indented','FRAME'); for (const n of ind.children.filter(x=>x.name==='Watt / Release Note')) n.remove();
  await cap(ind,1,'Release notes aren’t available for this version.',0);
}));
res.push(...await addPair(sec,N+'Update / 3b Preparing Download',DL[0],DL[1], async (b)=>{
  const ind=byName(b,'Indented','FRAME'); const t=ind.findOne(n=>n.type==='TEXT'); await setT(t,'Preparing download…');
}));
res.push(...await addPair(sec,N+'Update / 3c Download Stopped',DL[0],DL[1], async (b)=>{
  const ind=byName(b,'Indented','FRAME'); const t=ind.findOne(n=>n.type==='TEXT'); await setT(t,'Download stopped. Cancel to clean up before retrying.'); t.textAutoResize='HEIGHT'; t.layoutSizingHorizontal='FILL';
}));
res.push(...await addPair(sec,N+'Update / 4b Ready to Install with Progress',RD[0],RD[1], async (b)=>{
  const c=byName(b,'Content','FRAME'); const hdr=sh(b);
  P(hdr,{Title:'Ready to install', Message:''});
  const w = mkV('Progress',6); w.paddingLeft=44; c.insertChild(1,w); w.layoutSizingHorizontal='FILL';
  const pb = pbSrc.clone(); w.appendChild(pb); pb.layoutSizingHorizontal='FILL';
  const fillInfo = pb.findAll(n=>true).map(n=>n.name+':'+n.type+':'+Math.round(n.width)).join(',');
  LOG.push('pb '+fillInfo);
  const t = monoSrc.clone(); w.appendChild(t); await setT(t,'Watt? quits, updates and comes back to the menu bar. About 5 seconds.'); t.textAutoResize='HEIGHT'; t.layoutSizingHorizontal='FILL';
}));
res.push(...await addPair(sec,N+'Update / 8 Admin Required',UT[0],UT[1], async (b)=>{
  P(b.findOne(n=>n.type==='INSTANCE'&&n.name==='Title Bar'),{Title:'Watt? Update'});
  hideTitle(b); P(sh(b),{Message:'The update is ready. Administrator installation is required to update Watt? and its helper together. Use the Watt? installer, then launch the installed app.'});
  P(btns(b)[0],{Label:'Discard Download', Type:'Normal'});
}));
res.push(...await addPair(sec,N+'Update / 9 Closing',UT[0],UT[1], async (b)=>{
  P(b.findOne(n=>n.type==='INSTANCE'&&n.name==='Title Bar'),{Title:'Watt? Update'});
  hideTitle(b); P(sh(b),{Message:'Watt? will close while the update finishes.'}); btnRow(b).remove();
}));
res.push(...await addPair(sec,N+'Update / 10 Recovery',UT[0],UT[1], async (b)=>{
  P(b.findOne(n=>n.type==='INSTANCE'&&n.name==='Title Bar'),{Title:'Watt? Update'});
  hideTitle(b); P(sh(b),{Message:'An update needs recovery. Resume to verify the installer result and relaunch Watt?.'});
  P(btns(b)[0],{Label:'Resume Install and Relaunch'});
}));
res.push(...await addPair(sec,N+'Update / 11 Helper Update Waiting',HC[0],HC[1], async (b)=>{
  hideTitle(b); P(sh(b),{Message:'Waiting for macOS approval. Check again after approving in System Settings.'});
  const bs=btns(b); bs[0].remove(); P(bs[1],{Label:'Check Approval'});
}));
res.push(...await addPair(sec,N+'Update / 12 Helper Update Failed',HC[0],HC[1], async (b)=>{
  hideTitle(b); P(sh(b),{Message:'The helper update could not be verified. Try again.'});
  const bs=btns(b); bs[0].remove(); P(bs[1],{Label:'Retry'});
}));
res.push(...await addPair(sec,N+'Update / 13 Helper Update Verifying',HC[0],HC[1], async (b)=>{
  hideTitle(b); P(sh(b),{Message:'Verifying helper update…'});
  btnRow(b).remove();
}));
res.push(...await addPair(sec,N+'Whats New / With Heading',WN[0],WN[1], async (b)=>{
  const ind=byName(b,'Indented','FRAME'); const l=secLabelSrc.clone(); ind.insertChild(0,l);
}));
res.push(...await addPair(sec,N+'Whats New / Notes Unavailable',WN[0],WN[1], async (b)=>{
  const ind=byName(b,'Indented','FRAME'); for (const n of ind.children.filter(x=>x.name==='Watt / Release Note')) n.remove();
  const l=secLabelSrc.clone(); ind.insertChild(0,l);
  await cap(ind,1,'Release notes aren’t available for this version.',0);
}));
res.push(...await addPair(sec,N+'Dialog / Helper Not Approved',DR[0],DR[1], async (b)=>{
  const a=b.findOne(n=>n.type==='INSTANCE'&&n.name==='Alert');
  const msg=a.findOne(n=>n.type==='TEXT'&&n.name==='Message'); const det=a.findOne(n=>n.type==='TEXT'&&n.name==='Detail');
  await setT(msg,'Helper not approved'); await setT(det,'Watt? can’t read components without it. Delta, Charger and Draw still work. Turn it on any time in Settings.');
  const bf=a.findOne(n=>n.type==='FRAME'&&n.name==='Buttons'); const ins=bf.children.filter(c=>c.type==='INSTANCE'); const normal=ins[0], def=ins[1];
  P(normal,{Label:'Skip for Now'}); P(def,{Label:'Open System Settings'});
}));
res.push(...await addPair(sec,N+'Dialog / Helper Diagnostic Not Saved',DR[0],DR[1], async (b)=>{
  const a=b.findOne(n=>n.type==='INSTANCE'&&n.name==='Alert');
  const msg=a.findOne(n=>n.type==='TEXT'&&n.name==='Message'); const det=a.findOne(n=>n.type==='TEXT'&&n.name==='Detail');
  await setT(msg,'Helper diagnostic could not be saved'); await setT(det,'Check that the helper is approved and connected, then try again.');
  const bf=a.findOne(n=>n.type==='FRAME'&&n.name==='Buttons'); const ins=bf.children.filter(c=>c.type==='INSTANCE');
  ins[0].visible=false; P(ins[1],{Label:'OK'});
}));
res.push(...await addPair(sec,N+'About / About Watt',UT[0],UT[1], async (b)=>{
  P(b.findOne(n=>n.type==='INSTANCE'&&n.name==='Title Bar'),{Title:'About Watt?'});
  P(sh(b),{Title:'Watt?', Message:'Version 1.2.0'});
  const c=byName(b,'Content','FRAME'); btnRow(b).remove();
  const w = mkV('Credits',4); w.paddingLeft=44; c.appendChild(w); w.layoutSizingHorizontal='FILL';
  for (const label of ['What’s New','Sponsor']) { const t=capSrc.clone(); w.appendChild(t); await setT(t,label); t.textAutoResize='WIDTH_AND_HEIGHT'; t.textDecoration='UNDERLINE'; }
}));
return res.join('\n')+'\n'+LOG.join('\n');
