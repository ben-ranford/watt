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
