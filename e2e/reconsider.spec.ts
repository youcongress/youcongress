import { randomUUID } from 'node:crypto';
import { test, expect, live, logIn, newVoter } from './support/fixtures';

test('guest drafts remain local and cannot submit a Reconsider response', async ({ page, seed }) => {
  await live(page, seed.reconsiderPath);
  const before = page.locator(`input[name="response[answers][${seed.statement.id}][before]"][value=against]`);
  await before.locator('..').click();
  await page.reload();
  await expect(before).toBeChecked();
  await expect(page.locator('#reconsider-auth')).toContainText('Sign in to record your response');
  await expect(page.getByRole('button', { name: 'Save my response' })).toHaveCount(0);
  await expect(page.locator('#reconsider-results')).toHaveCount(0);
});

test('guests can search for delegates before signing in', async ({ page, seed }) => {
  await live(page, seed.reconsiderPath);
  const search = page.getByRole('combobox', { name: 'Search anyone on YouCongress' });
  await search.pressSequentially('E2E Member');
  await expect(page.getByRole('option', { name: /E2E Member/ })).toBeVisible();
  const consent = page.getByRole('dialog', { name: 'Enable voting' });
  await expect(consent).toHaveCount(0);

  await search.press('Enter');
  await expect(consent.getByRole('link', { name: 'Log in with email' })).toBeVisible();
  await expect(page.locator('#selected-extra-delegates')).toHaveCount(0);
});

test('Reconsider saves before/after answers, shows results, and removes the response', async ({ page, seed }) => {
  await newVoter(page, seed.reconsiderPath);
  await page.locator(`input[name="response[answers][${seed.statement.id}][before]"][value=against]`).locator('..').click();
  await page.locator(`input[name="response[answers][${seed.statement.id}][after]"][value=for]`).locator('..').click();
  await page.getByRole('button', { name: 'Save my response' }).click();
  const response = page.locator(`#your-response-${seed.statement.id}`);
  await expect(response).toContainText('Before: Against');
  await expect(response).toContainText('Now: For');
  await page.reload();
  await expect(response).toContainText('Before: Against');
  await expect(response).toContainText('Now: For');
  const comment = `My public opinion ${randomUUID()}`;
  const form = page.locator(`#publish-opinion-${seed.statement.id}`);
  await expect(form).toContainText('Your before-vote stays private');
  await form.getByRole('textbox').fill(comment);
  await form.getByRole('button', { name: 'Publish comment' }).click();
  const publicOpinion = page.locator('#reconsider-public-opinions li').filter({ hasText: comment });
  await expect(publicOpinion).toContainText('For');
  await expect(form.getByRole('button', { name: 'Update public opinion' })).toBeVisible();
  page.once('dialog', dialog => dialog.accept());
  await form.getByRole('button', { name: 'Delete public opinion' }).click();
  await expect(form.getByRole('status')).toContainText('Your after-vote is private.');
  await expect(form.getByRole('textbox')).toHaveValue('');
  await expect(publicOpinion).toHaveCount(0);
  await expect(response).toContainText('Now: For');
  await form.getByRole('textbox').fill(comment);
  await form.getByRole('button', { name: 'Publish comment' }).click();
  await expect(publicOpinion).toContainText('For');
  page.once('dialog', dialog => dialog.accept());
  await page.locator('#remove-reconsider-response').click();
  await expect(page.locator('#reconsider-form')).toBeVisible();
  await page.reload();
  await expect(response).toHaveCount(0);
  await expect(page.locator('#reconsider-form input[type=radio]:checked')).toHaveCount(0);
  await live(page, seed.statement.path);
  await expect(page.getByText(comment, { exact: true }).first()).toBeVisible();
});

test('creates a Reconsider page with a searchable statement and suggested delegate', async ({ page, seed }) => {
  await logIn(page, seed, seed.creatorEmail, '/reconsider/new');
  await expect(page.locator('[data-phx-main]')).toHaveClass(/phx-connected/);
  const title = `Browser Reconsider ${randomUUID().slice(0, 8)}`;
  await page.getByLabel('Title', { exact: true }).fill(title);
  await page.getByLabel('Article or video URL').fill('https://example.com/urban-trees');
  await page.locator('#statement-search').fill('plant more trees');
  await page.locator(`#statement-result-${seed.statement.id}`).click();
  await expect(page.locator('#selected-statements')).toContainText(seed.statement.title);
  await page.locator('#delegate-search').fill(seed.person.name);
  await page.locator(`#delegate-result-${seed.person.id}`).click();
  await page.getByRole('button', { name: 'Create Reconsider page' }).click();
  await expect(page).toHaveURL(/\/@e2ecreator\/r\//);
  await expect(page.getByRole('heading', { name: title, exact: true })).toBeVisible();
  await expect(page.locator('#reconsider-share-banner')).toBeVisible();
  const url = page.url();
  // A separate browser session sees the actual public page, without creator controls.
  const guest = await page.context().browser()!.newContext();
  try {
    const visitor = await guest.newPage();
    await visitor.goto(url);
    await expect(visitor.getByRole('heading', { name: title, exact: true })).toBeVisible();
    await expect(visitor.locator('#suggested-delegates')).toContainText(seed.person.name);
    await expect(visitor.locator('#reconsider-share-banner')).toHaveCount(0);
  } finally {
    await guest.close();
  }
});
