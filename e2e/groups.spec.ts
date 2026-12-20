import { randomUUID } from 'node:crypto';
import { test, expect, live, logIn, newVoter } from './support/fixtures';

test('admin creates a group and linked reconsider; a voter joins and leaves', async ({ page, seed }) => {
  const slug = `group-${randomUUID().slice(0, 8)}`;
  const title = `Group reconsider ${slug}`;
  await logIn(page, seed, seed.adminEmail, '/groups/new');
  await page.getByLabel('Name', { exact: true }).fill(slug);
  await page.getByLabel('Slug', { exact: true }).fill(slug);
  await page.getByRole('button', { name: 'Create group', exact: true }).click();
  await expect(page).toHaveURL(`/groups/${slug}`);
  await live(page, '/reconsider/new');
  await page.getByLabel('Title (maximum 180 characters)', { exact: true }).fill(title);
  await page.getByLabel('Article or video URL').fill('https://example.com/group-article');
  await page.getByLabel('Group', { exact: true }).selectOption({ label: slug });
  await page.locator('#statement-search').fill('plant more trees');
  await page.locator(`#statement-result-${seed.statement.id}`).click();
  await page.getByRole('button', { name: 'Create Reconsider page' }).click();
  await expect(page).toHaveURL(/\/@e2eadmin\/r\//);
  const reconsiderPath = new URL(page.url()).pathname;
  const context = await page.context().browser()!.newContext({ baseURL: 'http://127.0.0.1:4003' });
  try {
    const voter = await context.newPage();
    await newVoter(voter, reconsiderPath);
    await expect(voter.locator('#reconsider-group-membership')).toHaveCount(0);
    await voter.locator(`input[name="response[answers][${seed.statement.id}][before]"][value=against]`).locator('..').click();
    await voter.locator(`input[name="response[answers][${seed.statement.id}][after]"][value=for]`).locator('..').click();
    await voter.getByRole('button', { name: 'Save my response' }).click();
    await voter.locator('#reconsider-group-membership').getByRole('button', { name: 'Join group' }).click();
    await voter.reload();
    await expect(voter.locator('#reconsider-group-membership')).toContainText('You are a member');
    await live(voter, `/groups/${slug}`);
    await voter.getByRole('button', { name: 'Leave group' }).click();
    await live(voter, reconsiderPath);
    await expect(voter.locator('#reconsider-group-membership').getByRole('button', { name: 'Join group' })).toBeVisible();
  } finally {
    await context.close();
  }
});
