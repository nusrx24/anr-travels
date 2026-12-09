// adb helpers shared by the Android checks: read the screen through the
// accessibility tree (uiautomator), tap, type, scroll and take screenshots
// on ONE device: the ANR_Demo_API37 emulator or a USB phone
// (ANDROID_SERIAL). Positions are taken from the device's own screen size
// and density, so a real phone works as well as the emulator.
import {execFile, execFileSync} from "node:child_process";
import {mkdirSync} from "node:fs";
import {join} from "node:path";
import {promisify} from "node:util";
import {fileURLToPath} from "node:url";

const here = fileURLToPath(new URL(".", import.meta.url));
const ADB = process.env.ADB ||
  "C:/Users/Nusair/AppData/Local/Android/Sdk/platform-tools/adb.exe";
export const DEVICE = process.env.ANDROID_SERIAL || "emulator-5554";
export const PKG = "com.example.anr_travels";

export const adb = (...args) => execFileSync(ADB, ["-s", DEVICE, ...args],
  {encoding: "utf8", maxBuffer: 64 << 20, stdio: ["ignore", "pipe", "pipe"]});
/** Same, without blocking: for two devices pressing at the same moment. */
export const adbAsync = (...args) =>
  promisify(execFile)(ADB, ["-s", DEVICE, ...args]);
export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/** Screenshots go to e2e/screenshots/<folder>/. */
export function screenshotsIn(folder) {
  const dir = join(here, "screenshots", folder);
  mkdirSync(dir, {recursive: true});
  return dir;
}

/** The phone's 127.0.0.1 → this computer's isolated demo-check ports. */
export function reversePorts() {
  adb("reverse", "--remove-all");
  for (const [phone, host] of [[9099, 9199], [8085, 8186], [5001, 5101],
    [5000, 5050]]) {
    adb("reverse", `tcp:${phone}`, `tcp:${host}`);
  }
}

/** Current screen in pixels and dp scale (a test may shrink the screen). */
export function screen() {
  const size = adb("shell", "wm", "size");
  const dens = adb("shell", "wm", "density");
  const [, w, h] = /Override size: (\d+)x(\d+)/.exec(size) ||
    /Physical size: (\d+)x(\d+)/.exec(size);
  const [, dpi] = /Override density: (\d+)/.exec(dens) ||
    /Physical density: (\d+)/.exec(dens);
  return {w: +w, h: +h, dp: +dpi / 160};
}

