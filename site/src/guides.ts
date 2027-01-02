// The guides as the pages list them: in the order of their series, each with its reading time.
import { getCollection, type CollectionEntry } from 'astro:content'

export type Guide = CollectionEntry<'guides'>

export const guides = async (): Promise<Guide[]> =>
  (await getCollection('guides')).toSorted((a, b) => a.data.order - b.data.order)

export const guideHref = (guide: Guide) => `/guides/${guide.id}`

/** The guides as a list of links, for the landing page and the footer. */
export const guideLinks = async () => (await guides()).map((guide) => ({ label: guide.data.title, href: guideHref(guide) }))

const WORDS_PER_MINUTE = 220

export const readingTime = ({ body = '' }: Guide) =>
  `${Math.max(1, Math.round(body.split(/\s+/).filter(Boolean).length / WORDS_PER_MINUTE))} min read`
