// Builds website/index.html (English) and website/ru/index.html (Russian).
//   node website/build.mjs           writes the pages
//   node website/build.mjs --check   fails if the committed pages are out of date
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { en, ru } from './src/text.mjs';
import { page } from './src/page.mjs';

let stale = 0;
for (const [text, file] of [[en, 'index.html'], [ru, 'ru/index.html']]) {
  const url = new URL(file, import.meta.url);
  const html = page(text);
  if (process.argv.includes('--check')) {
    if (!existsSync(url) || readFileSync(url, 'utf8') !== html) { console.error(`${file} is out of date, run: node website/build.mjs`); stale = 1; }
  } else writeFileSync(url, html);
}
process.exit(stale);
