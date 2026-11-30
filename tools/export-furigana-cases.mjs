// Exports Yomitan's distributeFurigana and distributeFuriganaInflected test cases to JSON.
// Usage: node tools/export-furigana-cases.mjs <yomitan-checkout> <repo-root>
import {readFileSync, writeFileSync} from 'node:fs';
import {join, resolve} from 'node:path';

const [yomitan, root] = process.argv.slice(2).map((p) => resolve(p));
if (!yomitan || !root) {
    console.error('usage: node tools/export-furigana-cases.mjs <yomitan-checkout> <repo-root>');
    process.exit(2);
}

// Yomitan keeps each table in a non-exported `const data = [...]` inside its describe block.
const src = readFileSync(join(yomitan, 'test/japanese-util.test.js'), 'utf8');
const table = (name) => {
    const block = src.indexOf(`describe('${name}', () => {`);
    if (block < 0) { throw new Error(`no describe block for ${name}`); }
    const start = src.indexOf('const data = [', block);
    const end = src.indexOf('\n        ];', start);
    return new Function(`return ${src.slice(start + 'const data = '.length, end + '\n        ];'.length - 1)}`)();
};

const cases = {
    distributeFurigana: table('distributeFurigana').map(([[term, reading], expected]) => ({term, reading, expected})),
    distributeFuriganaInflected: table('distributeFuriganaInflected').map(([[term, reading, source], expected]) => ({term, reading, source, expected})),
};
writeFileSync(join(root, 'Tests/ja-furigana-cases.json'), JSON.stringify(cases));
console.log(`distributeFurigana=${cases.distributeFurigana.length} distributeFuriganaInflected=${cases.distributeFuriganaInflected.length}`);
