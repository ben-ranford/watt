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
