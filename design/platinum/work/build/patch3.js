const sec = PAGE.children.find(n=>n.type==='SECTION' && n.name.startsWith('Platinum / Parity additions / Updates'));
const out=[];
for (const b of sec.children) {
  const full = b.name.includes('4b Ready'); const prep = b.name.includes('3b Preparing');
  if (!full && !prep) continue;
  let pb = b.findOne(n=>n.type==='INSTANCE' && n.name==='Progress Bar'); pb = pb.detachInstance(); const fill = pb.findOne(n=>n.name==='Fill'); const frame = pb.findOne(n=>n.name==='Frame'); const FW = 362;
  try { fill.resize(full ? FW : 2, fill.height); out.push(b.name+' fill '+Math.round(fill.width)+' pb '+Math.round(pb.width)+' constraints '+JSON.stringify(fill.constraints)); } catch(e) { out.push(b.name+' ERR '+e.message.slice(0,80)); }
}
return out.join('\n');
