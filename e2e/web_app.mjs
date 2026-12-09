// Helpers for driving the staff app (Flutter web) in Chrome with
// Playwright, through its accessibility tree like a keyboard/mouse user.
export function webApp(page) {
  const button = (name) => page.getByRole("button", {name, exact: true})
    .first();
  async function click(name) {
    await button(name).waitFor({timeout: 20000});
    await page.waitForTimeout(500);
    await button(name).click();
  }
  /** Click where the button is drawn, like a person with a mouse. */
  async function mouseClick(name) {
    await button(name).waitFor({timeout: 20000});
    await page.waitForTimeout(500);
    const b = await button(name).boundingBox();
    await page.mouse.click(b.x + b.width / 2, b.y + b.height / 2);
    await page.waitForTimeout(600);
  }
  async function type(label, value) {
    const box = page.getByRole("textbox", {name: label}).first();
    await box.waitFor({timeout: 20000});
    for (const delay of [30, 80, 150]) {
      await page.waitForTimeout(300);
      // Focus, not a pointer click: a click at a stale position could land
      // on a seat button after the page scrolled.
      await box.focus();
      await page.waitForTimeout(200);
      await page.keyboard.press("Control+A");
      await page.keyboard.press("Backspace");
      await page.keyboard.type(value, {delay});
      const actual = await page.evaluate(() => document.activeElement?.value);
      if (actual === value) return;
    }
    throw new Error(`Could not type into "${label}".`);
  }
  /** Everything a person can read on the page. */
  const text = () => page.evaluate(() => {
    const parts = [document.body.innerText];
    for (const el of document.querySelectorAll("[aria-label]")) {
      parts.push(el.getAttribute("aria-label"));
    }
    return parts.join("\n");
  });
  async function see(pattern, timeout = 30000) {
    const source = pattern instanceof RegExp ? pattern.source :
      pattern.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    await page.waitForFunction((src) => {
      const parts = [document.body.innerText];
      for (const el of document.querySelectorAll("[aria-label]")) {
        parts.push(el.getAttribute("aria-label"));
      }
      return new RegExp(src).test(parts.join("\n"));
    }, source, {timeout});
  }
  /** Click button or chip `name` drawn inside the first group (a card, a
   *  seat's gender row) whose label starts with `group`. */
  async function clickWithin(group, name, timeout = 20000) {
    const end = Date.now() + timeout;
    for (;;) {
      const hit = await page.evaluate(([g, n]) => {
        const label = (el) => (el.getAttribute("aria-label") ||
          el.innerText || "").trim();
        const all = [...document.querySelectorAll("flt-semantics, [role]")];
        const box = all.map((el) => [el, el.getBoundingClientRect()])
          .find(([el, r]) => label(el).startsWith(g) && r.height > 0);
        if (!box) return null;
        const outer = box[1];
        // Buttons, and choice chips (exposed as checkboxes).
        const pressable = ["button", "checkbox", "radio"];
        for (const el of all) {
          if (!pressable.includes(el.getAttribute("role")) ||
            label(el).split("\n")[0] !== n) continue;
          const r = el.getBoundingClientRect();
          if (r.top >= outer.top - 2 && r.bottom <= outer.bottom + 2 &&
            r.left >= outer.left - 2 && r.right <= outer.right + 2 &&
            r.top >= 60 && r.bottom <= window.innerHeight - 10) {
            return {x: r.x + r.width / 2, y: r.y + r.height / 2};
          }
        }
        return null;
      }, [group, name]);
      if (hit) {
        await page.mouse.click(hit.x, hit.y);
        await page.waitForTimeout(700);
        return;
      }
      if (Date.now() > end) {
        throw new Error(`No "${name}" button in "${group}"`);
      }
      await page.waitForTimeout(500);
    }
  }
  /** Scroll down until `name` inside the card starting with `group` can be
   *  clicked, then click it. */
  async function clickInCard(group, name) {
    await top();
    for (let i = 0; i < 25; i++) {
      try {
        await clickWithin(group, name, 1500);
        return;
      } catch {
        await page.mouse.wheel(0, 400);
        await page.waitForTimeout(500);
      }
    }
    throw new Error(`No "${name}" in "${group}"`);
  }
  /** Back to the top of the page. */
  async function top() {
    const size = page.viewportSize();
    await page.mouse.move(size.width / 2, size.height / 2);
    await page.mouse.wheel(0, -6000);
    await page.waitForTimeout(1200);
  }
  /** Scroll down until a button with this exact name is fully visible. */
  async function scrollToButton(name) {
    const size = page.viewportSize();
    await page.mouse.move(size.width / 2, size.height / 2);
    for (let i = 0; i < 25; i++) {
      const box = await button(name).boundingBox({timeout: 1000})
        .catch(() => null);
      if (box && box.y > 80 && box.y + box.height < size.height - 30) return;
      await page.mouse.wheel(0, 400);
      await page.waitForTimeout(500);
    }
    throw new Error("Could not scroll to " + name);
  }
  /** Sign in on the staff sign-in page (enables Flutter semantics first). */
  async function signIn(url, email, password) {
    await page.goto(url);
    for (let i = 0; i < 20; i++) {
      if (await page.getByRole("textbox", {name: "Email"}).count()) break;
      const ph = page.locator("flt-semantics-placeholder");
      if (await ph.count()) await ph.first().click({force: true})
        .catch(() => {});
      await page.waitForTimeout(500);
    }
    await type("Email", email);
    await type("Password", password);
    await click("Sign in");
    await see(/Good (morning|afternoon|evening)/);
  }
  const tab = (name) => page.getByText(new RegExp(`^${name}(\\s+Tab \\d of \\d)?$`))
    .or(page.getByLabel(new RegExp(`^${name}(\\s+Tab \\d of \\d)?$`))).first();
  return {button, click, mouseClick, type, text, see, clickWithin,
    clickInCard, top, scrollToButton, signIn, tab};
}
