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

test('withdrawing consent deletes private votes, Reconsider responses, and Council delegations', async ({ page, seed }) => {
  const { email } = await newVoter(page, '/council');
  const member = page.locator(`#council-member-${seed.person.id}`);
  await page.locator('#person-search').fill(seed.person.name);
  await page.locator(`#council-candidate-${seed.person.id}`).getByRole('button').click();
  await expect(member).toContainText(seed.person.name);
  await page.locator('#finish-council-onboarding').click();
  await expect(page.locator('#council-onboarding')).toHaveCount(0);
  await live(page, seed.statement.path);
  await expect(page.locator('#statement-vote-controls')).toContainText('via your Council');

  await live(page, seed.privateVoteStatementPath);
  const vote = page.locator('#cast-vote-for');
  await vote.click();
  await expect(vote).toContainText('✓');

  await live(page, seed.reconsiderPath);
  await page.locator(`input[name="response[answers][${seed.statement.id}][before]"][value=against]`).locator('..').click();
  await page.locator(`input[name="response[answers][${seed.statement.id}][after]"][value=for]`).locator('..').click();
  await page.getByRole('button', { name: 'Save my response' }).click();
  const response = page.locator(`#your-response-${seed.statement.id}`);
  await expect(response).toContainText('Before: Against');
  await expect(response).toContainText('Now: For');

  await live(page, '/settings');
  await page.getByRole('button', { name: 'Withdraw and delete private voting data' }).click();
  await expect(page.locator('#voting-privacy-settings')).toContainText('Private voting is not enabled');

  const accountExport = await page.request.get('/settings/account-data.json');
  await expect(accountExport).toBeOK();
  expect(await accountExport.json()).toMatchObject({
    account: { email, voting_consented_at: null },
    votes: [],
    reconsider_responses: [],
    council_assignments: [],
    people_list_members: [],
  });

  await live(page, seed.privateVoteStatementPath);
  await expect(vote).not.toContainText('✓');
  await vote.click();
  await expect(page.getByRole('dialog', { name: 'Enable voting' })).toBeVisible();
  await expect(page.locator('#voting-consent-checkbox')).not.toBeChecked();

  await live(page, seed.reconsiderPath);
  await expect(response).toHaveCount(0);
  await expect(page.getByRole('link', { name: 'Continue to save my response' })).toBeVisible();

  await page.goto('/council');
  await expect(page).toHaveURL(url => url.pathname === '/account/voting');
  await expect(page.locator('#voting-consent-checkbox')).not.toBeChecked();
  await acceptVotingConsent(page, '/council');
  await expect(page.locator('#council-onboarding')).toBeVisible();
  await expect(member).toHaveCount(0);

  await live(page, seed.statement.path);
  await expect(page.locator('#statement-vote-controls')).not.toContainText('via your Council');
  await expect(vote).not.toContainText('✓');
});
