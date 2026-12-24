import { readFile } from 'node:fs/promises';
import { randomUUID, createHash } from 'node:crypto';
import { test, expect, live, logIn, newVoter, confirmAge } from './support/fixtures';

async function verifyEmail(page: import('@playwright/test').Page, spanish = false) {
  const email = `e2e-${randomUUID()}@example.test`;
  await page.locator('#reconsider-email-form input[type=email]').fill(email);
  await page.getByRole('button', { name: spanish ? 'Enviarme un código' : 'Email me a code' }).click();
  const codeInput = page.locator('#reconsider-code');
  await expect(codeInput).toBeVisible();
  const key = createHash('sha256').update(email).digest('hex');
  const message = JSON.parse(await readFile(`tmp/playwright/mailbox/${key}.json`, 'utf8'));
  const code = message.text.match(/\b[0-9]{6}\b/)[0];
  const submit = page.getByRole('button', { name: spanish ? 'Verificar y continuar' : 'Verify and continue' });
  await codeInput.fill(code === '000000' ? '111111' : '000000');
  await submit.click();
  await expect(page.getByText(spanish ? 'Código incorrecto. Inténtalo de nuevo.' : 'Incorrect code. Try again.')).toBeVisible();
  await codeInput.fill(code);
  await submit.click();
}

test('Spanish voting preserves a draft through verification, age and consent', async ({ page, seed }) => {
  await live(page, seed.reconsiderPath);
  await page.locator('input[name$="[before]"][value=against]').locator('..').click();
  await page.locator('#reconsider-language').click();
  await expect(page.locator('[data-phx-main]')).toHaveClass(/phx-connected/);
  await expect(page.locator('#reconsider-page')).toHaveAttribute('lang', 'es');
  await expect(page.locator('input[name$="[before]"][value=against]')).toBeChecked();
  await page.locator('input[name$="[after]"][value=for]').locator('..').click();
  await page.evaluate(() => window.scrollTo(0, 0));
  const shortcut = page.getByRole('button', { name: 'Guardar mis votos' });
  await shortcut.click();
  await expect(page.locator('[data-go-save]')).toBeHidden();
  await expect(page.locator('#reconsider-progress')).toBeVisible();
  await verifyEmail(page, true);
  await expect(page.getByText('Antes de participar')).toBeVisible();
  await page.getByLabel('Tengo 18 años o más.').check();
  await page.getByLabel(/Doy mi consentimiento/).check();
  await page.getByRole('button', { name: 'Continuar', exact: true }).click();
  await expect(page).toHaveURL(seed.reconsiderPath + '?lang=es');
  await expect(page.locator('#reconsider-results')).toContainText('Tus votos ya cuentan.');
  await expect(page.locator(`#your-response-${seed.statement.id}`)).toContainText('Ahora: A favor');
});

test('guest drafts remain local and cannot submit a Reconsider response', async ({ page, seed }) => {
  await live(page, seed.reconsiderPath);
  const progress = page.locator('#reconsider-progress');
  await expect(progress).toBeHidden();
  const before = page.locator(`input[name="response[answers][${seed.statement.id}][before]"][value=against]`);
  await before.locator('..').click();
  await expect(progress).toContainText('0 of 1 answered');
  await expect(progress.getByRole('button')).toBeHidden();
  const comment = page.locator(`#reconsider-comment-${seed.statement.id}`);
  await expect(comment).toBeHidden();
  await page.locator(`input[name="response[answers][${seed.statement.id}][after]"][value=for]`).locator('..').click();
  await page.getByText('Explain why', { exact: true }).click();
  await comment.fill('My guest draft');
  await page.reload();
  await expect(before).toBeChecked();
  await expect(comment).toBeVisible();
  await expect(comment).toHaveValue('My guest draft');
  await expect(progress).toContainText('1 of 1 answered');
  await page.evaluate(() => window.scrollTo(0, 0));
  await progress.getByRole('button').click();
  await expect(progress.locator('[data-go-save]')).toBeHidden();
  await expect(page.locator('#reconsider-save')).toBeFocused();
  await expect(page.getByRole('heading', { name: 'Your votes are ready!' })).toBeVisible();
  await expect(page.getByRole('button', { name: 'Save my response' })).toHaveCount(0);
  await expect(page.locator('#reconsider-results')).toHaveCount(0);

  await newVoter(page, seed.reconsiderPath);
  await expect(comment).toHaveValue('My guest draft');
  await expect(page.getByRole('button', { name: 'Save my response' })).toBeVisible();
  await expect(page.locator('#reconsider-results')).toHaveCount(0);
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
    await verifyEmail(visitor);
    await confirmAge(visitor, true);
    await expect(visitor.locator('#reconsider-results')).toBeVisible();
    await live(page, url);
    await page.locator('#reconsider-counts summary').click();
    await expect(page.locator('#reconsider-counts dd')).toHaveText(['1', '1', '1', '1', '1', '1']);
  } finally {
    await guest.close();
  }
});
