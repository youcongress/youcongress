import { randomUUID } from 'node:crypto';
import { test, expect, live, logIn, newVoter, confirmAge, emailCode } from './support/fixtures';

async function verifyEmail(page: import('@playwright/test').Page) {
  const email = `e2e-${randomUUID()}@example.test`;
  await page.locator('#reconsider-email-form input[type=email]').fill(email);
  await page.getByRole('button', { name: 'Email me a code' }).click();
  const codeInput = page.locator('#reconsider-code');
  await expect(codeInput).toBeVisible();
  const code = await emailCode(email);
  const submit = page.getByRole('button', { name: 'Verify and continue' });
  await codeInput.fill(code === '000000' ? '111111' : '000000');
  await submit.click();
  await expect(page.getByText('Incorrect code. Try again.')).toBeVisible();
  await codeInput.fill(code);
  await submit.click();
}

test('legacy Spanish links preserve drafts and keep voting and signup in English', async ({ page, seed }) => {
  await live(page, seed.reconsiderPath);
  await page.locator('input[name$="[before]"][value=against]').locator('..').click();
  await live(page, seed.reconsiderPath + '?lang=es');
  await expect(page.locator('#reconsider-language')).toHaveCount(0);
  await expect(page.locator('#reconsider-page')).toHaveAttribute('lang', 'en');
  await expect(page.locator('input[name$="[before]"][value=against]')).toBeChecked();
  await page.locator('input[name$="[after]"][value=for]').locator('..').click();
  await expect(page.locator('#reconsider-results')).toBeVisible();
  await expect(page.locator('#reconsider-progress')).toBeVisible();
  await verifyEmail(page);
  await confirmAge(page, true);
  await expect(page).toHaveURL(seed.reconsiderPath);
  await expect(page.locator('#reconsider-results')).toContainText('Your votes have been counted.');
  await expect(page.locator(`#your-response-${seed.statement.id}`)).toContainText('Now: For');
});

test('only completed choices go to the guest endpoint and comments stay local', async ({ page, seed }) => {
  await live(page, seed.reconsiderPath);
  const notice = page.locator('#guest-privacy');
  await expect(notice).toContainText('Auto-counted when complete');
  await expect(notice).toHaveCSS('font-size', '12px');
  await expect(notice.getByRole('link')).toBeHidden();
  await notice.locator('summary').click();
  await expect(notice.getByRole('link')).toHaveAttribute('href', '/privacy-policy');
  await notice.locator('summary').click();
  const guestPosts: import('@playwright/test').Request[] = [];
  page.on('request', req => {
    if (req.url().endsWith('/reconsider/anonymous')) guestPosts.push(req);
  });
  const progress = page.locator('#reconsider-progress');
  await expect(progress).toBeHidden();
  const before = page.locator(`input[name="response[answers][${seed.statement.id}][before]"][value=against]`);
  await before.locator('..').click();
  await expect(progress).toContainText('0 of 1 answered');
  await expect(progress.getByRole('button')).toBeHidden();
  const comment = page.locator(`#reconsider-comment-${seed.statement.id}`);
  await expect(comment).toBeHidden();
  expect(guestPosts).toHaveLength(0);
  await page.locator(`input[name="response[answers][${seed.statement.id}][after]"][value=for]`).locator('..').click();
  await page.getByText('Explain why', { exact: true }).click();
  await comment.fill('My guest draft');
  await expect(page.locator('#reconsider-results')).toBeVisible();
  expect(guestPosts).toHaveLength(1);
  const headers = await guestPosts[0].allHeaders();
  expect(headers.cookie).toBeUndefined();
  expect(headers.referer).toBeUndefined();
  expect(guestPosts[0].postDataJSON().answers).toEqual({ [seed.statement.id]: { before: 'against', after: 'for' } });
  await page.reload();
  await expect(before).toBeChecked();
  await expect(comment).toBeVisible();
  await expect(comment).toHaveValue('My guest draft');
  await expect(progress).toContainText('1 of 1 answered');
  await expect(page.locator('#reconsider-results')).toBeVisible();
  await expect(page.getByRole('button', { name: 'Save my response' })).toHaveCount(0);

  await newVoter(page, seed.reconsiderPath);
  await expect(comment).toHaveValue('My guest draft');
  await expect(page.getByRole('button', { name: 'Save my response' })).toBeVisible();
  await expect(page.locator('#reconsider-results')).toHaveCount(0);
});

