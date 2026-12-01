// Write the app icon SVGs (1024 canvas, macOS 824 px grid).
// usage: node gen.mjs <outdir>
import { writeFileSync } from "node:fs";
import { join } from "node:path";

const out = process.argv[2];
const f = (n) => +n.toFixed(1);

// macOS icon shape: an 824 px continuous-corner square (radius 185.4) on the
// 1024 canvas. Path from SwiftUI RoundedRectangle(style: .continuous).
// macOS 26 puts icons whose shape differs from this in a gray container.
const TILE = "M924,512L924,640.59C924,722.19 924,763 910.11,806.92C892.66,854.88 854.88,892.66 806.92,910.11C763,924 722.19,924 640.59,924L383.41,924C301.81,924 261,924 217.08,910.11C169.12,892.66 131.34,854.88 113.89,806.92C100,763 100,722.19 100,640.59L100,383.41C100,301.81 100,261 113.89,217.08C131.34,169.12 169.12,131.34 217.08,113.89C261,100 301.81,100 383.41,100L640.59,100C722.19,100 763,100 806.92,113.89C854.88,131.34 892.66,169.12 910.11,217.08C924,261 924,301.81 924,383.41Z";

// Arrow pointer with its tip at (x, y), h px tall.
function pointer(x, y, h, fill, edge, edgeW) {
  const u = [[0, 0], [0, 0.8], [0.2, 0.63], [0.33, 0.93], [0.47, 0.87], [0.34, 0.58], [0.58, 0.58]];
  const d = "M" + u.map(([a, b]) => `${f(x + a * h)},${f(y + b * h)}`).join("L") + "Z";
  return `<path d="${d}" fill="${fill}" stroke="${edge}" stroke-width="${edgeW}" stroke-linejoin="round" paint-order="stroke"/>`;
}

function icon(body) {
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">
<defs>
<linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#FFA38F"/><stop offset="1" stop-color="#FF5F86"/></linearGradient>
<filter id="shadow" x="-10%" y="-10%" width="120%" height="125%"><feDropShadow dx="0" dy="10" stdDeviation="12" flood-color="#000" flood-opacity="0.28"/></filter>
<clipPath id="tile"><path d="${TILE}"/></clipPath>
</defs>
<path d="${TILE}" fill="url(#bg)" filter="url(#shadow)"/>
<g clip-path="url(#tile)">
${body}
</g>
</svg>
`;
}

// The hiragana yo, drawn as strokes (not a font glyph).
// The pointer version ends the last stroke short.
const YO = (tail) => `
<path d="M514,222 L528,600 C532,720 494,796 392,798 C300,800 246,760 248,706 C250,640 330,598 420,600 ${tail}"/>
<path d="M528,358 L784,346"/>`;
const yo = (w, tail, t) => `<g fill="none" stroke="#fff" stroke-width="${w}" stroke-linecap="round" stroke-linejoin="round" transform="${t}">${YO(tail)}</g>`;

// Full art, and a 16 pt drawing without the pointer.
writeFileSync(join(out, "icon.svg"), icon(`${yo(104, "C530,602 610,630 680,680", "translate(-30,-36) scale(0.88) translate(70,70)")}
${pointer(640, 620, 250, "#1E1B2E", "#fff", 28)}`));
writeFileSync(join(out, "icon-small.svg"), icon(yo(116, "C560,604 680,676 790,766", "translate(-6,0)")));
