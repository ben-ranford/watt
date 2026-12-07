const sec = await getSection('Platinum / Parity additions / Menu bar & status panel', 560, 6900);
const res=[];
// patch: Finish Setup menu item must not show a submenu arrow
for (const c of sec.children) if (c.name.startsWith('Platinum / Menu Bar / Right-click Menu / Finish Setup')) {
  const menu = c.findOne(n=>n.name==='Menu'&&n.type==='FRAME'); P(menu.children[0], {'Show Submenu': false});
}
// Low Power Mode matrix (clone of the Battery mode Platinum matrix, glyph Color=LPM)
res.push(...await addPair(sec,'Platinum / Menu Bar / Low Power Mode','109:3618','109:3917', async (b,ctx)=>{
  const kids = [...b.children];
  const rows = kids.filter(k=>/^(9|87|100)% /.test(k.name));
  for (const r of rows) { if (['9% charging','100% unplugged','100% charging'].includes(r.name)) r.remove(); }
  await setT(b.children[0], ctx.dark ? 'Platinum menu bar · Low Power Mode · Dark' : 'Platinum menu bar · Low Power Mode · Light');
  await setT(b.children[1], 'When Low Power Mode is on, the battery icon turns yellow. The bolt stays the default menu-bar colour. Low Power Mode takes precedence over low battery red.');
  for (const g of b.findAll(n=>n.type==='INSTANCE' && n.name.startsWith('Battery'))) P(g,{Color: ctx.dark?'LPM Dark':'LPM'});
  for (const r of b.children.filter(k=>/^(9|87)% /.test(k.name))) { const t=r.findOne(n=>n.type==='TEXT'&&n.characters.endsWith('unplugged')||n.type==='TEXT'&&n.characters.endsWith('charging')); await setT(t, t.characters+' · Low Power Mode'); const lbl=r.children[0]; lbl.layoutSizingHorizontal='FIXED'; }
}));
// No battery menu bar
res.push(...await addPair(sec,'Platinum / Menu Bar / No Battery','87:1215','87:1925', async (b)=>{
  const rows=[...b.children].filter(c=>c.type==='FRAME');
  for (const r of rows) {
    const lab = r.findOne(n=>n.type==='TEXT'); const name=lab.characters;
    if (name==='Draw') { await setT(lab,'No battery · System Draw'); P(statusItem(r),{Reading:'38.2 W'}); }
    else if (name==='Icon only') { await setT(lab,'No battery · Icon only'); }
    else r.remove();
  }
}));
return res.join('\n');
