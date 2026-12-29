import { join } from 'node:path'
import { expect, openUserMenu, t, test } from './support/fixtures.ts'
import { Client, startBackend } from './support/instance.ts'
import { totpAt } from './support/totp.ts'

test.use({ as: null })

test('Erststart erklärt die Kontoanlage und führt zur eingerichteten Anwendung', async ({ page, state }) => {
  test.setTimeout(120_000)
  const instance = await startBackend(join(state.dir, 'erststart'), 0)
  try {
    // Vite liefert die Oberfläche. Die API-Aufrufe dieser Seite gehen an die noch leere Instanz.
    await page.route('**/api/**', async (route) => {
      const { pathname, search } = new URL(route.request().url())
      await route.fulfill({ response: await route.fetch({ url: `${instance.base}${pathname}${search}` }) })
    })

    await page.goto('/')
    const heading = page.getByRole('heading', { name: t('auth.setup.title'), exact: true })
    const notice = page.getByText(t('auth.setup.subtitle'), { exact: true })
    await expect(heading).toBeVisible()
    await expect(notice).toBeVisible()
    await expect(notice).toContainText('Lege das erste Administratorkonto an.')
    await expect(notice).toContainText(`${t('settings.title')} → ${t('settings.users.title')}`)
    await expect(page.getByLabel('Einrichtungscode', { exact: true })).toHaveCount(0)
    await expect(page.locator('form input:not([type=radio])')).toHaveCount(3)

    const username = 'erststart-admin'
    const password = 'Test-Erststart-1234'
    const usernameField = page.getByLabel(t('common.username'), { exact: true })
    const passwordField = page.getByLabel(t('common.password'), { exact: true })
    const repeatField = page.getByLabel(t('auth.setup.repeatPassword'), { exact: true })
    for (const field of [usernameField, passwordField, repeatField]) {
      await expect(field).toHaveAttribute('required', '')
    }
    await expect(page.locator('input[name=license-usage][value=PRIVATE]')).toHaveAttribute('required', '')
    await usernameField.fill(username)
    await passwordField.fill(password)
    await repeatField.fill(password)
    await page.getByText(t('license.usage.BUSINESS'), { exact: true }).click()
    const licenseCode = page.getByLabel(t('license.code'), { exact: true })
    await expect(licenseCode).toBeVisible()
    await page.getByText(t('license.usage.PRIVATE'), { exact: true }).click()
    await expect(licenseCode).toHaveCount(0)
    const submitted = page.waitForRequest((request) =>
      new URL(request.url()).pathname === '/api/auth/setup' && request.method() === 'POST',
    )
    await page.getByRole('button', { name: t('auth.setup.submit'), exact: true }).click()
    const setup = (await submitted).postDataJSON()
    expect(setup).toMatchObject({ username, password, usage: 'PRIVATE' })
    expect(setup).not.toHaveProperty('setupCode')

    await expect(page.getByRole('heading', { name: t('auth.twoFactorRequired.title') })).toBeVisible()
    await expect(notice).toHaveCount(0)
    await page.getByRole('button', { name: t('twoFactor.enable'), exact: true }).click()
    const secret = (await page.locator('code').innerText()).replace(/\s/g, '')
    await page.getByLabel(t('shell.passwordDialog.current'), { exact: true }).fill(password)
    const setupStep = Math.floor(Date.now() / 30_000)
    await page.getByLabel(t('twoFactor.confirmCode'), { exact: true }).fill(totpAt(secret, setupStep))
    await page.getByRole('button', { name: t('twoFactor.activate'), exact: true }).click()
    await page.getByRole('button', { name: t('twoFactor.done'), exact: true }).click()

    await expect(page).toHaveURL(/\/documents$/)
    await expect(notice).toHaveCount(0)
    await page.getByRole('link', { name: t('settings.title'), exact: true }).click()
    const settings = page.getByRole('navigation', { name: t('settings.title'), exact: true })
    await settings.getByRole('link', { name: t('settings.users.title') }).click()
    await expect(page.getByRole('button', { name: t('settings.users.add'), exact: true })).toBeVisible()

    await openUserMenu(page, username, t('shell.userMenu.logout'))
    await expect(page.getByRole('heading', { name: t('auth.login.title'), exact: true })).toBeVisible()
    await page.goto('/')
    await expect(page.getByRole('heading', { name: t('auth.login.title'), exact: true })).toBeVisible()
    await expect(heading).toHaveCount(0)
    await expect(notice).toHaveCount(0)

    await usernameField.fill(username)
    await passwordField.fill(password)
    await page.getByRole('button', { name: t('auth.login.submit'), exact: true }).click()
    await expect(page.getByRole('heading', { name: t('auth.twoFactor.title') })).toBeVisible()
    const loginStep = Math.max(setupStep + 1, Math.floor(Date.now() / 30_000))
    await page.getByLabel(t('auth.twoFactor.code'), { exact: true }).fill(totpAt(secret, loginStep))
    await page.getByRole('button', { name: t('auth.twoFactor.submit'), exact: true }).click()
    await expect(page).toHaveURL(/\/documents$/)
    await expect(page.getByRole('button', { name: t('shell.userMenu.label', { name: username }) })).toBeVisible()
  } finally {
    await instance.stop()
  }
})

test('Parallele Ersteinrichtungen legen genau ein Administratorkonto an', async ({ state }) => {
  test.setTimeout(120_000)
  const instance = await startBackend(join(state.dir, 'erststart-parallel'), 0)
  try {
    const password = 'Test-Erststart-1234'
    const attempts = [
      { client: new Client(instance.base), username: 'admin-verein', usage: 'CLUB' },
      { client: new Client(instance.base), username: 'admin-privat', usage: 'PRIVATE' },
    ]
    await Promise.all(attempts.map(async ({ client }) => {
      const { setupRequired } = await client.call<{ setupRequired: boolean }>('GET', '/api/auth/status')
      expect(setupRequired).toBe(true)
    }))

    const results = await Promise.all(attempts.map(async ({ client, username, usage }) => ({
      client, username, usage,
      response: await client.raw('POST', '/api/auth/setup', { username, password, usage }),
    })))
    expect(results.map(({ response }) => response.status).sort()).toEqual([200, 409])
    const winner = results.find(({ response }) => response.ok)!
    const loser = results.find(({ response }) => response.status === 409)!
    expect(await winner.response.json()).toMatchObject({ username: winner.username, role: 'ADMIN' })
    const loserStatus = await loser.client.call('GET', '/api/auth/status')
    expect(loserStatus).toMatchObject({ setupRequired: false, user: null })
    expect((await loser.client.raw('GET', '/api/documents')).status).toBe(401)
    expect((await winner.client.raw('GET', '/api/documents')).status).toBe(403)

    const { secret } = await winner.client.call<{ secret: string }>('POST', '/api/auth/two-factor/setup')
    await winner.client.call('POST', '/api/auth/two-factor/enable', {
      password, code: totpAt(secret, Math.floor(Date.now() / 30_000)),
    })
    const users = await winner.client.call('GET', '/api/users')
    expect(users).toEqual([expect.objectContaining({ username: winner.username, role: 'ADMIN' })])
    expect(await winner.client.call('GET', '/api/settings/license')).toMatchObject({ usage: winner.usage })
  } finally {
    await instance.stop()
  }
})
