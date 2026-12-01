// PNEU UI check on the integrated release image (NEXUS #25, 2026-12-01): a real browser (Playwright
// Chromium) drives the admin panel, the sale screen and the workshop board of a running container.
// Synthetic users and data only. Credentials come from the environment and are never printed.
const { chromium } = require('playwright');
const base = process.env.UI_BASE;
const users = {
  owner: { email: process.env.UI_OWNER_EMAIL, password: process.env.UI_OWNER_PASSWORD },
  manager: { email: 'manager.ui@example.test', password: process.env.UI_USER_PASSWORD },
  seller: { email: 'seller.ui@example.test', password: process.env.UI_USER_PASSWORD },
};
const checks = [];
const check = (name, ok, detail = '') => { checks.push({ check: name, pass: !!ok, detail: String(detail).slice(0, 300) }); console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${detail ? '  (' + String(detail).slice(0, 160) + ')' : ''}`); };
// [wire:model.live.debounce.300ms="x"]: the colon and the dots of the attribute name must be escaped.
const W = (attr, value, op = '=') => `[wire\\:${attr.replace(/\./g, '\\.')}${op}"${value}"]`;
const quiet = (p) => p.problems.filter((x) => !/favicon/.test(x));

async function session(browser, who) {
  const ctx = await browser.newContext({ locale: 'fr-FR', viewport: { width: 1280, height: 900 } });
  const page = await ctx.newPage();
  const problems = [];
  page.on('console', (m) => { if (m.type() === 'error') problems.push('console: ' + m.text()); });
  page.on('pageerror', (e) => problems.push('pageerror: ' + e.message));
  page.on('response', (r) => { if (r.url().startsWith(base) && r.status() >= 400) problems.push(`HTTP ${r.status()} ${new URL(r.url()).pathname}`); });
  await page.goto(base + '/admin/login');
  await page.locator('input[type="email"]').fill(users[who].email);
  await page.locator('input[type="password"]').fill(users[who].password);
  await page.locator('button[type="submit"]').first().click();
  await page.waitForURL((u) => !u.pathname.endsWith('/login'), { timeout: 20000 });
  return { ctx, page, problems };
}

(async () => {
  const browser = await chromium.launch();
  try {
    // Owner without two-factor authentication: sent to the profile page before anything else (§19, D-47).
    const o = await session(browser, 'owner');
    await o.page.goto(base + '/admin/products');
    check('owner without 2FA is sent to the profile page, even when opening another page (D-47)', new URL(o.page.url()).pathname === '/admin/profile', new URL(o.page.url()).pathname);
    check('Livewire and Alpine are running (owner profile page)', await o.page.evaluate(() => typeof window.Livewire !== 'undefined' && typeof window.Alpine !== 'undefined'));
    check('owner pages: no console error, page error or failed same-origin request', quiet(o).length === 0, quiet(o).join(' | '));
    await o.ctx.close();

    // Filament tables and forms (site manager at M01).
    const m = await session(browser, 'manager');
    const products = await m.page.goto(base + '/admin/products');
    check('admin: products table renders the seeded product', products.status() === 200 && await m.page.getByText('TEST Pneu UIRC 195/65 R15').first().isVisible(), `${products.status()} ${new URL(m.page.url()).pathname}`);
    await m.page.locator('.fi-ta-search-field input').first().fill('UIRC 195');
    await m.page.waitForTimeout(1500);
    check('admin: products table search (Livewire round trip) keeps the tyre and drops the service', await m.page.getByText('TEST Pneu UIRC 195/65 R15').first().isVisible() && !(await m.page.getByText('TEST Montage UIRC').first().isVisible().catch(() => false)));
    // The single top-bar search (§5): a customer by name. Errors here are counted separately below.
    const before = m.problems.length;
    await m.page.locator('.fi-global-search-field input').first().fill('UIRC');
    const found = await m.page.locator('.fi-global-search-result').getByText('TEST Client UIRC').first().waitFor({ timeout: 8000 }).then(() => true).catch(() => false);
    check('admin: top-bar global search finds the synthetic customer by name', found && m.problems.length === before, m.problems.slice(before).join(' | '));
    m.problems.splice(before);   // reported by the check above
    const create = await m.page.goto(base + '/admin/customers/create');
    check('admin: customer creation form renders', create.status() === 200 && await m.page.locator('[wire\\:model="data.name"]').first().isVisible(), `${create.status()} ${new URL(m.page.url()).pathname}`);
    check('admin pages: no console error, page error or failed same-origin request', quiet(m).length === 0, quiet(m).join(' | '));
    await m.ctx.close();

    // Sales screen (seller at M01): customer, goods + service lines, technician, cash, confirm.
    const s = await session(browser, 'seller');
    const sale = await s.page.goto(base + '/admin/vente');
    check('sale screen opens for the seller', sale.status() === 200, sale.status());
    await s.page.locator(W('model.live.debounce.300ms', 'customerSearch')).fill('0600000123');
    await s.page.locator(W('click', 'selectCustomer(', '^=')).first().click({ timeout: 15000 });
    await s.page.waitForTimeout(500);
    check('sale screen: customer found by phone and selected (Livewire round trip)', await s.page.getByText('TEST Client UIRC').first().isVisible());
    // Exact product ids: services also appear as quick buttons with the same addProduct( action.
    for (const [term, id] of [['UIRC 195', process.env.UI_TYRE_ID], ['Montage UIRC', process.env.UI_SERVICE_ID]]) {
      await s.page.locator(W('model.live.debounce.300ms', 'search')).fill(term);
      await s.page.locator(W('click', `addProduct(${id})`)).first().click({ timeout: 15000 });
      await s.page.locator(W('click', 'removeLine(', '^=')).nth(id === process.env.UI_TYRE_ID ? 0 : 1).waitFor({ timeout: 15000 });
    }
    check('sale screen: two lines in the cart (goods + service)', await s.page.locator(W('click', 'removeLine(', '^=')).count() === 2, await s.page.locator(W('click', 'removeLine(', '^=')).count());
    await s.page.locator(W('click', 'toggleTechnician(', '^=')).first().click({ timeout: 15000 });
    await s.page.waitForTimeout(400);
    await s.page.locator(W('click', 'payAllCash')).click();
    await s.page.waitForTimeout(400);
    await s.page.locator(W('click', 'confirm')).click();
    await s.page.locator(W('click', 'newSale')).first().waitFor({ timeout: 20000 }).catch(() => {});
    check('sale screen: confirmation reached (new-sale button shown)', await s.page.locator(W('click', 'newSale')).first().isVisible());

    // Workshop board (the technician screen, run by the seller): start the work order, save a note.
    const ws = await s.page.goto(base + '/admin/workshop');
    check('workshop board opens for the seller', ws.status() === 200, ws.status());
    await s.page.locator(W('click', "'in_progress')", '*=')).first().click({ timeout: 15000 });
    await s.page.waitForTimeout(800);
    await s.page.locator('details summary').first().click();   // the notes sit in a collapsed <details>
    await s.page.locator('[wire\\:model$=".notes"]').first().fill('TEST note UI');
    await s.page.locator(W('click', 'saveNote(', '^=')).first().click();
    await s.page.waitForTimeout(800);
    check('sales and workshop pages: no console error, page error or failed same-origin request', quiet(s).length === 0, quiet(s).join(' | '));
    await s.ctx.close();
  } catch (e) {
    check('browser run completed', false, e.message.split('\n')[0]);
  } finally {
    await browser.close();
    require('fs').writeFileSync(process.env.UI_OUT, JSON.stringify(checks));
  }
})();
