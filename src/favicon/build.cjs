// favicon.svg / favicon-16.svg から themes/greenboard/favicon/favicon.ico（16・32・48px）を作り直す。
//   node src/favicon/build.cjs   （Playwright のブラウザが別の場所なら CHROMIUM_PATH=... を付ける）
// Redmine はテーマの favicon/ にあるファイルを 1 つだけ使うので、どのブラウザでも出る ico にまとめる。
// 16px は線がにじまないよう、ピクセルに合わせた favicon-16.svg から描く。
const fs = require('fs'),
  path = require('path');
const { chromium } = require('@playwright/test');
const SRC = __dirname,
  OUT = path.join(__dirname, '../../themes/greenboard/favicon/favicon.ico');

(async () => {
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM_PATH || undefined });
  const render = async (file, size) => {
    const svg = fs.readFileSync(path.join(SRC, file), 'utf8');
    const p = await browser.newPage({ viewport: { width: size, height: size } });
    await p.setContent(`<style>body{margin:0}svg{display:block;width:${size}px;height:${size}px}</style>${svg}`);
    const png = await p.screenshot({ omitBackground: true });
    await p.close();
    return png;
  };
  const images = [
    [16, await render('favicon-16.svg', 16)],
    [32, await render('favicon.svg', 32)],
    [48, await render('favicon.svg', 48)]
  ];
  await browser.close();

  // ICO: 6 バイトのヘッダー + 16 バイトの目録 × 枚数 + PNG 本体
  const head = Buffer.alloc(6 + 16 * images.length);
  head.writeUInt16LE(1, 2);
  head.writeUInt16LE(images.length, 4);
  let offset = head.length;
  images.forEach(([size, png], i) => {
    const e = 6 + 16 * i;
    head[e] = head[e + 1] = size;
    head.writeUInt16LE(1, e + 4);
    head.writeUInt16LE(32, e + 6);
    head.writeUInt32LE(png.length, e + 8);
    head.writeUInt32LE(offset, e + 12);
    offset += png.length;
  });
  fs.mkdirSync(path.dirname(OUT), { recursive: true });
  fs.writeFileSync(OUT, Buffer.concat([head, ...images.map(([, png]) => png)]));
  console.log(`wrote ${path.relative(process.cwd(), OUT)} (${offset} bytes)`);
})();
