// Run against a disposable server with Node and Playwright.
import assert from 'node:assert/strict'
import { chromium } from 'playwright'

const browser = await chromium.launch()
try {
  const page = await browser.newPage({ viewport: { width: 375, height: 812 } })
  const errors = []
  page.on('pageerror', error => errors.push(error))
  const url = 'http://127.0.0.1:8765'
  const token = process.env.PERSONOS_TOKEN
  async function post(path, data) {
    const res = await page.request.post(url + path, { headers: { Authorization: 'Bearer ' + token }, data })
    assert.ok(res.ok(), await res.text())
  }
  for (let i = 0; i < 5; i++) {
    await post('/goals', { id: String(i), title: 'Example ' + i, target: 100, unit: '%' })
  }
  await post('/events', { title: 'Reading', goal_id: '0', kind: 'measurement', value: 42 })
  await post('/voice/state', { state: 'speaking' })
  await page.goto(url)
  await page.fill('input', token)
  await page.click('button')
  await page.waitForSelector('.row', { timeout: 5000 })
  assert.equal(await page.locator('.row').count(), 5)
  assert.equal(await page.locator('.fill').first().evaluate(el => el.style.width), '42%')
  assert.equal(await page.locator('canvas').getAttribute('aria-label'), 'Voice speaking')
  for (const [width, height] of [[375,812],[1440,900]]) {
    await page.setViewportSize({ width, height })
    assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth))
    assert.ok(await page.evaluate(() => document.documentElement.scrollHeight <= innerHeight))
  }
  assert.deepEqual(errors, [])
} finally {
  await browser.close()
}
