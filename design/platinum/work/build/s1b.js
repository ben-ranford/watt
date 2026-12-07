const sec = await getSection('Platinum / Parity additions / Menu bar & status panel', 560, 6900);
await resetSection(sec);
const L='87:1675', D='87:1973', N='Platinum / Panel / ';
const res=[];
const rowsStd = (p)=>{ rowv(p,2,'Charger input','65.0 W'); rowv(p,4,'System draw','22.9 W'); };
res.push(...await addPair(sec,N+'Full on Adapter',L,D, async (b)=>{
  const p=await setPanel(b,{detach:true,state:'Full',reading:'22.9 W',detail:'100% · running straight off the charger',bar:'0.0 W'});
  rowsStd(p); rm(p,[6,7,8,9,10,11]);
}));
res.push(...await addPair(sec,N+'Charging Paused',L,D, async (b)=>{
  const p=await setPanel(b,{detach:true,state:'Holding at 80%',reading:'0.0 W',detail:'Because Optimised Battery Charging is on. Charging resumes before you usually unplug.',bar:'0.0 W'});
  rowv(p,2,'Charger input','22.9 W'); rowv(p,4,'System draw','22.9 W'); rm(p,[6,7,8,9,10,11]);
}));
res.push(...await addPair(sec,N+'Charger Cannot Keep Up',L,D, async (b)=>{
  const p=await setPanel(b,{detach:true,warn:true,state:'Charger can’t keep up',reading:'−6.3 W',detail:'Because your Mac draws 71.3 W and this charger gives 65.0 W. The battery covers the rest.',bar:'−6.3 W'});
  rowv(p,2,'Charger input','65.0 W'); rowv(p,4,'System draw','71.3 W'); rm(p,[6,7,8,9,10,11]);
}));
res.push(...await addPair(sec,N+'No Reading',L,D, async (b)=>{
  const p=byName(b,'Status Panel','FRAME'); const T=await tmpl(p);
  await setPanel(b,{detach:true,warn:true,state:'No reading',reading:'− − W',detail:'Usually right after wake. Watt? tries again every few seconds.',bar:'− − W'});
  rm(p,[2,3,4,5,6,7,8,9,10,11]);
  await mkTwoLineRow(p,2,T,'Try now',null,'Try Again',false);
  T.done();
}));
res.push(...await addPair(sec,N+'Desktop Mac',L,D, async (b)=>{
  const p=await setPanel(b,{detach:true,state:'Drawing',reading:'38.2 W',detail:'No battery, so it’s all draw',bar:'38.2 W'});
  rm(p,[2,3,4,5,6]);
}));
return res.join('\n');
