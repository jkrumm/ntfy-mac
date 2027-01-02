// The pages of /docs are the released files of ../docs (released-docs.ts), rendered as they are. Three things differ on the site: the file's own
// title is the page's, a link between the rendered files points to its page and any other relative link to GitHub, each
// table cell carries its column's name, which a narrow screen shows instead of the header row, and a "--" stays as typed
// (smart punctuation would make it a dash, and a copied flag such as --json would fail).
import { satteri } from '@astrojs/markdown-satteri'

const DOCS = new URL('../.released/docs/', import.meta.url)
const BLOB = 'https://github.com/jkrumm/ntfy-mac/blob/master/'
const ROOT = new URL('../', DOCS)

/** Where a link of a docs file goes on the site; `pages` are the files that have a page there. */
export function docsHref(href: string, from: URL, pages: readonly string[]): string {
  if (href.startsWith('#') || /^[a-z][a-z+.-]*:/i.test(href)) return href
  const target = new URL(href, from)
  const name = target.pathname.startsWith(DOCS.pathname) ? target.pathname.slice(DOCS.pathname.length) : ''
  const page = name.replace(/\.md$/, '')
  if (name.endsWith('.md') && pages.includes(page)) return `/docs/${page}${target.hash}`
  return BLOB + target.pathname.slice(ROOT.pathname.length) + target.hash
}

interface Node {
  type: string
  tagName?: string
  properties?: Record<string, unknown>
  children?: readonly Node[]
}

const elements = (node: Node, tag: string): Node[] =>
  (node.children ?? []).flatMap((child) => (child.tagName === tag ? [child] : elements(child, tag)))

export function docsMarkdown(pages: readonly string[]) {
  return satteri({
    // Quotes and ellipses stay smart; the dashes do not (`{ dashes: false }`, satteri's SmartPunctuationOptions).
    features: { smartPunctuation: { dashes: false } },
    hastPlugins: [
      // A factory: only the files of the docs are changed, never a guide.
      ({ fileURL }) =>
        fileURL?.pathname.startsWith(DOCS.pathname) && {
          name: 'ntfy-mac:docs',
          element: [
            { filter: ['h1'], visit: (node, ctx) => ctx.removeNode(node) },
            {
              filter: ['a'],
              visit: (node, ctx) => {
                const { href } = node.properties
                if (typeof href === 'string') ctx.setProperty(node, 'href', docsHref(href, fileURL, pages))
              },
            },
            {
              filter: ['table'],
              visit: (node, ctx) => {
                const names = elements(node, 'th').map((cell) => ctx.textContent(cell as never))
                for (const row of elements(node, 'tr'))
                  for (const [i, cell] of elements(row, 'td').entries())
                    ctx.setProperty(cell as never, 'dataLabel', names[i] ?? '')
              },
            },
          ],
        },
    ],
  })
}
