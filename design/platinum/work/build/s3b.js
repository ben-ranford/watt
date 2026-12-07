const sec = await getSection('Platinum / Parity additions / Settings', 480, 9580);
const res=[]; const N='Platinum / Settings / ';
const GL='90:4011',GD='90:4293', NL='90:3886',ND='90:4259';
const capSrc = await figma.getNodeByIdAsync('90:3972');
async function note(pane, idx, text){ const t = capSrc.clone(); pane.insertChild(idx,t); await setT(t,text); t.textAutoResize='HEIGHT'; t.layoutSizingHorizontal='FILL'; return t; }
async function updateRow(b){
  const pane = byName(b,'Pane','FRAME');
  const chk = pane.children[1]; const unin = pane.children[3];
  const nb = chk.children.find(c=>c.type==='INSTANCE'&&c.name==='Push Button'); nb.remove();
  const row = unin.clone(); pane.insertChild(2,row);
  const lab = row.findOne(n=>n.type==='INSTANCE'&&n.name==='Watt / Setting Label');
  P(lab,{Label:'Check for Updates','Show Description':true,Description:'Watt? can’t install updates from this folder. Move it to the Applications folder and open it from there.'});
  const btn = row.children.find(c=>c.type==='INSTANCE'&&c.name==='Push Button'); P(btn,{Label:'Check for Updates Now', State:'Disabled'});
  return pane;
}
res.push(...await addPair(sec,N+'General Update Unavailable',GL,GD, async (b)=>{ await updateRow(b); }));
res.push(...await addPair(sec,N+'General Messages',GL,GD, async (b)=>{
  const pane = await updateRow(b);
  await note(pane,pane.children.length,'Administrator access is required. Use the Watt? installer to remove this installation.');
  await note(pane,pane.children.length,'Your settings could not be saved.');
}));
res.push(...await addPair(sec,N+'Notifications Unavailable',NL,ND, async (b)=>{
  const pane = byName(b,'Pane','FRAME'); await note(pane,pane.children.length,'Notifications unavailable. Allow Watt? in System Settings.');
}));
return res.join('\n');
