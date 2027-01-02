import { mkdir, writeFile } from 'node:fs/promises'

const RAW = 'https://raw.githubusercontent.com/jkrumm/ntfy-mac/'

/**
 * The docs of the release a visitor can install, not of the checkout: `docs/<id>.md` of each page and `llms.txt`, as
 * they are at the release's tag. `into` gets them with the repo's layout and `release.json`, the version the pages
 * name; `llms` is the copy the site serves. A page added since that release fails here until it is released.
 */
export async function fetchDocs(
  tag: string,
  { ids, into, llms }: { ids: readonly string[]; into: URL; llms: URL },
): Promise<void> {
  const get = async (path: string): Promise<string> => {
    const url = `${RAW}${tag}/${path}`
    const response = await fetch(url, { signal: AbortSignal.timeout(60_000) })
    if (!response.ok) throw new Error(`${url}: HTTP ${response.status}`)
    return response.text()
  }
  await mkdir(new URL('docs/', into), { recursive: true })
  await Promise.all([
    ...ids.map(async (id) => writeFile(new URL(`docs/${id}.md`, into), await get(`docs/${id}.md`))),
    get('llms.txt').then((text) => writeFile(llms, text)),
    writeFile(new URL('release.json', into), JSON.stringify({ version: tag.replace(/^v/, '') })),
  ])
  console.log(`Docs of ${tag}`)
}