test('retry after a lost response reuses the same guest operation', async ({ page, seed }) => {
  await live(page, seed.reconsiderPath);
  const bodies: (string | null)[] = [];
  await page.route('**/reconsider/anonymous', async route => {
    bodies.push(route.request().postData());
    if (bodies.length === 1) {
      expect((await route.fetch()).ok()).toBeTruthy();
      await route.abort('failed');
    } else {
      await route.continue();
    }
  });
  await page.locator('input[name$="[before]"][value=against]').locator('..').click();
  await page.locator('input[name$="[after]"][value=for]').locator('..').click();
  await page.locator('[data-guest-retry]').click();
  await expect(page.locator('#reconsider-results')).toBeVisible();
  expect(bodies).toEqual([bodies[0], bodies[0]]);
  await expect(page.locator('[data-guest-remove]')).toBeVisible();
});

test('blocked storage keeps guest votes local and leaves sign-in available', async ({ page, seed }) => {
  await page.addInitScript(() => {
    const store = Storage.prototype.setItem;
    Storage.prototype.setItem = function(key, value) {
      if (key.startsWith('reconsider-receipt:')) throw new DOMException('Blocked', 'SecurityError');
      store.call(this, key, value);
    };
  });
  let posted = false;
  page.on('request', req => {
    if (req.url().endsWith('/reconsider/anonymous')) posted = true;
  });
  await live(page, seed.reconsiderPath);
  await page.locator('input[name$="[before]"][value=against]').locator('..').click();
  await page.locator('input[name$="[after]"][value=for]').locator('..').click();
  await expect(page.locator('[data-guest-error]')).toContainText('Enable browser storage');
  await page.locator('#reconsider-email-form input[type=email]').fill('guest@example.test');
  expect(posted).toBeFalsy();
});

test('anonymous answers survive reload, can be edited and removed, and stay in this browser', async ({ page, seed, browser }) => {
  await live(page, seed.reconsiderPath);
  const before = page.locator('input[name$="[before]"][value=against]');
  const after = page.locator('input[name$="[after]"][value=for]');
  const result = page.locator('#reconsider-results');
  await expect(page.locator('#reconsider-auth input[type=checkbox]')).toHaveCount(0);
  await before.locator('..').click();
  await expect(result).toHaveCount(0);
  await after.locator('..').click();
  await expect(result).toContainText('Community result');
  await expect(result).not.toContainText('batches');
  await expect(page.locator('#reconsider-auth')).toContainText('Your anonymous votes have been counted.');
  await live(page, seed.reconsiderPath);
  await expect(result).toBeVisible();
  await expect(before).toBeChecked();
  await expect(after).toBeChecked();
  const other = await browser.newPage();
  try {
    await live(other, seed.reconsiderPath);
    await expect(other.locator('#reconsider-form')).toBeVisible();
    await expect(other.locator('#reconsider-results')).toHaveCount(0);
  } finally {
    await other.close();
  }
  const saved = page.waitForResponse(r => r.url().endsWith('/reconsider/anonymous') && r.request().postDataJSON().action === 'save');
  await page.locator('input[name$="[after]"][value=abstain]').locator('..').click();
  expect((await saved).ok()).toBeTruthy();
  await expect(page.locator('[data-guest-remove]')).toBeVisible();
  await live(page, seed.reconsiderPath);
  await expect(result).toBeVisible();
  await expect(page.locator('input[name$="[after]"][value=abstain]')).toBeChecked();
  page.once('dialog', dialog => dialog.accept());
  await page.locator('[data-guest-remove]').click();
  await expect(result).toHaveCount(0);
  await live(page, seed.reconsiderPath);
  await expect(page.locator('#reconsider-form input[type=radio]:checked')).toHaveCount(0);
});

