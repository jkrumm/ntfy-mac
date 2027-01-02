// @ts-check
import mdx from '@astrojs/mdx'
import react from '@astrojs/react'
import sitemap from '@astrojs/sitemap'
import { defineConfig } from 'astro/config'
import { basaltAstro, basaltSearch, basaltShiki } from 'basalt-ui/astro'
import { cspHashes } from './integrations/csp-hashes.ts'
import { docsMarkdown } from './integrations/docs-markdown.ts'
import { fetchDocs } from './integrations/released-docs.ts'
import { fetchShots } from './integrations/shots.ts'
import { DOC_IDS } from './src/docs.ts'

// The app's pictures: AVIFs for the page, and the PNGs served as they are (/shots/panel-light.png).
const release = await fetchShots({
  pngs: new URL('./public/shots/', import.meta.url),
  avifs: new URL('./src/shots/', import.meta.url),
})

// /docs and llms.txt describe the newest release (both files are generated from the CLI there, `make docs`).
await fetchDocs(release, {
  ids: DOC_IDS,
  into: new URL('./.released/', import.meta.url),
  llms: new URL('./public/llms.txt', import.meta.url),
})

export default defineConfig({
  site: 'https://ntfy-mac.jkrumm.com',
  trailingSlash: 'never',
  // Every code fence of a guide: highlighted at build time, with a copy button (siteMdxComponents).
  // The processor rewrites the links and tables of the released docs, which /docs renders.
  markdown: { shikiConfig: basaltShiki, processor: docsMarkdown(DOC_IDS) },
  integrations: [
    react(),
    // `llms: false`: the release's file above is llms.txt.
    basaltAstro({ crawl: { llms: false, twins: { 'src/guides': '/guides/' } } }),
    sitemap(),
    mdx(),
    // Search over the built /docs and /guides pages; the browser loads the index, no server takes part.
    basaltSearch(),
    // Last: it hashes the inline scripts of the finished pages.
    cspHashes(),
  ],
})
