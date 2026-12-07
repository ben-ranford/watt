const b = await figma.getNodeByIdAsync('87:1675');
const p = b.findOne(n=>n.name==='Status Panel');
const hdr = p.children[0];
const out=[hdr.type+' '+hdr.name];
hdr.findAll(()=>true).forEach(n=>out.push(n.type+' | '+n.name+' | '+n.id));
const secs = figma.currentPage.children.filter(n=>n.type==='SECTION').map(s=>s.name);
out.push(secs.join(' ; '));
const ic = await figma.getNodeByIdAsync('92:5382;15:21'); out.push('ic '+(ic&&ic.type)+' '+(ic&&ic.mainComponent&&ic.mainComponent.name));
return out.join('\n');
