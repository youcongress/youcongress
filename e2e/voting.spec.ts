import { acceptVotingConsent, completeEmailSignup, expect, live, newVoter, signUp, test } from './support/fixtures';

test('guest voting opens authentication without recording a vote', async ({ page, seed }) => {
  await live(page, seed.statement.path);
  await page.locator('#cast-vote-for').click();
  await expect(page.getByRole('dialog', { name: 'Enable voting' })).toBeVisible();
  await expect(page.locator('#voting-consent-modal')).toContainText('No vote has been recorded');
  await page.reload();
  await expect(page.locator('#cast-vote-for')).not.toContainText('✓');
});

test('a guest signs up from a statement and returns to cast their first vote', async ({ page, seed }) => {
  const vote = page.locator('#cast-vote-for');
  await live(page, seed.statement.path);
  await vote.click();
  await page.getByRole('dialog', { name: 'Enable voting' })
    .getByRole('link', { name: 'Create an account', exact: true })
    .click();
  await expect(page).toHaveURL(url => url.pathname === '/sign_up');
  await completeEmailSignup(page);

  await expect(page).toHaveURL(url => url.pathname === '/account/voting');
  await expect(page.locator('#voting-consent-checkbox')).not.toBeChecked();
  await acceptVotingConsent(page, seed.statement.path);

  await expect(page.getByRole('button', { name: 'Clear direct vote', exact: true })).toHaveCount(0);
  await expect(vote).not.toContainText('✓');
  await vote.click();
  await expect(vote).toContainText('✓');
  await page.reload();
  await expect(vote).toContainText('✓');
});

test('voting requires consent even after signup', async ({ page, seed }) => {
  await signUp(page);
  await live(page, seed.statement.path);
  await page.locator('#cast-vote-for').click();
  await expect(page.locator('#voting-consent-checkbox')).not.toBeChecked();
  await expect(page.locator('#cast-vote-for')).not.toContainText('✓');
  await page.locator('#voting-consent-modal').getByRole('link', { name: 'Not now' }).click();
  await page.reload();
  await expect(page.locator('#cast-vote-for')).not.toContainText('✓');
});

test('casts, changes, abstains, and clears a persistent direct vote', async ({ page, seed }) => {
  await newVoter(page, seed.statement.path);
  for (const answer of ['for', 'against', 'abstain']) {
    await page.locator(`#cast-vote-${answer}`).click();
    await expect(page.locator(`#cast-vote-${answer}`)).toContainText('✓');
    await page.reload();
    await expect(page.locator(`#cast-vote-${answer}`)).toContainText('✓');
  }
  await page.getByRole('button', { name: 'Clear direct vote', exact: true }).click();
  await expect(page.getByRole('button', { name: 'Clear direct vote', exact: true })).toHaveCount(0);
  await page.reload();
  for (const answer of ['for', 'against', 'abstain']) {
    await expect(page.locator(`#cast-vote-${answer}`)).not.toContainText('✓');
  }
});

test('withdrawing consent deletes private votes and disables voting', async ({ page, seed }) => {
  await newVoter(page, seed.statement.path);
  await page.locator('#cast-vote-for').click();
  await expect(page.locator('#cast-vote-for')).toContainText('✓');
  await live(page, '/settings');
  await page.getByRole('button', { name: 'Withdraw and delete private voting data' }).click();
  await expect(page.locator('#voting-privacy-settings')).toContainText('Private voting is not enabled');
  await live(page, seed.statement.path);
  await expect(page.locator('#cast-vote-for')).not.toContainText('✓');
  await page.locator('#cast-vote-for').click();
  await expect(page.getByRole('dialog', { name: 'Enable voting' })).toBeVisible();
  await expect(page.locator('#voting-consent-checkbox')).not.toBeChecked();
});
