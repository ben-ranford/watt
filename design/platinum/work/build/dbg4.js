const page = await figma.getNodeByIdAsync('83:5122'); await figma.setCurrentPageAsync(page);
const out=[];
for (const n of page.children) { out.push(n.id+' '+n.type+' '+n.name+' '+Math.round(n.width)+'x'+Math.round(n.height)+' @'+Math.round(n.x)+','+Math.round(n.y)); 
  if (n.type==='SECTION'||n.type==='FRAME') for (const c of (n.children||[]).slice(0,30)) out.push('   '+c.id+' '+c.type+' '+c.name+' '+Math.round(c.width)+'x'+Math.round(c.height)); }
const note = await figma.getNodeByIdAsync('93:3117'); if (note) out.push('NOTE '+(note.characters||note.name));
return out.join('\n').slice(0,6000);
