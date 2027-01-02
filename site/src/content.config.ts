import { defineCollection } from 'astro:content'
import { glob } from 'astro/loaders'
import { z } from 'astro/zod'
import { DOC_IDS } from './docs.ts'

const guides = defineCollection({
  loader: glob({ pattern: '*.mdx', base: './src/guides' }),
  schema: z.object({ title: z.string(), description: z.string(), date: z.coerce.date(), order: z.number() }),
})

// The repo's own docs as the newest release has them, fetched by the build (released-docs.ts). Titles are in words.ts.
const docs = defineCollection({
  loader: glob({ pattern: `{${DOC_IDS.join(',')}}.md`, base: './.released/docs' }),
})

export const collections = { guides, docs }
