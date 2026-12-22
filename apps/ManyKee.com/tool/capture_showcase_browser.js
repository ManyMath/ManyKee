// Capture the web and phone screenshots for the ManyKee.com showcase from the
// built Flutter web app, with the example vault unlocked. tool/capture_showcase.sh
// runs this; it serves the dist and passes the address.
//
// Usage
//   NODE_PATH=<node_modules with playwright> \
//     node capture_showcase_browser.js <base-url> <vault.kdbx> <out-dir> <master-password> web|phone...
//
// Shots, light and dark, written to <out-dir>:
//   web      web-*.png       1152x720 at scale 2 (2304x1440): a search
//                            across the vault, with one result open.
//   phone    phone-*.png     390x844 at scale 2, touch: the Email entry with
//                            its one-time code.
//            phone-2-*.png   the same, the entry list of the Personal group.
//
// The app follows the system colour scheme on a fresh profile, so the theme
// comes from Playwright's colorScheme. Passwords stay masked. Any request that
// is not for the local server is blocked and fails the run.
const fs = require("fs");
const path = require("path");

const USAGE =
  "usage: NODE_PATH=<node_modules with playwright> node capture_showcase_browser.js " +
  "<base-url> <vault.kdbx> <out-dir> <master-password> web|phone...";

let chromium;
try {
  ({ chromium } = require("playwright"));
} catch (_) {
  console.error(`the playwright package was not found; set NODE_PATH to a node_modules directory that has it\n${USAGE}`);
  process.exit(2);
}

const [base, vaultPath, outDir, masterPassword, ...targets] = process.argv.slice(2);
if (!masterPassword || targets.length === 0 || targets.some((t) => !["web", "phone"].includes(t))) {
  console.error(USAGE);
  process.exit(2);
}

const button = (page, text) =>
  page.locator('flt-semantics[role="button"]', { hasText: text });

// Group and entry rows carry their name as the node's label, with their
// own buttons as children, so match the label as well as the text.
const row = (page, name) =>
  page
    .locator(`flt-semantics[role="button"][aria-label="${name}"]`)
    .or(button(page, new RegExp(`^${name}$`)))
    .first();

async function tap(page, locator) {
  await locator.waitFor({ state: "attached", timeout: 30000 });
  const box = await locator.boundingBox();
  await page.mouse.click(box.x + box.width / 2, box.y + box.height / 2);
}

async function enableSemantics(page) {
  // Turn on Flutter's semantics tree so widgets can be found by label. On a
  // touch viewport the enabler wants a pointer inside the placeholder's box.
  await page.waitForSelector("flt-semantics-placeholder", { state: "attached", timeout: 30000 });
  await page.evaluate(() => {
    const p = document.querySelector("flt-semantics-placeholder");
    const b = p.getBoundingClientRect();
    const o = { bubbles: true, clientX: b.x + b.width / 2, clientY: b.y + b.height / 2 };
    p.dispatchEvent(new PointerEvent("pointerdown", { ...o, pointerType: "touch" }));
    p.dispatchEvent(new PointerEvent("pointerup", { ...o, pointerType: "touch" }));
    p.dispatchEvent(new MouseEvent("click", o));
  });
}

async function typeInto(page, field, text) {
  // Flutter drops keystrokes that arrive before its text input connection is
  // up, so wait after focusing, type slowly, and check the length landed.
  for (let attempt = 0; attempt < 3; attempt++) {
    await tap(page, field);
    await page.waitForTimeout(500);
    await page.keyboard.press("Control+A");
    await page.keyboard.press("Delete");
    await page.keyboard.type(text, { delay: 25 });
    const length = await field.evaluate((input) => input.value.length);
    if (length === text.length) return;
  }
  throw new Error("text could not be typed completely");
}

