// survey.js -- find real examples in the real CJ scan for the QM-002 tests:
//   (a) vendor beats the AH,  (b) AH net is between 1x and 3x vendor (the borderline), (c) AH wins big.
const fs = require('fs');
const path = require('path');
const { newestTrack } = require('./cj-save');
const [svPath, addonsDir] = process.argv.slice(2);
const { rec } = newestTrack(fs.readFileSync(svPath, 'utf8'));   // fields read by name, any order
if (!rec) { console.error('no track record (packed + time) found in ' + svPath); process.exit(2); }
const min = new Map();
for (const r of rec.packed.matchAll(/;(\d+):(\d+):(\d+):[^;=]*=(\d+)/g)) {
  const id = Number(r[1]), c = Number(r[2]), b = Number(r[3]);
  if (c > 0 && b > 0) { const u = b / c; if (!min.has(id) || u < min.get(id)) min.set(id, u); }
}
const sell = new Map();
const dir = path.join(addonsDir, 'CraftersJournal', 'Data');
for (const f of fs.readdirSync(dir)) for (const x of fs.readFileSync(path.join(dir, f), 'utf8').matchAll(/ES\.Data\.SellPrices\[(\d+)\]\s*=\s*(\d+)/g)) sell.set(Number(x[1]), Number(x[2]));
const names = new Map();
for (const x of fs.readFileSync(path.join(addonsDir, 'GoldwrightData_Names_enUS', 'Names.lua'), 'utf8').matchAll(/^\[(\d+)\]="((?:[^"\\]|\\.)*)"/gm)) names.set(Number(x[1]), x[2]);
const out = { vendorWins: [], borderline: [], ahWins: [] };
for (const [id, u] of min) {
  if (!sell.has(id)) continue;
  const unit = Math.floor(u + 0.5), v = sell.get(id), net = Math.floor(unit * 0.95);
  if (v >= 500 && net < v) out.vendorWins.push([id, names.get(id), unit, v, net]);
  else if (net >= v && net < 3 * v && v >= 200) out.borderline.push([id, names.get(id), unit, v, net]);
  else if (net >= 3 * v && net >= 1000 && v > 0) out.ahWins.push([id, names.get(id), unit, v, net]);
}
for (const k of Object.keys(out)) {
  console.log(`${k}: ${out[k].length}`);
  for (const r of out[k].sort((a, b) => b[3] - a[3]).slice(0, 6)) console.log('   ', r.join(' | '), '  (id | name | AH min/unit | vendor/unit | AH net x1)');
}