test('a guest Reconsider draft saves after email signup and voting consent', async ({ page, seed }) => {
  await live(page, seed.reconsiderPath);
  await expect(page.locator('#reconsider-delegates')).toHaveCount(0);
  const statement = page.locator(`#statement-${seed.statement.id}`);
  const comment = `My signup comment ${randomUUID()}`;
  await statement.locator('input[name$="[before]"][value=against]').locator('..').click();
  await statement.locator('input[name$="[after]"][value=for]').locator('..').click();
  await statement.getByText('Explain why', { exact: true }).click();
  await statement.getByRole('textbox', { name: 'Public comment (optional)' }).fill(comment);
  await verifyEmail(page);
  await confirmAge(page, true);
  await expect(page).toHaveURL(seed.reconsiderPath);
  await expect(page.locator('#reconsider-results')).toBeVisible();
  await expect(page.locator(`#your-response-${seed.statement.id}`)).toContainText('Now: For');
  await expect(page.locator('#delegation-results')).toHaveCount(0);
  await expect.poll(() => page.evaluate(() => Object.keys(localStorage).filter(k => k.startsWith('reconsider-receipt:')))).toEqual([]);
  await expect(page.locator('#reconsider-public-opinions li').filter({ hasText: comment })).toContainText('For');
  await expect(page.getByRole('button', { name: 'Save my response' })).toHaveCount(0);
});

test('an incomplete draft stays editable after signup and voting consent', async ({ page, seed }) => {
  await live(page, seed.reconsiderPath);
  const before = page.locator(`input[name="response[answers][${seed.statement.id}][before]"][value=against]`);
  await before.locator('..').click();
  await verifyEmail(page);
  await confirmAge(page, true);
  await expect(page).toHaveURL(seed.reconsiderPath);
  await expect(before).toBeChecked();
  await expect(page.getByRole('button', { name: 'Save my response' })).toBeVisible();
  await expect(page.locator('#reconsider-results')).toHaveCount(0);
});

test('Reconsider publishes an optional after-vote comment and deletes it with the response', async ({ page, seed }) => {
  await newVoter(page, seed.reconsiderPath);
  const statement = page.locator(`#statement-${seed.statement.id}`);
  const explainWhy = statement.getByText('Explain why', { exact: true });
  const textarea = statement.getByRole('textbox', { name: 'Public comment (optional)' });
  const comment = `My public opinion ${randomUUID()}`;
  await expect(explainWhy).toBeHidden();
  await statement.locator('input[name$="[before]"][value=against]').locator('..').click();
  await expect(explainWhy).toBeHidden();
  await statement.locator('input[name$="[after]"][value=for]').locator('..').click();
  await expect(explainWhy).toBeVisible();
  await expect(textarea).toBeHidden();
  await explainWhy.click();
  await expect(textarea).toBeVisible();
  await textarea.fill(comment);
  await page.getByRole('button', { name: 'Save my response' }).click();

  const response = page.locator(`#your-response-${seed.statement.id}`);
  const publicOpinion = page.locator('#reconsider-public-opinions li').filter({ hasText: comment });
  await expect(page.getByText('Your votes have been counted.')).toBeVisible();
  await expect(page.locator('#reconsider-progress')).toHaveCount(0);
  await expect(response).toContainText('Before: Against');
  await expect(response).toContainText('Now: For');
  await expect(publicOpinion).toContainText('For');
  await expect(page.getByRole('textbox', { name: 'Public comment (optional)' })).toHaveCount(0);

  await live(page, seed.statement.path);
  await expect(page.getByText(comment, { exact: true }).first()).toBeVisible();
  await live(page, seed.reconsiderPath);
  await expect(publicOpinion).toContainText('For');
  page.once('dialog', dialog => dialog.accept());
  await page.locator('#remove-reconsider-response').click();
  await expect(page.locator('#reconsider-form')).toBeVisible();
  await expect(response).toHaveCount(0);
  await expect(page.locator('#reconsider-form input[type=radio]:checked')).toHaveCount(0);
  await expect(page.getByText('Your response has been removed.')).toBeVisible();
  await live(page, seed.statement.path);
  await expect(page.getByText(comment, { exact: true })).toHaveCount(0);
});

