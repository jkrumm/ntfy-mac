import { defineCollection } from 'astro:content'
import { glob } from 'astro/loaders'
import { z } from 'astro/zod'

const guides = defineCollection({
  loader: glob({ pattern: '*.md', base: './src/guides' }),
  schema: z.object({ title: z.string(), description: z.string(), date: z.coerce.date() }),
})

export const collections = { guides }
