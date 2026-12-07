const b = await figma.getNodeByIdAsync('89:2694');
const r = byName(b,'Buttons','FRAME');
const out=[r.id+' '+r.children.map(c=>c.type+':'+c.name).join(',')];
const d=r.children[0]; out.push(JSON.stringify(Object.keys(d.componentProperties||{})));
const c=d.clone(); out.push(c.type+' '+c.parent.name); out.push(JSON.stringify(Object.keys(c.componentProperties||{}))); c.remove();
return out.join('\n');
