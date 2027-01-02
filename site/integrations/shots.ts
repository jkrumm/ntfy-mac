import { mkdir, writeFile } from 'node:fs/promises'
import sharp from 'sharp'

export const SHOTS = [
  'panel-light',
  'panel-dark',
  'history-light',
  'history-dark',
  'question-light',
  'question-dark',
] as const

/** The widths of each picture on the page, in pixels. */
const WIDTHS = { panel: [540, 720], history: [800, 1200, 2000], question: [540, 720] }

const RELEASES = 'https://api.github.com/repos/jkrumm/ntfy-mac/releases?per_page=30'
const PNG = [0x89, 0x50, 0x4e, 0x47]

interface Release {
  tag_name: string
  draft: boolean
  prerelease: boolean
  assets: { name: string; browser_download_url: string }[]
}

const published = (release: Release) => !release.draft && !release.prerelease

/** The newest published release with all six pictures, and their addresses. The list comes newest first. */
export function newestShots(releases: Release[]): { tag: string; urls: string[] } {
  for (const release of releases.filter(published)) {
    const urls = SHOTS.flatMap(
      (shot) => release.assets.find((a) => a.name === `${shot}.png`)?.browser_download_url ?? [],
    )
    if (urls.length === SHOTS.length) return { tag: release.tag_name, urls }
  }
  throw new Error(`No release has all of ${SHOTS.join('.png, ')}.png`)
}

async function get(url: string, headers: Record<string, string> = {}): Promise<Response> {
  const response = await fetch(url, { headers, signal: AbortSignal.timeout(60_000) })
  if (!response.ok) throw new Error(`${url}: HTTP ${response.status}`)
  return response
}

/**
 * Downloads the app's pictures: `pngs` gets them as they are, `avifs` gets `<picture>-<width>.avif` for the page and
 * `sizes.json` (both directories are gitignored). The AVIFs are made here because Alchemy's Astro build replaces the
 * image service with one that converts nothing. `GH_TOKEN` is optional: without it GitHub answers 60 requests an hour
 * and address. Returns the tag of the newest published release, which may be newer than the pictures' one: a release
 * without a picture added since does not hold the docs back.
 */
export async function fetchShots({ pngs, avifs }: { pngs: URL; avifs: URL }): Promise<string> {
  const token = process.env['GH_TOKEN']
  const list = await get(RELEASES, token ? { Authorization: `Bearer ${token}` } : {})
  const releases = (await list.json()) as Release[]
  const { tag, urls } = newestShots(releases)
  await Promise.all([pngs, avifs].map((directory) => mkdir(directory, { recursive: true })))
  const sizes = await Promise.all(
    SHOTS.map(async (shot, i) => {
      const bytes = new Uint8Array(await (await get(urls[i] ?? '')).arrayBuffer())
      if (!PNG.every((byte, at) => bytes[at] === byte)) throw new Error(`${shot}.png of ${tag} is no PNG`)
      await writeFile(new URL(`${shot}.png`, pngs), bytes)
      const widths = WIDTHS[shot.split('-')[0] as keyof typeof WIDTHS]
      await Promise.all(
        widths.map(async (width) => {
          const avif = await sharp(bytes).resize({ width }).avif({ quality: 60 }).toBuffer()
          await writeFile(new URL(`${shot}-${width}.avif`, avifs), avif)
        }),
      )
      const { width, height } = await sharp(bytes).metadata()
      return [shot, { width, height }] as const
    }),
  )
  await writeFile(new URL('sizes.json', avifs), JSON.stringify(Object.fromEntries(sizes)))
  console.log(`Pictures of ${tag}`)
  return releases.find(published)?.tag_name ?? tag
}
