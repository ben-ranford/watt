const sec = PAGE.children.find(n=>n.type==='SECTION' && n.name==='Platinum / Parity additions / Menu bar & status panel');
const bolt = await figma.getNodeByIdAsync('86:3105');
const out=[];
for (const c of sec.children) if (c.name.startsWith('Platinum / Menu Bar / No Battery')) {
  const si = statusItem(c); const g = si.findAll(n=>n.type==='INSTANCE'); out.push(c.name+' '+g.map(x=>x.name).join(','));
  for (const x of g) if (x.name!=='Watt / Glyph / Bolt' && x.mainComponent && !x.mainComponent.name.includes('Bolt')) { x.swapComponent(bolt); }
}
return out.join('\n');
