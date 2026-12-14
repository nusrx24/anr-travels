// Phone-WIDTH screenshots of every main staff screen, in Chrome (mobile
// emulation; NOT a real device: keyboard and touch need the phone). Runs on
// a throwaway copy of .\demo-data (isolated e2e emulators).
//   cd e2e; npm run build-demo-app
//   firebase --config ../firebase.e2e.json emulators:exec --project demo-anr-travels --only auth,firestore,functions --import ../demo-data "node mobile_tour.mjs"
// Screenshots: e2e/screenshots/mobile/<width>/*.png
import http from "node:http";
import {readFile, mkdir} from "node:fs/promises";
import {extname, join, normalize} from "node:path";
import {fileURLToPath} from "node:url";
import {chromium} from "playwright-core";
import {auth, newPassword} from "./common.mjs";
import {webApp} from "./web_app.mjs";

const here = fileURLToPath(new URL(".", import.meta.url));
const webRoot = join(here, "..", "build", "web_demo_check");
const PORT = 7413;
const types = {".html": "text/html", ".js": "text/javascript",
  ".mjs": "text/javascript", ".json": "application/json",
  ".wasm": "application/wasm", ".css": "text/css", ".png": "image/png",
  ".otf": "font/otf", ".ttf": "font/ttf", ".ico": "image/x-icon"};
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

const password = newPassword();
const owner = await auth.getUserByEmail("owner@anr-demo.test");
await auth.updateUser(owner.uid, {password});

const browser = await chromium.launch({channel: "chrome", headless: true});
const results = [];
const MORE = ["Buses & Seats", "Drivers & Conductors", "Routes & Stops",
  "Schedules", "Collections", "Reports", "Text Messages",
  "Staff & Permissions", "Activity History", "Settings"];

for (const [width, height] of [[360, 780], [320, 640]]) {
  const dir = join(here, "screenshots", "mobile", String(width));
  await mkdir(dir, {recursive: true});
  const context = await browser.newContext({viewport: {width, height},
    deviceScaleFactor: 2, isMobile: true, hasTouch: true});
  const page = await context.newPage();
  const web = webApp(page);
  // The local Auth emulator's red warning bar covers the bottom tabs; real
  // users never see it.
  const hideEmulatorBar = () => page.evaluate(() => {
    for (const el of document.querySelectorAll(".firebase-emulator-warning")) {
      el.remove();
    }
  });
  const shot = async (name) => {
    await page.waitForTimeout(1800);
    await hideEmulatorBar();
    await page.screenshot({path: join(dir, name + ".png")});
  };
  const scroll = async (dy) => {
    await page.mouse.move(width / 2, height / 2);
    await page.mouse.wheel(0, dy);
    await page.waitForTimeout(900);
  };
  /** Press a control by its accessible name, then wait. */
  const press = async (name) => {
    const target = page.getByRole("button", {name, exact: true})
      .or(page.getByRole("tab", {name, exact: true}))
      .or(page.getByText(name, {exact: true})).first();
    await target.waitFor({timeout: 15000});
    const b = await target.boundingBox();
    await page.mouse.click(b.x + b.width / 2, b.y + b.height / 2);
    await page.waitForTimeout(1500);
  };
  /** The app's own Back arrow (pushed screens), if there is one. */
  const back = async () => {
    const b = page.getByRole("button", {name: "Back", exact: true}).first();
    if (await b.count()) {
      await b.click().catch(() => {});
      await page.waitForTimeout(1500);
    }
  };
  /** Tap a bottom tab where it is drawn (four equal tabs, like a thumb). */
  const tabTap = async (name) => {
    const index = ["Home", "Trips", "Bookings", "More"].indexOf(name);
    await page.mouse.click(width * (index + 0.5) / 4, height - 30);
    await page.waitForTimeout(2000);
  };
  /** Reload at Home (the login stays), so every screen starts the same way. */
  const home = async () => {
    await page.goto(`http://127.0.0.1:${PORT}/`);
    await web.see(/Good (morning|afternoon|evening)/, 60000);
    await hideEmulatorBar();
    await page.waitForTimeout(1500);
  };
  const step = async (name, fn) => {
    try {
      await fn();
      results.push(`ok   ${width} ${name}`);
    } catch (e) {
      results.push(`FAIL ${width} ${name}: ${e.message.split("\n")[0]}`);
      await page.screenshot({path: join(dir, "FAILED-" + name + ".png")})
        .catch(() => {});
    }
  };

  await step("01-sign-in", async () => {
    await page.goto(`http://127.0.0.1:${PORT}/`);
    await page.waitForTimeout(4000);
    await shot("01-sign-in");
    await web.signIn(`http://127.0.0.1:${PORT}/`, "owner@anr-demo.test",
      password);
    await hideEmulatorBar();
  });
  await step("02-home", async () => {
    await shot("02-home");
    await scroll(650);
    await shot("03-home-lower");
    await scroll(650);
    await shot("04-home-bottom");
  });
  await step("05-trips", async () => {
    await home();
    await tabTap("Trips");
    await web.see("Eravur → Colombo");
    await shot("05-trips");
  });
  await step("06-seat-map", async () => {
    await home();
    await tabTap("Trips");
    await web.see("Eravur → Colombo");
    await press("Book seats");
    await web.see(/Seat 03/);
    await page.waitForTimeout(2500);
    await shot("06-trip-seat-map");
    await web.mouseClick("Seat 03, available");
    await web.mouseClick("Seat 04, available");
    await shot("07-two-seats-selected");
    await scroll(700);
    await shot("08-passenger-form");
    await scroll(900);
    await shot("09-bookings-on-trip");
  });
  await step("10-booking-details", async () => {
    await web.scrollToButton("Payments & refund");
    await page.getByRole("button", {name: "Payments & refund", exact: true})
      .first().click();
    await web.see("Booking details & payments");
    await shot("10-booking-details");
    await scroll(800);
    await shot("11-payment-form");
    await back();
    await page.waitForTimeout(1500);
  });
  await step("12-bookings-tab", async () => {
    await home();
    await tabTap("Bookings");
    await page.waitForTimeout(2500);
    await shot("12-bookings-tab");
  });
  let n = 13;
  for (const feature of MORE) {
    const name = `${n++}-${feature.toLowerCase().replace(/[^a-z]+/g, "-")}`;
    await step(name, async () => {
      await home();
      await tabTap("More");
      await page.waitForTimeout(1200);
      if (feature === MORE[0]) await shot("13-more-menu");
      await press(feature);
      await page.waitForTimeout(2500);
      await shot(name);
      await scroll(700);
      await shot(name + "-lower");
      await back();
      await page.waitForTimeout(1200);
    });
  }
  await context.close();
}
await browser.close();
server.close();
console.log(results.join("\n"));
console.log("MOBILE TOUR DONE");
