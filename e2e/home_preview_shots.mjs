// Screenshots of the ISOLATED homepage preview (lib/preview/home_preview.dart:
// sample data, no Firebase, no emulators). Build it first (from anr_travels):
//   flutter build web -t lib/preview/home_preview.dart -o build/web_home_preview
//     --no-web-resources-cdn --no-wasm-dry-run
// Then: node home_preview_shots.mjs
// Screenshots: e2e/screenshots/home-preview/*.png
import http from "node:http";
import {readFile, mkdir} from "node:fs/promises";
import {extname, join, normalize} from "node:path";
import {fileURLToPath} from "node:url";
import {chromium} from "playwright-core";

const here = fileURLToPath(new URL(".", import.meta.url));
const webRoot = join(here, "..", "build", "web_home_preview");
const shots = join(here, "screenshots", "home-preview");
const PORT = 7420;
const types = {".html": "text/html", ".js": "text/javascript",
  ".mjs": "text/javascript", ".json": "application/json",
  ".wasm": "application/wasm", ".css": "text/css", ".png": "image/png",
  ".jpg": "image/jpeg", ".otf": "font/otf", ".ttf": "font/ttf",
  ".ico": "image/x-icon"};
const server = http.createServer(async (req, res) => {
  const path = normalize(decodeURIComponent(req.url.split("?")[0]))
    .replace(/^([/\\])+/, "");
  const file = join(webRoot, path === "" ? "index.html" : path);
  if (!file.startsWith(webRoot)) return res.writeHead(403).end();
  try {
    res.writeHead(200, {"Content-Type": types[extname(file)] ||
      "application/octet-stream"}).end(await readFile(file));
  } catch {
    res.writeHead(200, {"Content-Type": "text/html"})
      .end(await readFile(join(webRoot, "index.html")));
  }
});
await new Promise((r) => server.listen(PORT, "127.0.0.1", r));
await mkdir(shots, {recursive: true});

// Phone: the owner's OnePlus 13s in CSS pixels (360 wide, density 3), made
// tall enough to show the whole homepage in one image. Desktop: 1440×1000.
const views = [
  {name: "phone-owner", role: "owner", width: 360, height: 2160, scale: 3,
    mobile: true},
  {name: "desktop-owner", role: "owner", width: 1440, height: 1000,
    scale: 1, mobile: false},
  {name: "phone-clerk", role: "clerk", width: 360, height: 1420, scale: 3,
    mobile: true},
];
const browser = await chromium.launch({channel: "chrome", headless: true});
let code = 0;
try {
  for (const v of views) {
    const context = await browser.newContext({
      viewport: {width: v.width, height: v.height},
      deviceScaleFactor: v.scale, isMobile: v.mobile, hasTouch: v.mobile});
    const page = await context.newPage();
    await page.goto(`http://127.0.0.1:${PORT}/?role=${v.role}`);
    await page.waitForSelector("flutter-view, flt-glass-pane",
      {timeout: 30000});
    await page.waitForTimeout(4000); // fonts, logo and first frame
    await page.screenshot({path: join(shots, v.name + ".png")});
    console.log("saved", v.name);
    await context.close();
  }
} catch (e) {
  code = 1;
  console.log("ERROR", e.message.split("\n")[0]);
} finally {
  await browser.close();
  server.close();
}
process.exit(code);
