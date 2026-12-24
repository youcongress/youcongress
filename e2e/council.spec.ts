import { test, expect, live, newVoter } from './support/fixtures';

test('Council onboarding saves people and reasons, delegates, and respects direct votes', async ({ page, seed }) => {
  await newVoter(page, '/council');
  await expect(page.locator('#council-onboarding')).toBeVisible();
  await page.locator('#person-search').fill(seed.person.name);
  await page.locator(`#council-candidate-${seed.person.id}`).getByRole('button').click();
  const member = page.locator(`#council-member-${seed.person.id}`);
  await expect(member).toContainText(seed.person.name);
  await member.getByRole('button', { name: '+ Add a reason' }).click();
  await page.locator(`#council-reason-${seed.person.id} [name=reason]`).fill('Carefully weighs the evidence');
  await member.getByRole('button', { name: 'Done', exact: true }).click();
  await expect(member).toContainText('Carefully weighs the evidence');
  await page.reload();
  await expect(page.locator('[data-phx-main]')).toHaveClass(/phx-connected/);
  await expect(member).toContainText('Carefully weighs the evidence');
  await page.locator('#finish-council-onboarding').click();
  await expect(page.locator('#council-onboarding')).toHaveCount(0);
  await page.reload();
  await expect(page.locator('[data-phx-main]')).toHaveClass(/phx-connected/);
  await expect(page.locator('#council-onboarding')).toHaveCount(0);

  await live(page, seed.statement.path);
  await expect(page.locator('#statement-vote-controls')).toContainText('via your Council');
  await expect(page.locator('#cast-vote-for')).toContainText('✓');
  await page.locator('#statement-council-toggle').click();
  await expect(page.locator('#statement-council-breakdown')).toBeVisible();
  await expect(page.locator('#statement-council')).toContainText(seed.person.name);
  await page.locator('#cast-vote-against').click();
  await expect(page.locator('#cast-vote-against')).toContainText('✓');
  await page.reload();
  await expect(page.locator('[data-phx-main]')).toHaveClass(/phx-connected/);
  await expect(page.locator('#cast-vote-against')).toContainText('✓');
  await page.getByRole('button', { name: 'Clear direct vote', exact: true }).click();
  await expect(page.locator('#cast-vote-for')).toContainText('✓');
  await expect(page.locator('#statement-vote-controls')).toContainText('via your Council');

  await live(page, '/council');
  const fallback = page.locator('[id^="topic-list-"]').filter({ hasText: 'All statements' });
  await fallback.getByRole('button', { name: 'Edit people' }).click();
  await member.getByRole('button', { name: `Remove ${seed.person.name}`, exact: true }).click();
  await expect(member).toHaveCount(0);
  await page.reload();
  await expect(page.locator('[data-phx-main]')).toHaveClass(/phx-connected/);
  await expect(member).toHaveCount(0);
  await live(page, seed.statement.path);
  await expect(page.locator('#cast-vote-for')).not.toContainText('✓');
});
