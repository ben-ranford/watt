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
