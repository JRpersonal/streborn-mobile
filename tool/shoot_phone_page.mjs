// Captures the STR agent's phone page (the page the app shows in its web
// view) for the store screenshots, at the exact size the web view has on
// each store device. tool/make_screenshots.py runs it; the Flutter side
// (screenshots/store_screenshots_test.dart) then draws each capture where the
// web view sits, so the result looks like the app on a phone.
//
// It reuses the phone-page mock of the main STR repository (read only):
// internal/webui/assets/index.html is the page itself, and
// desktop-app/frontend/testkit/ answers every request it makes with demo
// data. Nothing leaves the machine and no speaker is contacted. Playwright
// comes from that repository's screenshot harness
// (desktop-app/frontend/screenshots: `npm install` there once).
//
//   node tool/shoot_phone_page.mjs [path to the STR repository]
//
// The STR repository defaults to ../streborn next to this repository, or
// STR_REPO. Output: build/store-shots/page/<device>/<lang>/<view>.png.
//
// The page asks for the system font stack (-apple-system, Segoe UI, Roboto);
// a phone renders it in its own system font, a Windows PC in Segoe UI. Roboto
// from the Flutter SDK (the font the native screens use) is injected instead,
// so the captures do not depend on the PC they are taken on.

import { mkdir, readFile } from 'node:fs/promises';
import { existsSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { fileURLToPath, pathToFileURL } from 'node:url';
import path from 'node:path';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(HERE, '..');
const STR = path.resolve(process.argv[2] || process.env.STR_REPO || path.join(ROOT, '..', 'streborn'));
const FRONTEND = path.join(STR, 'desktop-app', 'frontend');
const OUT = path.join(ROOT, 'build', 'store-shots', 'page');

const PLAYWRIGHT = [
  path.join(FRONTEND, 'screenshots', 'node_modules', 'playwright', 'index.mjs'),
  path.join(FRONTEND, 'e2e', 'node_modules', 'playwright', 'index.mjs'),
].find((p) => existsSync(p));
if (!PLAYWRIGHT) {
  console.error(`Playwright not found under ${FRONTEND}. Run "npm install" in desktop-app/frontend/screenshots there once.`);
  process.exit(2);
}
const { chromium } = await import(pathToFileURL(PLAYWRIGHT).href);
const { PHONE } = await import(pathToFileURL(path.join(FRONTEND, 'testkit', 'demo-data.mjs')).href);
const { phoneHandler } = await import(pathToFileURL(path.join(FRONTEND, 'testkit', 'phone-mock.mjs')).href);

// Roboto from the Flutter SDK, the same files the Flutter side loads.
function flutterRoot() {
  if (process.env.FLUTTER_ROOT) return process.env.FLUTTER_ROOT;
  const cmd = process.platform === 'win32' ? 'where' : 'which';
  const hit = execFileSync(cmd, ['flutter'], { encoding: 'utf8' }).split(/\r?\n/)[0].trim();
  return path.resolve(path.dirname(hit), '..');
}
const FONTS = path.join(flutterRoot(), 'bin', 'cache', 'artifacts', 'material_fonts');
const FONT_FILES = { 400: 'roboto-regular.ttf', 500: 'roboto-medium.ttf', 600: 'roboto-medium.ttf', 700: 'roboto-bold.ttf' };

// Keep in step with DEVICES in screenshots/store_screenshots_test.dart: the
// logical screen size minus the speaker screen's app bar (48 + 2).
const APP_BAR = 50;
// The app's web view appends this to its user agent (lib/src/app_version.dart),
// and the phone page then hides its browser-only parts (the "Add to Home
// screen" tip, its logo tile). The capture shows the page as the app shows it.
const IN_APP = ' STRebornApp/store-shot';
const DEVICES = {
  android: { w: 432, h: 768, dpr: 2.5, ua: 'Mozilla/5.0 (Linux; Android 15; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36' },
  'android-7in': { w: 600, h: 960, dpr: 2, ua: 'Mozilla/5.0 (Linux; Android 15; Tablet) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36' },
  'android-10in': { w: 800, h: 1280, dpr: 2, ua: 'Mozilla/5.0 (Linux; Android 15; Tablet) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36' },
  'iphone-6.9': { w: 440, h: 956, dpr: 3, ua: PHONE.USER_AGENT },
  'ipad-13': { w: 1032, h: 1376, dpr: 2, ua: PHONE.USER_AGENT.replace('iPhone;', 'iPad;') },
};
// The languages and the demo speakers' names in each, shared with the Flutter
// side and the store texts. STR_SHOT_LANGS=de,fr limits a run.
const ONLY = (process.env.STR_SHOT_LANGS || '').split(',').filter(Boolean);
const LANGUAGES = JSON.parse(await readFile(path.join(ROOT, 'store', 'languages.json'), 'utf8'))
  .filter((l) => !ONLY.length || ONLY.includes(l.app));

// The demo speakers carry English names; every other set shows its own, on
// the page as on the native screens. Longest first, so "Living Room NAS" is
// not cut in two.
const speakerNames = ({ rooms: [living, kitchen, bedroom, office], nas }) => [
  ['Living Room NAS', nas || `${living} NAS`],
  ['Living Room', living],
  ['Kitchen', kitchen],
  ['Bedroom', bedroom],
  ['Office', office],
];

// The testkit's demo stations carry real station names (BBC Radio 1, NPR,
// KEXP, ...). Store screenshots must not show third-party brands, so every
// set shows invented names instead, each starting with the letter of the
// demo tile it sits on. Longest first.
const STATION_NAMES = [
  ['Rock Antenne Demo', 'Riverside Rock'],
  ['Radio Swiss Jazz', 'Swing Street Radio'],
  ['Best Of Rock.FM', 'Rockline FM'],
  ['Radio Paradise', 'Paradise Waves'],
  ['BBC Radio 1', 'Bluebird Radio'],
  ['Classic FM', 'Classic Hall'],
  ['NPR Music', 'Night Music'],
  ['NPR News', 'Newsroom 24'],
  ['Jazz24', 'Jazz Corner'],
  ['KEXP', 'Kestrel Indie'],
  ['FIP', 'Fieldnotes FM'],
];

// Hands the mock a route whose fulfill() renames the speakers and stations in
// every API answer (JSON, XML) and the speakers in the page title. The page's own code and text are
// left alone.
function renamingRoute(route, names) {
  const rename = (text) => names.reduce((t, [en, local]) => t.split(en).join(local), text);
  return {
    request: () => route.request(),
    abort: (...a) => route.abort(...a),
    continue: (...a) => route.continue(...a),
    fulfill: (opts) => {
      if (typeof opts.body !== 'string') return route.fulfill(opts);
      const html = /html/.test(opts.contentType || '');
      const body = html
        ? opts.body.replace(/<title>([^<]*)<\/title>/, (_, t) => `<title>${rename(t)}</title>`)
        : rename(opts.body);
      return route.fulfill({ ...opts, body });
    },
  };
}

// play: a station playing, with the keys below. keys: the keys scrolled to
// the top, second row (a key pressed twice) shown. find: the station search.
const VIEWS = ['play', 'keys', 'find'];

async function drive(page, view) {
  await page.waitForSelector('#presets .preset.has-art', { timeout: 9000 });
  if (view === 'keys') {
    await page.waitForSelector('#presetRowSw button[data-row="2"]', { timeout: 9000 });
    await page.click('#presetRowSw button[data-row="2"]');
    await page.waitForSelector('#presets .preset.active[data-slot="9"]', { timeout: 9000 });
    await page.evaluate(() => {
      // Below the page's sticky header, not under it.
      const e = document.querySelector('#presetHead') || document.querySelector('#presets');
      const head = document.querySelector('header');
      const top = head ? head.getBoundingClientRect().bottom : 0;
      window.scrollTo(0, e.getBoundingClientRect().top + window.scrollY - top - 12);
    });
  } else if (view === 'find') {
    await page.click('#tabBrowse');
    await page.waitForSelector('#panelBrowse:not([hidden])', { timeout: 9000 });
    await page.fill('#q', 'rock');
    await page.click('#btnSearch');
    await page.waitForSelector('#results .station', { timeout: 9000 });
    await page.evaluate(() => {
      document.activeElement && document.activeElement.blur();
      window.scrollTo(0, 0);
    });
  } else {
    await page.evaluate(() => window.scrollTo(0, 0));
  }
  await page.waitForTimeout(700); // art and transitions settle
}

const phone = phoneHandler({
  indexHTML: await readFile(path.join(STR, 'internal', 'webui', 'assets', 'index.html'), 'utf8'),
  iconPNG: await readFile(path.join(STR, 'internal', 'webui', 'assets', 'icon.png')),
});
const fontCSS = Object.entries(FONT_FILES).map(([w, f]) =>
  `@font-face{font-family:"ShotRoboto";font-weight:${w};src:url("${PHONE.ORIGIN}/__shotfont/${f}") format("truetype");}`).join('')
  + '*,*::before,*::after{font-family:"ShotRoboto",sans-serif !important;}';

const browser = await chromium.launch({ headless: true });
let ok = 0;
let fail = 0;
try {
  for (const [device, d] of Object.entries(DEVICES)) {
    for (const language of LANGUAGES) {
      const apple = /^i/.test(device);
      if (apple && !language.appstore) continue;
      const lang = language.page;
      const dir = path.join(OUT, device, lang);
      await mkdir(dir, { recursive: true });
      const ctx = await browser.newContext({
        viewport: { width: d.w, height: d.h - APP_BAR }, deviceScaleFactor: d.dpr,
        isMobile: true, hasTouch: true, locale: lang, timezoneId: 'Europe/Berlin',
        userAgent: d.ua + IN_APP, colorScheme: 'light', reducedMotion: 'reduce',
      });
      await ctx.addInitScript((l) => {
        try {
          localStorage.setItem('str.remote.lang', l);
          // A stored language looks like an old visitor, who gets a one-time
          // note about the new layout. It does not belong into a picture.
          localStorage.setItem('str.ui2LookSeen', '1');
        } catch (e) { /* storage off */ }
      }, lang);
      const names = [...STATION_NAMES, ...speakerNames(language)];
      await ctx.route('**/*', (route) => phone.handle(renamingRoute(route, names)));
      // Registered last, so it wins over the catch-all above.
      await ctx.route('**/__shotfont/*', async (route) => {
        const f = path.basename(new URL(route.request().url()).pathname);
        await route.fulfill({ status: 200, contentType: 'font/ttf', body: await readFile(path.join(FONTS, f)) });
      });
      for (const view of VIEWS) {
        phone.options.view = view;
        phone.options.grouped = false;
        phone.options.row2 = view === 'keys';
        // The agent answers /api/library/servers with "name"
        // (internal/webui/librarybrowse.go); the testkit's demo list carries
        // "friendlyName" only, so the page would show the raw UDN.
        phone.options.overrides = {
          '/api/library/servers': { body: [{ udn: 'uuid:demo-mediaserver', name: 'Living Room NAS' }] },
        };
        phone.options.playing = view === 'keys'
          ? { name: 'Jazz Lounge', loc: 'http://192.0.2.50:8888/stream/9', key: '' } : null;
        const page = await ctx.newPage();
        page.on('pageerror', (e) => console.warn(`  [${device}/${lang}/${view}] pageerror: ${e.message}`));
        try {
          await page.goto(PHONE.ORIGIN + '/', { waitUntil: 'domcontentloaded' });
          await page.addStyleTag({ content: fontCSS });
          await page.evaluate(() => document.fonts.ready);
          await drive(page, view);
          const file = path.join(dir, view + '.png');
          await page.screenshot({ path: file });
          console.log(`ok   ${device}/${lang}/${view}`);
          ok++;
        } catch (e) {
          console.error(`FAIL ${device}/${lang}/${view}: ${e.message}`);
          fail++;
        }
        await page.close();
      }
      await ctx.close();
    }
  }
} finally {
  await browser.close();
}
console.log(`\n${ok} ok, ${fail} failed -> ${OUT}`);
if (fail) process.exitCode = 1;
