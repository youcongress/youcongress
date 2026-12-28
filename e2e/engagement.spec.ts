import { expect, live, newVoter, test } from './support/fixtures';

test('reading counts ten focused seconds once and skips sign-in', async ({ page }) => {
  const events: unknown[][] = [];
  await page.exposeFunction('plausible', (...args: unknown[]) => events.push(args));
  await page.clock.install({ time: new Date('2026-01-01T10:00:00Z') });
  await page.clock.pauseAt(new Date('2026-01-01T10:01:00Z'));
  await page.goto('/log_in');
  await page.clock.runFor(11_000);
  await page.goto('/dataset');
  await page.clock.runFor(4_000);
  await page.evaluate(() => {
    Object.defineProperty(document, 'visibilityState', { configurable: true, value: 'hidden' });
    document.dispatchEvent(new Event('visibilitychange'));
  });
  await page.clock.runFor(20_000);
  await page.evaluate(() => {
    Reflect.deleteProperty(document, 'visibilityState');
    document.dispatchEvent(new Event('visibilitychange'));
  });
  await page.clock.runFor(5_999);
  expect(events).toEqual([]);
  await page.clock.runFor(1);
  await expect.poll(() => events).toEqual([['Active 10s']]);
  await page.clock.runFor(12_000);
  await page.getByRole('link', { name: 'Download dataset.csv' }).click();
  await expect.poll(() => events).toEqual([['Active 10s'], ['Dataset download']]);
});

test('only completed participation sends fixed action names to Plausible', async ({ page, seed }) => {
  const actions: unknown[][] = [];
  await page.exposeFunction('plausible', (...args: unknown[]) => {
    if (args[0] !== 'Active 10s') actions.push(args);
  });
  await live(page, seed.statement.path);
  await page.locator('#cast-vote-for').click();
  await expect(page.getByRole('dialog', { name: 'Enable voting' })).toBeVisible();
  expect(actions).toEqual([]);

  await newVoter(page, '/council');
  await page.locator('#person-search').fill(seed.person.name);
  await page.locator(`#council-candidate-${seed.person.id}`).getByRole('button').click();
  await expect.poll(() => actions).toEqual([['Delegation saved']]);
  await page.locator(`#council-member-${seed.person.id}`).getByRole('button', { name: /Remove/ }).click();
  await expect(page.locator(`#council-member-${seed.person.id}`)).toHaveCount(0);

  await live(page, seed.statement.path);
  await page.locator('#cast-vote-against').click();
  await expect.poll(() => actions).toEqual([['Delegation saved'], ['Vote saved']]);
  await live(page, seed.reconsiderPath);
  await page.context().route('https://example.com/urban-trees', route => route.fulfill({ body: 'Article' }));
  const popup = page.waitForEvent('popup');
  await page.getByRole('link', { name: /Open the original/ }).click();
  await (await popup).close();
  await page.locator('input[name$="[before]"][value=against]').locator('..').click();
  await page.locator('input[name$="[after]"][value=for]').locator('..').click();
  await page.getByRole('button', { name: 'Save my response' }).click();
  await expect.poll(() => actions).toEqual([
    ['Delegation saved'], ['Vote saved'], ['Source opened'], ['Reconsider submitted'],
  ]);
});
