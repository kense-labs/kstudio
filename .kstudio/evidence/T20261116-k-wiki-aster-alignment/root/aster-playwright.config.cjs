module.exports = {
  testDir: '/work/aster/apps/studio/tests/e2e/knowledge',
  timeout: 90000,
  expect: { timeout: 20000 },
  fullyParallel: false,
  workers: 1,
  retries: 0,
  reporter: 'list',
  outputDir: '/evidence/aster-reference-linux',
  use: {
    baseURL: 'http://host.docker.internal:4318',
    locale: 'zh-CN',
    headless: true,
    viewport: { width: 1600, height: 1000 },
    launchOptions: { executablePath: '/usr/bin/chromium', args: ['--no-sandbox'] },
    actionTimeout: 20000,
    navigationTimeout: 30000,
    screenshot: 'only-on-failure',
    trace: 'off',
    video: 'off'
  },
  projects: [{ name: 'chromium', use: { browserName: 'chromium' } }]
}