test('creates a Reconsider page with a searchable statement', async ({ page, seed }) => {
  await logIn(page, seed, seed.creatorEmail, '/reconsider/new');
  await expect(page.locator('[data-phx-main]')).toHaveClass(/phx-connected/);
  // The generated URL used to end in a hyphen when cut at character 70.
  const title = `Browser Reconsider ${randomUUID().slice(0, 8)} how urban forests can improve air quality in cities`;
  await page.getByLabel('Title (maximum 90 characters)', { exact: true }).fill(title);
  await expect(page.locator('#title-count')).toHaveText(`${title.length} / 90`);
  const description = page.getByLabel('Short description (maximum 400 characters)');
  await description.fill('a'.repeat(401));
  await expect(page.locator('#description-count')).toHaveText('401 / 400');
  await expect(description).toHaveValue('a'.repeat(401));
  await page.getByLabel('Article or video URL').fill('https://example.com/urban-trees');
  await page.locator('#statement-search').fill('plant more trees');
  await page.locator(`#statement-result-${seed.statement.id}`).click();
  await expect(page.locator('#selected-statements')).toContainText(seed.statement.title);
  await page.getByRole('button', { name: 'Create Reconsider page' }).click();
  await expect(page.getByText('should be at most 400 character(s)')).toBeVisible();
  await expect(description).toHaveValue('a'.repeat(401));
  await description.fill('Consider the evidence.');
  await expect(page.locator('#description-count')).toHaveText('22 / 400');
  await page.getByRole('button', { name: 'Create Reconsider page' }).click();
  await expect(page).toHaveURL(/\/@e2ecreator\/r\//);
  await expect(page.getByRole('heading', { name: title, exact: true })).toBeVisible();
  await expect(page.getByText('Consider the evidence.', { exact: true })).toBeVisible();
  await expect(page.locator('#reconsider-share-banner')).toBeVisible();
  const url = page.url();
  const count = page.locator('#reconsider-participants');
  await expect(count).toHaveCount(0);
  await page.locator('#reconsider-see-results').click();
  await expect(count).toHaveText('0 participants');
  await page.locator('#reconsider-counts summary').click();
  const summary = page.locator('#reconsider-summary');
  const filters = page.locator('#reconsider-segments');
  await expect(summary).toHaveText('No responses yet.');
  await expect(filters.getByRole('button')).toHaveCount(4);
  // A separate browser session sees the actual public page, without creator controls.
  const guest = await page.context().browser()!.newContext();
  try {
    const visitor = await guest.newPage();
    await visitor.goto(url);
    await expect(visitor.getByRole('heading', { name: title, exact: true })).toBeVisible();
    await expect(visitor.locator('#suggested-delegates')).toHaveCount(0);
    await expect(visitor.locator('#reconsider-share-banner')).toHaveCount(0);
    await expect(visitor.locator('#reconsider-counts')).toHaveCount(0);
    await expect(visitor.locator('[data-phx-main]')).toHaveClass(/phx-connected/);
    const question = visitor.locator(`#statement-${seed.statement.id}`);
    await question.locator('input[name$="[before]"][value=against]').locator('..').click();
    await question.locator('input[name$="[after]"][value=for]').locator('..').click();
    await expect(count).toHaveText('1 participant');
    await expect(summary).toContainText('1 of 1 changed');
    await expect(filters.getByRole('button')).toHaveText([
      'All (1)', 'Anonymous (1)', 'Email verified (0)', 'Phone verified (0)'
    ]);
    await filters.getByRole('button', { name: 'Email verified (0)' }).click();
    await expect(summary).toHaveText('No responses yet.');
    await expect(page.locator('[id^=community-transitions-]')).toHaveCount(0);
    await expect(page.locator('#reconsider-counts dd').last()).toHaveText('1');
    await verifyEmail(visitor);
    await confirmAge(visitor, true);
    await expect(visitor.locator('#reconsider-results')).toBeVisible();
    await expect(count).toHaveText('1 participant');
    await expect(filters.getByRole('button', { name: 'Email verified (1)' })).toHaveAttribute('aria-pressed', 'true');
    await expect(summary).toContainText('100%');
    await expect(page.locator('[id^=community-transitions-]')).toContainText('1 response (100%)');
    await filters.getByRole('button', { name: 'All (1)' }).click();
    await expect(page.locator('#reconsider-counts dd')).toHaveText(['1', '1', '1', '1', '1', '1']);

    const browser = page.context().browser()!;
    const second = await browser.newPage();
    const third = await browser.newPage();
    try {
      for (const voter of [second, third]) {
        await live(voter, url);
        await expect(voter.locator('#reconsider-participants')).toHaveCount(0);
        await voter.locator('input[name$="[before]"][value=against]').locator('..').click();
        await voter.locator('input[name$="[after]"][value=for]').locator('..').click();
        await expect(voter.locator('#reconsider-results')).toBeVisible();
      }
      for (const viewer of [page, visitor, second, third]) {
        await expect(viewer.locator('#reconsider-participants')).toHaveText('3 participants');
        await expect(viewer.locator('#reconsider-results')).toContainText('100%');
        await expect(viewer.locator('#reconsider-segments')).toContainText('Anonymous (2)');
      }
      await third.locator('input[name$="[after]"][value=against]').locator('..').click();
      await expect(page.locator('#reconsider-results')).toContainText('67%');
      third.once('dialog', dialog => dialog.accept());
      await third.locator('[data-guest-remove]').click();
      await expect(count).toHaveText('2 participants');
      await expect(summary).toContainText('2 of 2 changed');
      await expect(visitor.locator('[id^=community-transitions-]')).toContainText('2 responses (100%)');
    } finally {
      await second.close();
      await third.close();
    }
  } finally {
    await guest.close();
  }
});

test('admin can cancel or confirm deleting results and guests can vote again', async ({ page, seed, browser }) => {
  await logIn(page, seed, seed.adminEmail, '/reconsider/new');
  await expect(page.locator('[data-phx-main]')).toHaveClass(/phx-connected/);
  await page.getByLabel('Title (maximum 90 characters)', { exact: true }).fill(`Reset results ${randomUUID()}`);
  await page.getByLabel('Article or video URL').fill('https://example.com/trees');
  await page.locator('#statement-search').fill('plant more trees');
  await page.locator(`#statement-result-${seed.statement.id}`).click();
  await page.getByRole('button', { name: 'Create Reconsider page' }).click();
  await expect(page).toHaveURL(/\/@e2eadmin\/r\//);
  const guest = await browser.newPage();
  try {
    await live(guest, page.url());
    await page.locator('#reconsider-see-results').click();
    const vote = async () => {
      await guest.locator('input[name$="[before]"][value=against]').locator('..').click();
      await guest.locator('input[name$="[after]"][value=for]').locator('..').click();
      await expect(guest.locator('#reconsider-participants')).toHaveText('1 participant');
    };
    await vote();
    const reset = page.getByRole('button', { name: 'Delete all results' });
    page.once('dialog', dialog => dialog.dismiss());
    await reset.click();
    await expect(page.locator('#reconsider-summary')).toContainText('1 of 1 changed');
    page.once('dialog', dialog => dialog.accept());
    await reset.click();
    await expect(page.locator('#reconsider-summary')).toHaveText('No responses yet.');
    await expect(reset).toHaveCount(0);
    await expect(guest.locator('#reconsider-results')).toHaveCount(0);
    await expect(guest.locator('#reconsider-form input:checked')).toHaveCount(0);
    await expect(guest.locator('#reconsider-participants')).toHaveCount(0);
    await vote();
    await guest.reload();
    await expect(guest.locator('#reconsider-participants')).toHaveText('1 participant');
  } finally {
    await guest.close();
  }
});
