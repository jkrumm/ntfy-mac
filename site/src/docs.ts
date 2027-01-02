// The pages of /docs, in the order the index and the sidebar list them.
import { DOCS } from './words.ts'

export type DocId = keyof typeof DOCS.pages

export const DOC_IDS = Object.keys(DOCS.pages) as DocId[]

export const docHref = (id: string) => `/docs/${id}`

export const docPages = DOC_IDS.map((id, order) => ({ href: docHref(id), group: DOCS.title, order, ...DOCS.pages[id] }))
