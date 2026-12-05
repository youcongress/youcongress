import { randomUUID } from 'node:crypto';
import { test, expect, live, signUp } from './support/fixtures';

test('search finds a statement and opens its voting page', async ({ page, seed }) => {
  await live(page, '/explore');
  await page.getByPlaceholder('Search quotes, claims, people, topics...').fill('plant more trees');
  await page.getByRole('link', { name: /Policies & claims/ }).click();
  await page.locator('#search-results').getByRole('link', { name: seed.statement.title }).click();
  await expect(page).toHaveURL(seed.statement.path);
  await expect(page.getByRole('heading', { name: seed.statement.title, exact: true })).toBeVisible();
  await expect(page.locator('#cast-vote-for')).toBeVisible();
});

test('profile edits and a new username persist and appear on the public profile', async ({ page }) => {
  await signUp(page);
  const username = `e2e${randomUUID().replaceAll('-', '').slice(0, 10)}`;
  const profile = page.locator('#profile-form');
  await profile.getByLabel('Name', { exact: true }).fill('Updated Browser Member');
  await profile.getByLabel('One-line bio').fill('Interested in evidence and better policy');
  await profile.getByRole('button', { name: 'Save', exact: true }).click();
  await expect(page.getByText('Settings updated successfully', { exact: false })).toBeVisible();
  await page.locator('#username-form').getByLabel('YouCongress username').fill(username);
  await page.locator('#username-form').getByRole('button', { name: 'Save', exact: true }).click();
  await expect(page.getByRole('link', { name: 'Profile', exact: true })).toHaveAttribute('href', `/@${username}`);
  await page.reload();
  await expect(profile.getByLabel('Name', { exact: true })).toHaveValue('Updated Browser Member');
  await expect(page.getByLabel('YouCongress username')).toHaveValue(username);
  await live(page, `/@${username}`);
  await expect(page.getByRole('heading', { level: 1 })).toContainText('Updated Browser Member');
  await expect(page.getByText('Interested in evidence and better policy', { exact: true })).toBeVisible();
});

test('a private people list can be created, edited, and published', async ({ page, seed }) => {
  await signUp(page);
  await live(page, '/lists/new');
  const name = `Browser thinkers ${randomUUID().slice(0, 8)}`;
  await page.getByLabel('List name').fill(name);
  await page.locator('#list-person-search').fill(seed.person.name);
  await page.getByRole('button', { name: `Add ${seed.person.name} to your list` }).click();
  await page.getByRole('button', { name: 'Create list →' }).click();
  await expect(page.getByRole('heading', { name, exact: true })).toBeVisible();
  await expect(page.getByText('Private list · Only you', { exact: true })).toBeVisible();
  const privateURL = page.url();
  const guest = await page.context().browser()!.newContext();
  try {
    const visitor = await guest.newPage();
    await visitor.goto(privateURL);
    await expect(visitor.getByText('This list is not available.', { exact: true })).toBeVisible();
    await expect(visitor.getByRole('heading', { name, exact: true })).toHaveCount(0);
    await page.getByRole('link', { name: /Edit list/ }).click();
    await page.getByLabel('Who can see this list?').selectOption('true');
    await expect(page.locator('#list-autosave-status')).toContainText('All changes saved');
    await page.getByRole('link', { name: 'View list →' }).click();
    await expect(page.getByText('Public people list', { exact: true })).toBeVisible();
    await visitor.goto(page.url());
    await expect(visitor.getByRole('heading', { name, exact: true })).toBeVisible();
    await expect(visitor.getByRole('link', { name: seed.person.name, exact: true })).toBeVisible();
  } finally {
    await guest.close();
  }
});
