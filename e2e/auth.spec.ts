import { test, expect, live, signUp, logIn, emailLink } from './support/fixtures';

test('signup confirms email, requires adulthood, and persists the session', async ({ page }) => {
  await signUp(page);
  await expect(page.locator('#profile-form').getByLabel('Name', { exact: true })).toHaveValue('Browser Test Member');
  await page.reload();
  await expect(page.getByRole('link', { name: 'Log out', exact: true })).toBeVisible();
  await expect(page.locator('#voting-privacy-settings')).toContainText('Enable voting');
});

test('password login rejects invalid credentials, then logs in and logs out', async ({ page, seed }) => {
  await live(page, '/log_in');
  const form = page.locator('#login_form');
  await form.getByLabel('Email', { exact: true }).fill(seed.email);
  await form.getByLabel('Password', { exact: true }).fill('incorrect-password');
  await form.getByRole('button', { name: 'Log in' }).click();
  await expect(page.getByText('Invalid email or password', { exact: true })).toBeVisible();
  await logIn(page, seed);
  await page.reload();
  await page.getByRole('link', { name: 'Log out', exact: true }).click();
  await page.goto('/settings');
  await expect(page).toHaveURL(/\/log_in/);
});

test('emailed login link returns to the requested page and cannot be reused', async ({ page }) => {
  const { email, link: signupLink } = await signUp(page);
  await page.getByRole('link', { name: 'Log out', exact: true }).click();
  await live(page, '/log_in?return_to=/settings');
  await page.locator('#magic_link_form').getByLabel('Email', { exact: true }).fill(email);
  await page.getByRole('button', { name: 'Email me a sign-in link' }).click();
  const link = await emailLink(email, '/log_in/magic-link/', signupLink);
  await page.goto(link);
  await page.getByRole('button', { name: 'Sign in', exact: true }).click();
  await expect(page).toHaveURL('/settings');
  await page.getByRole('link', { name: 'Log out', exact: true }).click();
  await page.goto(link);
  await page.getByRole('button', { name: 'Sign in', exact: true }).click();
  await expect(page).toHaveURL(/\/log_in/);
  await expect(page.getByText(/invalid or.*expired|expired or.*invalid/i)).toBeVisible();
});

test('protected pages require login', async ({ page }) => {
  await page.goto('/settings');
  await expect(page).toHaveURL(/\/log_in/);
  await expect(page.locator('#login_form')).toBeVisible();
  await page.goto('/reconsider/new');
  await expect(page).toHaveURL(/\/sign_up/);
});

test('password recovery delivers a link and the new password works', async ({ page, seed }) => {
  const { email } = await signUp(page);
  await page.getByRole('link', { name: 'Log out', exact: true }).click();
  await live(page, '/log_in');
  await page.getByRole('link', { name: 'Forgot your password?' }).click();
  await expect(page.locator('[data-phx-main]')).toHaveClass(/phx-connected/);
  await page.getByLabel('Email', { exact: true }).fill(email);
  await page.getByRole('button', { name: 'Send Reset Instructions' }).click();
  await expect(page).toHaveURL('/');
  await expect(page.getByText('If your email is in our system, you will receive instructions to reset your password shortly.')).toBeVisible();
  const link = await emailLink(email, '/reset_password/');
  await live(page, link);
  await page.getByLabel('New password', { exact: true }).fill(seed.password);
  await page.getByLabel('Confirm new password', { exact: true }).fill(seed.password);
  await page.getByRole('button', { name: 'Reset Password', exact: true }).click();
  await expect(page).toHaveURL('/log_in');
  await logIn(page, seed, email);
  await expect(page.getByRole('link', { name: 'Log out', exact: true })).toBeVisible();
});
