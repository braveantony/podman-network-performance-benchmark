// 確認 docs/ 的每一頁都列在 sidebars.js，漏掉就讓建置失敗。
const fs = require('fs');
const path = require('path');

const root = path.join(__dirname, '..');
const pages = fs.readdirSync(path.join(root, 'docs'), {recursive: true})
  .filter((f) => /\.mdx?$/.test(f))
  .map((f) => f.replace(/\.mdx?$/, '').split(path.sep).map((p) => p.replace(/^\d+-/, '')).join('/'));
const listed = new Set();
JSON.stringify(require('../sidebars.js'), (key, value) => {
  if (key === 'id' || (typeof value === 'string' && /^\d+$/.test(key))) listed.add(value);
  return value;
});
const missing = pages.filter((p) => !listed.has(p));
if (missing.length) {
  console.error(`sidebars.js 漏掉這些頁面：${missing.join('、')}`);
  process.exit(1);
}
console.log(`選單檢查通過：${pages.length} 頁都有列出`);
