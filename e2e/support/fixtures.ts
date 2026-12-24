import { test as base, expect, type Page } from '@playwright/test';
import { createHash, randomUUID } from 'node:crypto';
import { readFile } from 'node:fs/promises';

export { expect };
export type Seed = {
  email: string;
  creatorEmail: string;
  adminEmail: string;
  password: string;
  statement: { id: number; title: string; path: string };
  privateVoteStatementPath: string;
  person: { id: number; name: string; path: string };
  reconsiderPath: string;
};

export const test = base.extend<{ seed: Seed }>({
  seed: async ({}, use) => {
    await use(JSON.parse(await readFile('tmp/playwright/fixtures.json', 'utf8')));
  },
});

export async function live(page: Page, path: string) {
  await page.goto(path);
  await expect(page.locator('[data-phx-main]')).toHaveClass(/phx-connected/);
}

export async function emailCode(email: string): Promise<string> {
  const key = createHash('sha256').update(email.toLowerCase()).digest('hex');
  const message = JSON.parse(await readFile(`tmp/playwright/mailbox/${key}.json`, 'utf8'));
  expect(message.text).not.toContain('/log_in/magic-link/');
  return message.text.match(/\b[0-9]{6}\b/)[0];
}

export async function emailLink(email: string, route = '/log_in/magic-link/') {
  const key = createHash('sha256').update(email.toLowerCase()).digest('hex');
  let link = '';
  await expect.poll(async () => {
    try {
      const message = JSON.parse(await readFile(`tmp/playwright/mailbox/${key}.json`, 'utf8'));
      link = (message.text.match(/https?:\/\/[^\s<>]+/g) ?? [])
        .find((url: string) => new URL(url).pathname.startsWith(route)) ?? '';
      return link;
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'ENOENT') return '';
      throw error;
    }
  }).not.toBe('');
  // Use only the delivered path so a misconfigured mail host cannot leave the test server.
  const url = new URL(link);
  return url.pathname + url.search;
}

export async function signUp(page: Page, returnTo = '/settings') {
  await page.goto('/sign_up?return_to=/explore');
  const account = await completeEmailSignup(page);
  await expect(page).toHaveURL('/explore');
  await live(page, returnTo);
  return account;
}

export async function completeEmailSignup(page: Page, { enableVoting = false } = {}) {
  const email = `e2e-${randomUUID()}@example.test`;
  await expect(page.locator('[data-phx-main]')).toHaveClass(/phx-connected/);
  await page.getByLabel('Name', { exact: true }).fill('Browser Test Member');
  await page.getByLabel('Email', { exact: true }).fill(email);
  await page.getByRole('button', { name: 'Email me a code' }).click();
  const code = page.getByLabel('6-digit code', { exact: true });
  await expect(code).toBeVisible();
  await code.fill(await emailCode(email));
  await page.getByRole('button', { name: 'Verify email' }).click();
  await confirmAge(page, enableVoting);
  return { email };
}

export async function confirmAge(page: Page, enableVoting: boolean) {
  await expect(page).toHaveURL(/\/account\/age/);
  const consent = page.locator('#voting-consent-checkbox');
  await expect(consent).not.toBeChecked();
  if (enableVoting) await consent.check();
  await page.getByRole('checkbox', { name: 'I am 18 or over.' }).check();
  await page.getByRole('button', { name: 'Continue', exact: true }).click();
}

export async function logIn(page: Page, seed: Seed, email = seed.email, returnTo = '/settings') {
  await live(page, `/log_in?return_to=${encodeURIComponent(returnTo)}`);
  const form = page.locator('#login_form');
  await form.getByLabel('Email', { exact: true }).fill(email);
  await form.getByLabel('Password', { exact: true }).fill(seed.password);
  await form.getByRole('button', { name: 'Log in' }).click();
  await expect(page).toHaveURL(returnTo);
}

export async function enableVoting(page: Page, returnTo: string) {
  await page.goto(`/account/voting?return_to=${encodeURIComponent(returnTo)}`);
  await acceptVotingConsent(page, returnTo);
}

export async function acceptVotingConsent(page: Page, returnTo: string) {
  await page.locator('#voting-consent-checkbox').check();
  await page.getByRole('button', { name: 'Enable voting', exact: true }).click();
  await expect(page).toHaveURL(returnTo);
  await expect(page.locator('[data-phx-main]')).toHaveClass(/phx-connected/);
}

export async function newVoter(page: Page, returnTo: string) {
  const account = await signUp(page);
  await enableVoting(page, returnTo);
  return account;
}
