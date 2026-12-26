#!/usr/bin/env node
// The Play Store's icon (512 x 512) and feature graphic (1024 x 500), from the app's own icon:
//
//   node scripts/store-graphics.js build/store
//
// The shapes and colours are read from android/app/src/main/res/drawable, so a new icon needs no
// change here. The app's pictures in the folder (test/store/pictures_test.dart) lose their alpha
// channel, which Play does not take. Needs puppeteer, Chrome and the Flutter SDK's Roboto (FLUTTER_ROOT).
const fs = require('fs'), path = require('path'), { execSync } = require('child_process');
const puppeteer = require(path.join(execSync('npm root -g').toString().trim(), 'puppeteer'));

const out = process.argv[2];
if (!out || !process.env.FLUTTER_ROOT) throw new Error('usage: FLUTTER_ROOT=<sdk> node scripts/store-graphics.js <folder>');
const res = path.join(__dirname, '../android/app/src/main/res/drawable');
const shapes = (file) => {
  const xml = fs.readFileSync(path.join(res, file), 'utf8');
  return [...xml.matchAll(/fillColor="([^"]+)"\s+android:pathData="([^"]+)"/g)].map(([, fill, d]) => ({ fill, d }));
};
const [ground] = shapes('ic_launcher_background.xml');
const baton = shapes('ic_launcher_foreground.xml').map((s) => `<path fill="${s.fill}" d="${s.d}"/>`).join('');
const font = fs.readFileSync(path.join(process.env.FLUTTER_ROOT, 'bin/cache/artifacts/material_fonts/Roboto-Medium.ttf')).toString('base64');

// A launcher shows the middle 72 of the drawing's 108; Play rounds the corners itself.
const icon = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="18 18 72 72" width="512" height="512">${baton}</svg>`;
const feature = `<style>
  @font-face { font-family: R; src: url(data:font/ttf;base64,${font}); }
  .f { width: 1024px; height: 500px; display: flex; align-items: center; font-family: R; color: #fff; }
  .f svg { width: 330px; height: 330px; margin: 0 44px 0 64px; }
  .f b { display: block; font: 104px/1 R; }
  .f span { display: block; font: 38px/1.3 R; margin-top: 20px; color: #C9D3DA; }
  </style><div class="f"><svg viewBox="26 26 56 56">${baton}</svg><div><b>Stafett</b><span>Chat over your MeshCore radio</span></div></div>`;

(async () => {
  fs.mkdirSync(out, { recursive: true });
  const browser = await puppeteer.launch({ executablePath: '/usr/bin/google-chrome', args: ['--disable-dev-shm-usage'] });
  try {
    const page = await browser.newPage();
    for (const [name, width, height, body] of [['icon', 512, 512, icon], ['feature-graphic', 1024, 500, feature]]) {
      await page.setViewport({ width, height });
      await page.setContent(`<body style="margin:0;background:${ground.fill}">${body}</body>`);
      await page.evaluate(() => document.fonts.ready);
      await page.screenshot({ path: path.join(out, `${name}.png`) });
    }
    for (const name of fs.readdirSync(out).filter((n) => /^\d-.*\.png$/.test(n))) {
      const file = path.join(out, name), png = fs.readFileSync(file);
      const width = png.readUInt32BE(16), height = png.readUInt32BE(20);
      await page.setViewport({ width, height });
      await page.setContent(`<body style="margin:0;background:#fff"><img style="display:block" src="data:image/png;base64,${png.toString('base64')}"></body>`);
      await page.evaluate(() => document.images[0].decode());
      await page.screenshot({ path: file });
    }
  } finally {
    await browser.close();
  }
})();
