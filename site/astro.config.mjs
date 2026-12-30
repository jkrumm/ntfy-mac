// @ts-check
import { copyFileSync } from 'node:fs'
import { defineConfig } from 'astro/config'
import { basaltAstro } from 'basalt-ui/astro'
import { cspHashes } from './integrations/csp-hashes.ts'

// The one llms.txt is the repo's, generated from the CLI (`make docs`); the site serves a copy.
copyFileSync(new URL('../llms.txt', import.meta.url), new URL('./public/llms.txt', import.meta.url))

export default defineConfig({
  site: 'https://ntfy-mac.jkrumm.com',
  trailingSlash: 'never',
  integrations: [
    // `llms: false`: the copy above is llms.txt.
    basaltAstro({ crawl: { llms: false } }),
    // Last: it hashes the inline scripts of the finished pages.
    cspHashes(),
  ],
})
