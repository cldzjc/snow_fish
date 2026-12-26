// 从 assets/brand/splash.json（Lottie）生成开屏第 0 帧的内联 SVG，
// 并写回 web/index.html 的 <!-- skneo-splash-svg:start --> / :end --> 之间。
//
// 静态开屏必须和 Flutter 里 Lottie 的第一帧完全一致，引擎启动后“静帧 → 动画”
// 才无缝。改成内联 SVG 后不再发独立图片请求，不会被大文件抢带宽，也不会出现
// “白底 + 三个点、logo 出不来”的情况，同时比 PNG base64 小得多（~6KB）。
//
// 改了 splash.json 之后重新执行一次：
//   node tool/export_splash_svg.mjs
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const splashJson = resolve(root, 'assets/brand/splash.json');
const indexHtml = resolve(root, 'web/index.html');
const START = '<!-- skneo-splash-svg:start -->';
const END = '<!-- skneo-splash-svg:end -->';

const lottie = JSON.parse(readFileSync(splashJson, 'utf8'));

function propValue(prop) {
  if (!prop) return null;
  const k = prop.k;
  if (prop.a === 0 || !Array.isArray(k)) return k;
  const first = k[0];
  return first && first.s !== undefined ? first.s : k;
}

function pathD(shape) {
  const { v, i, o, c } = shape.ks.k;
  const n = v.length;
  const f = (x) => Number(x.toFixed(3));
  let d = `M${f(v[0][0])},${f(v[0][1])}`;
  for (let idx = 0; idx < n - 1; idx++) {
    const p0 = v[idx];
    const p1 = v[idx + 1];
    const cp1 = [p0[0] + o[idx][0], p0[1] + o[idx][1]];
    const cp2 = [p1[0] + i[idx + 1][0], p1[1] + i[idx + 1][1]];
    d += ` C${f(cp1[0])},${f(cp1[1])} ${f(cp2[0])},${f(cp2[1])} ${f(p1[0])},${f(p1[1])}`;
  }
  if (c) {
    const last = v[n - 1];
    const first = v[0];
    const cp1 = [last[0] + o[n - 1][0], last[1] + o[n - 1][1]];
    const cp2 = [first[0] + i[0][0], first[1] + i[0][1]];
    d += ` C${f(cp1[0])},${f(cp1[1])} ${f(cp2[0])},${f(cp2[1])} ${f(first[0])},${f(first[1])} Z`;
  }
  return d;
}

function layerPathData(layer) {
  const parts = [];
  const walk = (items) => {
    for (const item of items || []) {
      if (item.ty === 'gr') walk(item.it);
      if (item.ty === 'sh') parts.push(pathD(item));
    }
  };
  walk(layer.shapes);
  return parts.join(' ');
}

function layerSvg(layer) {
  const p = propValue(layer.ks.p);
  const a = propValue(layer.ks.a);
  const s = propValue(layer.ks.s);
  const sx = s[0] / 100;
  const sy = s[1] / 100;
  const tx = p[0] - a[0] * sx;
  const ty = p[1] - a[1] * sy;
  return `<path transform="translate(${tx.toFixed(3)} ${ty.toFixed(3)}) scale(${sx} ${sy})" d="${layerPathData(layer)}"/>`;
}

const BLACK_LAYERS = ['skneo_wordmark', 'skneo_logo'];
const layers = BLACK_LAYERS.map((name) => {
  const layer = lottie.layers.find((item) => item.nm === name);
  if (!layer) throw new Error(`splash.json 缺少图层：${name}`);
  return layer;
});

const svg = [
  `<svg class="skneo-splash-art" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 500 500" width="500" height="500" role="img" aria-label="skneo">`,
  `<g fill="#000">`,
  ...layers.map(layerSvg),
  `</g>`,
  `</svg>`,
].join('');

const html = readFileSync(indexHtml, 'utf8');
const startAt = html.indexOf(START);
const endAt = html.indexOf(END);
if (startAt < 0 || endAt < 0 || endAt < startAt) {
  console.error('web/index.html 缺少 skneo-splash-svg 标记');
  process.exit(1);
}
const next =
  html.slice(0, startAt + START.length) +
  '\n        ' +
  svg +
  '\n        ' +
  html.slice(endAt);
writeFileSync(indexHtml, next, 'utf8');
console.log(`splash svg written: ${svg.length} chars`);
