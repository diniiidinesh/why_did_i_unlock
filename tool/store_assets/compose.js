// Composes the store artwork from ui/*.png. Usage: node compose.js <outDir>
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');

(async () => {
  const out = process.argv[2];
  fs.mkdirSync(out, { recursive: true });
  const browser = await chromium.launch();
  // Screenshots at 2x (2160x3840, within Play's 7680px limit).
  // The feature graphic must be exactly 1024x500.
  for (const [scale, sel] of [[2, '.s:not(#feature-graphic)'], [1, '#feature-graphic']]) {
    const page = await browser.newPage({ viewport: { width: 4700, height: 4200 }, deviceScaleFactor: scale });
    await page.goto('file://' + path.join(__dirname, 'compose.html'));
    await page.evaluate(() => document.fonts.ready);
    for (const el of await page.$$(sel)) {
      await el.screenshot({ path: path.join(out, (await el.getAttribute('id')) + '.png') });
    }
    await page.close();
  }
  await browser.close();
})();
