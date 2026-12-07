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
async function setPanel(b,o){
  const p=byName(b,'Status Panel','FRAME'); const hdr=p.children[0];
  P(hdr,{Reading:o.reading, Detail:o.detail});
  await setT(hdr.findOne(n=>n.name==='State'&&n.type==='TEXT'), o.state);
  const d = hdr.findOne(n=>n.name==='Detail'&&n.type==='TEXT'); if (o.detail.length>34) { d.textAutoResize='HEIGHT'; d.resize(260,d.height); }
  P(statusItem(b),{Reading:o.bar});
  return p;
}
function rowv(p,i,label,value){ P(p.children[i],{Label:label,Value:value}); }
async function warnGlyph(p){
  const hdr = p.children[0].detachInstance();
  const ic = await figma.getNodeByIdAsync('I92:5382;15:21');
  const g = hdr.findOne(n=>n.type==='INSTANCE'&&n.name==='Watt / Glyph / Bolt');
  g.swapComponent(ic.mainComponent); g.rescale(0.5);
}
const sec = await getSection('Platinum / Parity additions / Menu bar & status panel', 560, 6900);
const res=[];
res.push(...await addPair(sec,'Platinum / Panel / Full on Adapter','87:1675','87:1973', async (b)=>{
  const p=await setPanel(b,{state:'Full',reading:'22.9 W',detail:'100% · running straight off the charger',bar:'0.0 W'});
  rowv(p,2,'Charger input','65.0 W'); rowv(p,4,'System draw','22.9 W');
}));
res.push(...await addPair(sec,'Platinum / Panel / Charging Paused','87:1675','87:1973', async (b)=>{
  const p=await setPanel(b,{state:'Holding at 80%',reading:'0.0 W',detail:'Because Optimised Battery Charging is on. Charging resumes before you usually unplug.',bar:'0.0 W'});
  rowv(p,2,'Charger input','22.9 W'); rowv(p,4,'System draw','22.9 W');
}));
res.push(...await addPair(sec,'Platinum / Panel / Charger Cannot Keep Up','87:1675','87:1973', async (b)=>{
  const p=await setPanel(b,{state:'Charger can’t keep up',reading:'−6.3 W',detail:'Because your Mac draws 71.3 W and this charger gives 65.0 W. The battery covers the rest.',bar:'−6.3 W'});
  await warnGlyph(p);
  rowv(p,2,'Charger input','65.0 W'); rowv(p,4,'System draw','71.3 W');
  rowv(p,8,'CPU','38.0 W'); rowv(p,9,'GPU','22.5 W'); rowv(p,10,'Display','6.8 W'); rowv(p,11,'Other','4.0 W');
}));
return res.join('\n');
