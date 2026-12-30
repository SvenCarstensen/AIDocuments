import { expect, t, test } from './support/fixtures.ts'

test('Kalender ist aus der Dokumentliste und der Wiedervorlage erreichbar', async ({ page }) => {
  for (const path of ['/documents', '/reminders']) {
    await page.goto(path)
    await page.getByRole('link', { name: t('calendar.title'), exact: true }).click()
    await expect(page.getByRole('heading', { name: t('calendar.title') })).toBeVisible()
    await expect(page.getByText(t('calendar.empty'))).toBeVisible()
  }
})

test('Schalttag filtern, Dokument öffnen und zum gewählten Tag zurückkehren', async ({ page, state }) => {
  const documentId = state.documents.contract
  const doc = { documentId, documentTitle: 'Stromvertrag' }
  const events = [
    { ...doc, date: '2028-02-01', time: '09:30', title: 'Vertrag unterschreiben', location: 'Büro' },
    { ...doc, date: '2028-02-29', time: '', title: 'Unterlagen einreichen', location: '' },
    { ...doc, date: '2028-02-29', time: '15:00', title: 'Zählerwechsel', location: 'Keller' },
  ]
  await page.route('**/api/calendar?*', (route) => {
    const month = new URL(route.request().url()).searchParams.get('month')
    return route.fulfill({ json: month === '2028-02' ? events : [] })
  })
  await page.goto('/calendar?month=2028-02')
  const leapDay = page.getByRole('button', { name: '29. Februar 2028', exact: true })
  await expect(page.getByText('Vertrag unterschreiben')).toBeVisible()
  await expect(page.getByText('09:30')).toBeVisible()
  await expect(page.getByText('Büro')).toBeVisible()
  await page.setViewportSize({ width: 360, height: 740 })
  await expect.poll(() => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true)
  await leapDay.click()
  await expect(page.getByText('Vertrag unterschreiben')).toBeHidden()
  await expect(page.getByText('Unterlagen einreichen')).toBeVisible()
  await page.getByRole('link', { name: /Zählerwechsel/ }).click()
  await expect(page).toHaveURL(new RegExp(`/documents/${documentId}$`))
  await page.goBack()
  await expect(leapDay).toHaveAttribute('aria-pressed', 'true')
  await page.getByRole('button', { name: t('calendar.month') }).click()
  await expect(page.getByText('Vertrag unterschreiben')).toBeVisible()
  await page.getByRole('button', { name: t('calendar.next') }).click()
  await expect(page).toHaveURL(/\/calendar\?month=2028-03$/)
  await expect(page.getByText(t('calendar.empty'))).toBeVisible()
  await page.getByRole('button', { name: t('calendar.previous') }).click()
  await expect(page.getByText('Unterlagen einreichen')).toBeVisible()
  await page.getByRole('button', { name: t('calendar.today') }).click()
  await expect(page.locator('button[aria-current="date"]')).toBeVisible()
})

const scanPath = '**/api/settings/ai/appointments'
const idle = { enabled: true, state: 'IDLE', total: 0, processed: 0, added: 0, failed: 0, skipped: 0 }

test('Nachprüfung erst nach Bestätigung starten und neue Termine automatisch anzeigen', async ({ page }) => {
  let starts = 0
  let complete = false
  const event = { documentId: 'a', documentTitle: 'Einladung', title: 'Vorbesprechung', time: '', date: '2028-02-24', location: '' }
  await page.route(scanPath, (route) => {
    if (route.request().method() === 'POST') {
      starts++
      return route.fulfill({ json: { ...idle, state: 'RUNNING', total: 1 } })
    }
    complete = starts > 0
    return route.fulfill({ json: complete ? { ...idle, state: 'COMPLETED', total: 1, processed: 1, added: 1 } : idle })
  })
  await page.route('**/api/calendar?*', (route) => route.fulfill({ json: complete ? [event] : [] }))
  await page.goto('/calendar?month=2028-02')
  const button = page.getByRole('button', { name: t('calendar.scan') })
  const dialog = page.getByRole('dialog')
  await button.click()
  await expect(dialog.getByText(t('calendar.scanHint'))).toBeVisible()
  await dialog.getByRole('button', { name: t('common.cancel') }).click()
  await expect(dialog).toBeHidden()
  expect(starts).toBe(0)
  await button.click()
  await dialog.getByRole('button', { name: t('calendar.scan') }).click()
  await expect(page.getByRole('progressbar')).toBeVisible()
  await expect(page.getByText(t('calendar.scanDone'))).toBeVisible()
  await expect(page.getByText('Vorbesprechung')).toBeVisible()
  expect(starts).toBe(1)
})

test.describe('Kalender ohne Administrationsrechte', () => {
  test.use({ as: 'reader' })

  test('keine Terminnachprüfung oder Statusabfrage', async ({ page }) => {
    let calls = 0
    await page.route(scanPath, (route) => {
      calls++
      return route.fulfill({ json: idle })
    })
    await page.goto('/calendar')
    await expect(page.getByText(t('calendar.empty'))).toBeVisible()
    await expect(page.getByRole('button', { name: t('calendar.scan') })).toHaveCount(0)
    expect(calls).toBe(0)
  })
})

test('Laufende Prüfung abbrechen und Ergebnis nach dem Neuladen anzeigen', async ({ page }) => {
  let state = 'RUNNING'
  await page.route(scanPath, (route) => {
    if (route.request().method() === 'DELETE') state = 'STOPPING'
    else if (state === 'STOPPING') state = 'CANCELLED'
    return route.fulfill({ json: { ...idle, total: 3, processed: 1, state } })
  })
  await page.goto('/calendar')
  await expect(page.getByRole('progressbar')).toBeVisible()
  await page.getByRole('button', { name: t('common.cancel') }).click()
  await expect(page.getByText(t('calendar.scanStopping'))).toBeVisible()
  await expect(page.getByText(t('calendar.scanStopped'))).toBeVisible()
  await page.reload()
  await expect(page.getByText(t('calendar.scanStopped'))).toBeVisible()
})
