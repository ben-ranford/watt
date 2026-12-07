const b = await figma.getNodeByIdAsync('137:6601');
const c = b.clone(); c.name='TMP2X test'; PAGE.appendChild(c); c.x = 0; c.y = 20000;
c.rescale(2);
return c.id+' '+c.width+'x'+c.height;
