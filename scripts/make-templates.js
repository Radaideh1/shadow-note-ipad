// Builds App/Resources/templates.json from the web app's own template code (Satchel-Notes src/app.js + src/iot.js),
// so the iPad library is exactly the web's. Run: node scripts/make-templates.js <path to Satchel-Notes/src>
const fs = require('fs'), path = require('path'), vm = require('vm');
const src = process.argv[2] || '../satchel-notes/src';
const app = fs.readFileSync(path.join(src, 'app.js'), 'utf8');
const iot = fs.readFileSync(path.join(src, 'iot.js'), 'utf8');
const start = app.indexOf("const TPL_ID=");
const end = app.indexOf("const TPC=new Map();");
if (start < 0 || end < 0) throw new Error('template code not found in app.js');
let code = app.slice(start, end).replace('/*@IOT*/', iot);
code += '\n;globalThis.__TPLS = TPLS;';
const ctx = { btoa: s => Buffer.from(s, 'binary').toString('base64'), unescape, encodeURIComponent, Math, console };
vm.createContext(ctx);
vm.runInContext(code, ctx);
const cats = { m: 'Maths & graphs', k: 'K-maps & tables', g: 'Logic gates', esp: 'ESP & boards', sen: 'Sensors', act: 'Actuators',
               dsp: 'Displays', pwr: 'Power & wireless', sym: 'Circuit symbols' };
const out = ctx.__TPLS.map(t => {
  const svg = t.make();
  const m = /width="([\d.]+)" height="([\d.]+)"/.exec(svg);
  return { id: t.id, cat: t.cat, name: t.name, keep: t.keep ? 1 : 0, w: +m[1], h: +m[2], svg };
});
const dest = path.join(__dirname, '..', 'App', 'Resources', 'templates.json');
fs.mkdirSync(path.dirname(dest), { recursive: true });
fs.writeFileSync(dest, JSON.stringify({ categories: cats, templates: out }));
console.log(out.length + ' templates, ' + Math.round(fs.statSync(dest).size / 1024) + ' KB');
