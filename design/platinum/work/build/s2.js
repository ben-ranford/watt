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
