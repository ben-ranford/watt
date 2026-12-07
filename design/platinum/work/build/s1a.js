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
