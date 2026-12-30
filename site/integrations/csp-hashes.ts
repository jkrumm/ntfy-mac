import { createHash } from 'node:crypto'
import { readdir, readFile, writeFile } from 'node:fs/promises'
import { fileURLToPath } from 'node:url'
import type { AstroIntegration } from 'astro'

const POLICY = /^( +Content-Security-Policy: .*)'inline-hashes'/m
// Cloudflare drops a _headers line over this length, and the policy with it.
const MAX_LINE = 2_000

/** The sha256 source of every inline script a browser runs. A JSON data block runs nothing and needs none. */
export function scriptHashes(html: string): string[] {
  return [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/g)]
    .filter(
      ([, attributes = '']) =>
        !/\ssrc=/.test(attributes) && !/type="application\//.test(attributes),
    )
    .map(([, , body = '']) => `'sha256-${createHash('sha256').update(body).digest('base64')}'`)
}

/** Puts the hashes in the place of the placeholder in `_headers`. */
export function withHashes(headers: string, hashes: Iterable<string>): string {
  if (!POLICY.test(headers)) throw new Error("_headers: the policy has no 'inline-hashes'")
  const sources = [...new Set(hashes)].toSorted().join(' ')
  const out = headers.replace(POLICY, (_, before: string) => before + sources)
  const long = out.split('\n').find((line) => line.length > MAX_LINE)
  if (long)
    throw new Error(`_headers: a line of ${long.length} characters, Cloudflare takes ${MAX_LINE}`)
  return out
}

/** Allows the inline scripts of the built pages in the Content-Security-Policy of `_headers`, by hash. */
export function cspHashes(): AstroIntegration {
  return {
    name: 'ntfy-mac:csp-hashes',
    hooks: {
      'astro:build:done': async ({ dir, logger }) => {
        const root = fileURLToPath(dir)
        const pages = (await readdir(root, { recursive: true })).filter((f) => f.endsWith('.html'))
        const hashes = new Set<string>()
        for (const page of pages)
          for (const hash of scriptHashes(await readFile(root + page, 'utf8'))) hashes.add(hash)
        const headers = root + '_headers'
        await writeFile(headers, withHashes(await readFile(headers, 'utf8'), hashes))
        logger.info(`${hashes.size} inline scripts of ${pages.length} pages allowed by hash`)
      },
    },
  }
}