/** Accessibility nodes on screen: text/desc, bounds centre. */
export function nodes() {
  let xml;
  try {
    adb("shell", "rm", "-f", "/sdcard/anr_ui.xml");
    adb("shell", "uiautomator", "dump", "/sdcard/anr_ui.xml");
    xml = adb("shell", "cat", "/sdcard/anr_ui.xml");
  } catch {
    return []; // screen still changing (e.g. splash); try again
  }
  const out = [];
  const attr = (node, name) => (new RegExp(` ${name}="([^"]*)"`)
    .exec(node) || [])[1] || "";
  for (const node of xml.match(/<node [^>]*>/g) || []) {
    const label = (attr(node, "text") || attr(node, "content-desc") ||
      attr(node, "hint")).replace(/&#10;/g, "\n").replace(/&amp;/g, "&")
      .replace(/&quot;/g, "\"");
    const m = /\[(\d+),(\d+)\]\[(\d+),(\d+)\]/.exec(attr(node, "bounds"));
    if (!label || !m) continue;
    out.push({label, x: (+m[1] + +m[3]) / 2, y: (+m[2] + +m[4]) / 2,
      top: +m[2], bottom: +m[4]});
  }
  return out;
}
export const matches = (n, what) => what instanceof RegExp ?
  what.test(n.label) : n.label === what || n.label.split("\n")[0] === what;
export async function find(what, timeout = 30000) {
  const end = Date.now() + timeout;
  for (;;) {
    const hit = nodes().find((n) => matches(n, what));
    if (hit) return hit;
    if (Date.now() > end) throw new Error("Not on screen: " + what);
    await sleep(1000);
  }
}
export async function tap(what) {
  const n = await find(what);
  adb("shell", "input", "tap", String(Math.round(n.x)),
    String(Math.round(n.y)));
  await sleep(1200);
}
/** One swipe: "up" moves the page content up (shows what is below). The
 *  finger stops before lifting, so the page moves exactly this distance
 *  (no fling that overshoots what we are looking for). */
export function swipe(dir = "up") {
  const {w, h} = screen();
  const [a, b] = dir === "up" ? [0.71, 0.375] : [0.375, 0.71];
  const x = w >> 1;
  const ys = [0, 0.25, 0.5, 0.75, 1].map((t) =>
    Math.round(h * (a + (b - a) * t)));
  adb("shell", [`input motionevent DOWN ${x} ${ys[0]}`,
    ...ys.slice(1).map((y) => `input motionevent MOVE ${x} ${y}`),
    "sleep 0.3", `input motionevent UP ${x} ${ys[4]}`].join("; "));
}
/** A node fully visible between the app bar and the gesture bar (12 dp). */
export function visible(what, {last = false} = {}) {
  const {h, dp} = screen();
  const all = nodes().filter((n) => matches(n, what));
  const hit = last ? all.pop() : all[0];
  return hit && hit.bottom < h - 12 * dp && hit.top > 137 * dp ? hit : null;
}
/** Scroll until `what` is on screen (dir "up" = further down the page). */
export async function scrollFind(what, {last = false, tries = 10,
  dir = "up"} = {}) {
  for (let i = 0; i < tries; i++) {
    const hit = visible(what, {last});
    if (hit) return hit;
    swipe(dir);
    await sleep(1500); // let the page stop moving
  }
  throw new Error("Could not scroll to: " + what);
}
/** Scroll until `what` is on screen, then tap it. */
export async function scrollTap(what, options = {}) {
  const hit = await scrollFind(what, options);
  adb("shell", "input", "tap", String(Math.round(hit.x)),
    String(Math.round(hit.y)));
  await sleep(1200);
}
/** Tap `button` inside the first card whose label matches `card` (the
 *  trip list order changes with the time of day). */
export async function tapInCard(card, button, tries = 8) {
  for (let i = 0; i < tries; i++) {
    const all = nodes();
    const c = all.find((n) => matches(n, card));
    const b = c && all.find((n) => matches(n, button) &&
      n.top >= c.top && n.bottom <= c.bottom);
    const {h, dp} = screen();
    if (b && b.bottom < h - 12 * dp && b.top > 137 * dp) {
      adb("shell", "input", "tap", String(Math.round(b.x)),
        String(Math.round(b.y)));
      await sleep(1200);
      return;
    }
    swipe("up");
    await sleep(1500);
  }
  throw new Error(`Could not find "${button}" in "${card}"`);
}
export async function typeInto(what, text) {
  await tap(what);
  // `input text` needs spaces as %s.
  adb("shell", "input", "text", text.replace(/ /g, "%s"));
  await sleep(800);
}
export function shotTo(dir, name) {
  adb("shell", "screencap", "-p", "/sdcard/anr_shot.png");
  adb("pull", "/sdcard/anr_shot.png", join(dir, name + ".png"));
}
export const back = async () => {
  adb("shell", "input", "keyevent", "KEYCODE_BACK");
  await sleep(1500);
};
/** Fresh app, screen awake, phone ports leading to the isolated emulators. */
export function launchFresh() {
  adb("shell", "input", "keyevent", "KEYCODE_WAKEUP");
  reversePorts();
  adb("shell", "wm", "size", "reset");
  adb("shell", "am", "force-stop", PKG);
  try {
    adb("shell", "pm", "clear", PKG);
  } catch {
    // OnePlus/ColorOS phones refuse `pm clear` over USB. The demo build is
    // debuggable, so remove its own saved data (sign-in, cache) instead.
    adb("shell", "run-as", PKG, "sh", "-c",
      "'rm -rf shared_prefs databases files cache code_cache no_backup app_*'");
  }
  adb("shell", "monkey", "-p", PKG, "-c",
    "android.intent.category.LAUNCHER", "1");
}
/** The app in front is not ours (a browser, share sheet, print dialog). */
export function otherAppInFront() {
  const top = adb("shell", "dumpsys", "activity", "activities");
  const resumed = /(?:topResumedActivity|mResumedActivity)[^\n]*/
    .exec(top)?.[0] ?? "";
  return resumed !== "" && !resumed.includes(PKG);
}
