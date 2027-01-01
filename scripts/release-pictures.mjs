#!/usr/bin/env node
/**
 * Puts the pictures of a release into its text on the GitHub release page (docs/release.md, step 6).
 *
 *   GITHUB_REPOSITORY=owner/repo node scripts/release-pictures.mjs v2.5.0
 *
 * The four files the release carries (panel and History, light and dark) become one <picture> each, dark for
 * prefers-color-scheme dark, between the lead and the first section (### Added ...). They sit between markers, so a
 * second run replaces them and adds no more. Without all four files on the release, the text is left as it is.
 * Run by the pictures job of .github/workflows/release.yml; a failure there never fails the release.
 */
import { execFileSync } from 'node:child_process'
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'

export const START = '<!-- pictures:start -->'
export const END = '<!-- pictures:end -->'

/** The pictures of a release, in the order of the text; the names are the fixed ones docs/release.md lists. */
export const PICTURES = [
  {
    name: 'panel',
    alt: 'The menu bar panel: a verdict, the open messages, what is new, and counts for the rest',
    width: 240,
  },
  {
    name: 'history',
    alt: 'The history window: topics, filters, a message with its actions and an attachment',
    width: 640,
  },
]

/** The file names a release must carry for its text to show them. */
export function pictureFiles() {
  return PICTURES.flatMap(({ name }) => [`${name}-light.png`, `${name}-dark.png`])
}

/** The address a release's files are downloaded from. */
export function pictureBase(repo, tag) {
  return `https://github.com/${repo}/releases/download/${tag}/`
}

/** The marked block: one <picture> per picture, the dark file for dark mode. */
export function pictureBlock(base) {
  const pictures = PICTURES.map(
    ({ name, alt, width }) => `  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="${base}${name}-dark.png">
    <img src="${base}${name}-light.png" alt="${alt}" width="${width}">
  </picture>`,
  )
  return [START, '<p align="center">', ...pictures, '</p>', END].join('\n')
}

/**
 * The release text with the pictures in it. Replaces the marked block when there is one; otherwise puts the block
 * before the first section, after the lead (the heading and the lead stay as they are), or after the text when there
 * is no section at all.
 */
export function withPictures(body, base) {
  const block = pictureBlock(base)
  const marked = new RegExp(`${escapeRegExp(START)}[\\s\\S]*?${escapeRegExp(END)}`)
  if (marked.test(body)) return body.replace(marked, () => block)

  const lines = body.split('\n')
  const section = lines.findIndex((line) => line.startsWith('### '))
  if (section < 0) return [body.trimEnd(), block].filter(Boolean).join('\n\n')
  const head = lines.slice(0, section).join('\n').trimEnd()
  const rest = lines.slice(section).join('\n')
  return [head, block, rest].filter(Boolean).join('\n\n')
}

function escapeRegExp(text) {
  return text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
}

function gh(args) {
  return execFileSync('gh', args, { encoding: 'utf8', maxBuffer: 16 * 1024 * 1024, stdio: ['ignore', 'pipe', 'inherit'] })
}

async function main() {
  const tag = process.argv[2]
  const repo = process.env.GITHUB_REPOSITORY
  if (!tag || !repo) {
    throw new Error('usage: GITHUB_REPOSITORY=owner/repo node scripts/release-pictures.mjs <tag>')
  }
  const release = JSON.parse(gh(['release', 'view', tag, '--repo', repo, '--json', 'body,assets']))
  const names = new Set((release.assets ?? []).map((asset) => asset.name))
  const missing = pictureFiles().filter((file) => !names.has(file))
  if (missing.length > 0) {
    console.log(`::warning::${tag} lacks ${missing.join(', ')}: its text keeps no pictures`)
    return
  }

  const body = release.body ?? ''
  const next = withPictures(body, pictureBase(repo, tag))
  if (next === body) {
    console.log(`${tag}: the pictures are in the text already`)
    return
  }
  const dir = mkdtempSync(join(tmpdir(), 'release-pictures-'))
  try {
    const file = join(dir, 'notes.md')
    writeFileSync(file, next)
    gh(['release', 'edit', tag, '--repo', repo, '--notes-file', file])
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
  console.log(`${tag}: the pictures are in the text`)
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  await main()
}