async function unlock(page) {
  await page.goto(`${base}/web/`, { waitUntil: "networkidle" });
  await page.waitForSelector("flutter-view", { timeout: 30000 });
  await enableSemantics(page);
  const chooseFile = button(page, "Choose file…");
  await chooseFile.waitFor({ state: "attached", timeout: 30000 });
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), chooseFile.click()]);
  await chooser.setFiles(vaultPath);
  await button(page, path.basename(vaultPath)).waitFor({ state: "attached" });
  await typeInto(page, page.locator("flt-semantics input").first(), masterPassword);
  await page.keyboard.press("Enter");
  await row(page, "Vault root").waitFor({ state: "attached", timeout: 60000 });
}

// Block and report anything that would leave the machine.
async function newContext(browser, options) {
  const context = await browser.newContext(options);
  const local = new URL(base).origin;
  await context.route("**/*", (route) => {
    const url = route.request().url();
    if (url.startsWith(`${local}/`) || url.startsWith("data:") || url.startsWith("blob:")) {
      return route.continue();
    }
    offMachine.push(url);
    return route.abort();
  });
  return context;
}
const offMachine = [];

async function save(page, name, theme, neutral) {
  if ((await button(page, "Hide password").count()) > 0) {
    throw new Error("a password is revealed; it must stay masked");
  }
  if (neutral) await page.mouse.move(neutral.x, neutral.y);
  await page.waitForTimeout(1000);
  // Take the picture once two consecutive frames are identical, so nothing
  // is mid-animation. A one-time code counts down every second, so a view
  // with one settles only by luck; take the latest frame after a few tries.
  let previous = await page.screenshot();
  let current = previous;
  for (let attempt = 0; attempt < 8; attempt++) {
    await page.waitForTimeout(400);
    current = await page.screenshot();
    if (current.equals(previous)) break;
    previous = current;
  }
  const target = path.join(outDir, `${name}-${theme}.png`);
  fs.writeFileSync(target, current);
  console.log(`captured ${target}`);
}

async function web(browser, theme) {
  const context = await newContext(browser, {
    viewport: { width: 1152, height: 720 },
    deviceScaleFactor: 2,
    colorScheme: theme,
  });
  const page = await context.newPage();
  try {
    await unlock(page);
    await typeInto(page, page.locator('input[aria-label="Search vault"]'), "portal");
    await button(page, "Search results").or(page.getByText("Search results")).first()
      .waitFor({ state: "attached", timeout: 15000 });
    await tap(page, row(page, "Juniper Dental"));
    await button(page, "Copy username").waitFor({ state: "attached", timeout: 30000 });
    // Below the group tree, where nothing reacts to hover.
    await save(page, "web", theme, { x: 150, y: 640 });
  } finally {
    await context.close();
  }
}

async function phone(browser, theme) {
  const context = await newContext(browser, {
    viewport: { width: 390, height: 844 },
    deviceScaleFactor: 2,
    isMobile: true,
    hasTouch: true,
    colorScheme: theme,
  });
  const page = await context.newPage();
  try {
    await unlock(page);
    await tap(page, row(page, "Personal"));
    await row(page, "Streaming").waitFor({ state: "attached", timeout: 30000 });
    await save(page, "phone-2", theme);
    await tap(page, row(page, "Email"));
    await button(page, "Copy one-time code").waitFor({ state: "attached", timeout: 30000 });
    await save(page, "phone", theme);
  } finally {
    await context.close();
  }
}

(async () => {
  fs.mkdirSync(outDir, { recursive: true });
  const browser = await chromium.launch({ channel: "chrome", headless: true });
  try {
    for (const target of targets) {
      for (const theme of ["light", "dark"]) {
        await (target === "web" ? web : phone)(browser, theme);
      }
    }
  } finally {
    await browser.close();
  }
  if (offMachine.length > 0) {
    throw new Error(`blocked requests off the machine:\n${offMachine.join("\n")}`);
  }
})().catch((error) => {
  console.error(error);
  process.exit(1);
});
