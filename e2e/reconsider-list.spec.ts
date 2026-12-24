import { randomUUID } from 'node:crypto';
import { test, expect, live, logIn, newVoter } from './support/fixtures';

test('participating does not add a page to the creator list', async ({ page, seed }) => {
  await newVoter(page, seed.reconsiderPath);
  await page.locator(`input[name="response[answers][${seed.statement.id}][before]"][value=against]`).locator('..').click();
  await page.locator(`input[name="response[answers][${seed.statement.id}][after]"][value=for]`).locator('..').click();
  await page.getByRole('button', { name: 'Save my response' }).click();
  await expect(page.locator('#reconsider-results')).toBeVisible();
  await live(page, '/reconsider/list');
  await expect(page.getByRole('heading', { name: 'My reconsider pages', exact: true })).toBeVisible();
  await expect(page.locator('#reconsider-list-empty')).toBeVisible();
});

test('creator sees their page; admin adds, changes and removes its group', async ({ page, seed }) => {
  const key = randomUUID().slice(0, 8);
  const title = `List management ${key}`;
  await logIn(page, seed, seed.creatorEmail, '/reconsider/new');
  await expect(page.locator('[data-phx-main]')).toHaveClass(/phx-connected/);
  await page.getByLabel('Title (maximum 90 characters)', { exact: true }).fill(title);
  await page.getByLabel('Article or video URL').fill('https://example.com/list-article');
  await page.locator('#statement-search').fill('plant more trees');
  await page.locator(`#statement-result-${seed.statement.id}`).click();
  await expect(page.locator('#selected-statements')).toContainText(seed.statement.title);
  await page.getByRole('button', { name: 'Create Reconsider page' }).click();
  await expect(page).toHaveURL(/\/@e2ecreator\/r\//);
  const reconsiderPath = new URL(page.url()).pathname;
  await live(page, '/reconsider/list');
  await expect(page.getByRole('link', { name: title, exact: true })).toHaveAttribute('href', reconsiderPath);
  await expect(page.locator('#reconsider-list select')).toHaveCount(0);

  const context = await page.context().browser()!.newContext({ baseURL: 'http://127.0.0.1:4003' });
  try {
    const admin = await context.newPage();
    await logIn(admin, seed, seed.adminEmail, '/groups/new');
    for (const suffix of ['first', 'second']) {
      await live(admin, '/groups/new');
      await admin.getByLabel('Name', { exact: true }).fill(`${key}-${suffix}`);
      await admin.getByLabel('Slug', { exact: true }).fill(`${key}-${suffix}`);
      await admin.getByRole('button', { name: 'Create group', exact: true }).click();
      await expect(admin).toHaveURL(`/groups/${key}-${suffix}`);
    }
    await live(admin, '/reconsider/list');
    await expect(admin.getByRole('heading', { name: 'All reconsider pages', exact: true })).toBeVisible();
    const row = admin.locator('article').filter({ has: admin.getByRole('link', { name: title, exact: true }) });
    for (const suffix of ['first', 'second']) {
      await row.getByLabel('Group', { exact: true }).selectOption({ label: `${key}-${suffix}` });
      await row.getByRole('button', { name: 'Save', exact: true }).click();
      await expect(row.getByRole('link', { name: `${key}-${suffix}`, exact: true })).toBeVisible();
      await page.reload();
      const creatorRow = page.locator('article').filter({ has: page.getByRole('link', { name: title, exact: true }) });
      await expect(creatorRow.getByRole('link', { name: `${key}-${suffix}`, exact: true })).toBeVisible();
    }
    await row.getByLabel('Group', { exact: true }).selectOption({ label: 'No group' });
    await row.getByRole('button', { name: 'Save', exact: true }).click();
    await expect(row.locator('p').filter({ hasText: 'Group:' })).toHaveText('Group: No group');
    await admin.reload();
    await expect(row.getByLabel('Group', { exact: true })).toHaveValue('');
  } finally {
    await context.close();
  }
});
