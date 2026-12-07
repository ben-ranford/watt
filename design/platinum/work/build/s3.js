const sec = await getSection('Platinum / Parity additions / Settings', 480, 9580);
const res=[]; const N='Platinum / Settings / ';
const HL='90:3797',HD='90:4240', GL='90:4011',GD='90:4293', NL='90:3886',ND='90:4259';
async function mkSet(pane, idx, tpl, o){
  const f = tpl.clone(); pane.insertChild(idx,f);
  const lab = f.findOne(n=>n.type==='INSTANCE'&&n.name==='Watt / Setting Label');
  if (o.desc) P(lab,{Label:o.label,'Show Description':true,Description:o.desc}); else P(lab,{Label:o.label,'Show Description':false});
  const val = f.children.find(c=>c.type==='TEXT'); if (o.value) await setT(val,o.value); else if (val) val.remove();
  const btn = f.children.find(c=>c.type==='INSTANCE'&&c.name==='Push Button');
  if (o.btn) { P(btn,{Label:o.btn}); if (o.def) P(btn,{Type:'Default'}); if (o.disabled) P(btn,{State:'Disabled'}); } else if (btn) btn.remove();
  return f;
}
async function note(pane, idx, src, text){
  const t = src.clone(); pane.insertChild(idx,t); await setT(t,text); t.textAutoResize='HEIGHT'; t.layoutSizingHorizontal='FILL'; return t;
}
async function helperBoard(b, o){
  const pane = byName(b,'Pane','FRAME'); const tpl = pane.children[0]; const src = pane.children[1];
  let i=0;
  await mkSet(pane,i++,tpl,{label:'Status',desc:o.statusDesc,value:o.status});
  await mkSet(pane,i++,tpl,{label:'Helper',desc:o.privacy?'Reads power sensors only. No network, nothing leaves this Mac.':null,btn:o.btn,def:o.def});
  if (o.message) await note(pane,i++,src,o.message);
  if (o.btn2) { await mkSet(pane,i++,tpl,{label:'',desc:null,btn:o.btn2}); }
  if (o.footer) await note(pane,i++,src,o.footer);
  tpl.remove(); src.remove();
}
const exp = 'The helper lets Watt? show how much power your CPU, GPU and Neural Engine use. macOS only shares those readings with tools that have administrator access, so it asks for your password once. It also keeps Watt? in a protected folder, so only genuine Watt? updates can replace it.';
res.push(...await addPair(sec,N+'Helper Not Installed',HL,HD, async (b)=>{ await helperBoard(b,{status:'Not installed',statusDesc:'Watt? Helper isn’t installed.',btn:'Install Helper…',def:true,footer:exp}); }));
res.push(...await addPair(sec,N+'Helper Not Finished',HL,HD, async (b)=>{ await helperBoard(b,{status:'Not finished',statusDesc:'Helper setup didn’t finish. Install it again to finish setting it up.',btn:'Install Helper…',def:true,footer:exp}); }));
res.push(...await addPair(sec,N+'Helper Off',HL,HD, async (b)=>{ await helperBoard(b,{status:'Off',statusDesc:'The helper isn’t running.',privacy:true,btn:'Turn On…',def:true,footer:'Administrator approval is required in Login Items & Extensions.'}); }));
res.push(...await addPair(sec,N+'Helper Waiting for Approval',HL,HD, async (b)=>{ await helperBoard(b,{status:'Waiting for approval…',statusDesc:'Turn on “Watt? Helper” in Login Items & Extensions.',btn:'Open System Settings',def:true}); }));
res.push(...await addPair(sec,N+'Helper Denied',HL,HD, async (b)=>{ await helperBoard(b,{status:'Off',statusDesc:'The helper isn’t running.',privacy:true,btn:'Retry',def:true,message:'Helper access is denied. Allow Watt? Helper in System Settings, then retry.',btn2:'Open System Settings',footer:'Administrator approval is required in Login Items & Extensions.'}); }));
res.push(...await addPair(sec,N+'Helper On with Diagnostic',HL,HD, async (b)=>{ await helperBoard(b,{status:'On',statusDesc:'Reading CPU and GPU power.',privacy:true,btn:'Remove…',btn2:'Export Helper Diagnostic…',footer:'Reconnected from your last install.'}); }));
res.push(...await addPair(sec,N+'Helper Removed',HL,HD, async (b)=>{ await helperBoard(b,{status:'Off',statusDesc:'The helper isn’t running.',btn:'Turn On…',message:'Helper removed.'}); }));
return res.join('\n');
