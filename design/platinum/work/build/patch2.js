const sec = PAGE.children.find(n=>n.type==='SECTION' && n.name==='Platinum / Parity additions / First run');
const spec = [['System Draw','On','What your Mac uses right now. 38.2 W'],['Per Component','Off','Optional CPU and GPU readings.'],['Battery Delta','Off','This Mac doesn’t have a battery.'],['Charger Input','Off','This Mac doesn’t have a battery.']];
const out=[];
for (const b of sec.children) if (b.name.startsWith('Platinum / First Run / 5b')) {
  await loadFor(b);
  const content = byName(b,'Content','FRAME');
  const opts = content.children.filter(c=>c.name.startsWith('Option'));
  for (let i=0;i<4;i++) {
    const f = opts[i]; const rb = f.children[0];
    P(rb,{Label:spec[i][0], Value:spec[i][1]});
    const d = f.children.find(c=>c.name==='Description').findOne(n=>n.type==='TEXT'); await setT(d, spec[i][2]);
  }
  out.push(b.name+' ok '+opts.map(o=>o.children[0].findOne(n=>n.type==='TEXT').characters).join('|'));
}

const pbSrc = await figma.getNodeByIdAsync('92:5001'); const capSrc = await figma.getNodeByIdAsync('92:5004');
for (const b of sec.children) if (b.name.startsWith('Platinum / First Run / 2d')) {
  await loadFor(b);
  const content = byName(b,'Content','FRAME');
  const wrap = mkV('Installing',6); wrap.paddingLeft=44; content.insertChild(1,wrap); wrap.layoutSizingHorizontal='FILL';
  const pb = pbSrc.clone(); wrap.appendChild(pb); try { P(pb,{Type:'Indeterminate'}); } catch(e) { out.push('no indeterminate '+e.message.slice(0,60)); }
  pb.layoutSizingHorizontal='FILL';
  const cap = capSrc.clone(); wrap.appendChild(cap); await setT(cap,'Installing the helper…'); cap.textAutoResize='WIDTH_AND_HEIGHT';
  out.push(b.name+' installing row added');
}
return out.join('\n');
