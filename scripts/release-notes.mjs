/**
 * semantic-release plugin: the release notes come from changie fragments, not from commit subjects.
 *
 *   generateNotes  .changes/<version>.md when it exists (semantic-release asks a second time after the release
 *                  commit), else `changie batch <version> --dry-run`, which prints and deletes nothing
 *   prepare        `changie batch <version>` (consumes the fragments and the lead; skipped when a half-published
 *                  run already committed the file), then `changie merge` (rebuilds CHANGELOG.md);
 *                  @semantic-release/git commits .changes/ and CHANGELOG.md
 *
 * It sits before @semantic-release/exec in .releaserc.json: scripts/appcast.sh embeds .changes/<version>.md in
 * the Sparkle item, so the file must exist before `make package`. semantic-release alone computes the version.
 * A real release with no fragment is refused before the tag; a dry run says so and continues. A lead, when the
 * release has one, is .changes/unreleased/lead.md (docs/release.md); its first line may be `# <title>`, which moves
 * onto the version heading as `## 2.2.0 - 2026-12-02 — <title>` (the GitHub release name comes from that heading,
 * .releaserc.json; so does the appcast item title, scripts/appcast.sh) and stays out of the lead text.
 */
import { execFileSync } from 'node:child_process'
import { existsSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'

const CHANGES = '.changes'
const UNRELEASED = join(CHANGES, 'unreleased')
const LEAD = 'lead.md'
/** The lead without its title line; changie resolves --header-path inside the unreleased directory and consumes the file. */
const LEAD_TEXT = '.lead-text.md'

/** The changie that scripts/tools.sh pins; it downloads it on first use. */
function changie(cwd, args) {
  const bin = execFileSync(join(cwd, 'scripts', 'tools.sh'), ['changie'], { cwd, encoding: 'utf8' }).trim()
  return execFileSync(bin, args, { cwd, encoding: 'utf8', maxBuffer: 16 * 1024 * 1024 })
}

function fragmentCount(cwd) {
  const dir = join(cwd, UNRELEASED)
  return existsSync(dir) ? readdirSync(dir).filter((name) => name.endsWith('.yaml')).length : 0
}

/** The lead's `# <title>` line and the text under it; either may be missing, and so may the lead. */
function readLead(cwd) {
  const path = join(cwd, UNRELEASED, LEAD)
  const lead = existsSync(path) ? readFileSync(path, 'utf8').trim() : ''
  const titled = /^# (.+)\n?/.exec(lead)
  return {
    title: titled?.[1]?.trim() || undefined,
    text: (titled ? lead.slice(titled[0].length) : lead).trim(),
  }
}

/** `changie batch <version>` with the lead's text as the header; the title is returned for the version heading. */
function batch(cwd, version, extraArgs) {
  const { title, text } = readLead(cwd)
  const textPath = join(cwd, UNRELEASED, LEAD_TEXT)
  if (text) writeFileSync(textPath, `${text}\n`)
  try {
    const notes = changie(cwd, [
      'batch',
      version,
      ...extraArgs,
      ...(text ? ['--header-path', LEAD_TEXT] : []),
    ])
    return { notes, title }
  } finally {
    rmSync(textPath, { force: true })
  }
}

/** The title after the date on the first line, the version heading. */
function withTitle(notes, title) {
  if (!title) return notes
  const [heading = '', ...rest] = notes.split('\n')
  return [`${heading.trimEnd()} — ${title}`, ...rest].join('\n')
}

export function generateNotes(_pluginConfig, context) {
  const { cwd, nextRelease, options, logger } = context
  const batched = join(cwd, CHANGES, `${nextRelease.version}.md`)
  if (existsSync(batched)) return readFileSync(batched, 'utf8').trim()

  if (fragmentCount(cwd) === 0) {
    const refusal = `no fragment in ${UNRELEASED}: a release needs one (changie new, see AGENTS.md)`
    if (!options.dryRun) throw new Error(refusal)
    logger.warn(refusal)
    return `(${refusal})`
  }
  const { notes, title } = batch(cwd, nextRelease.version, ['--dry-run'])
  return withTitle(notes.trim(), title)
}

export function prepare(_pluginConfig, context) {
  const { cwd, nextRelease } = context
  const batched = join(CHANGES, `${nextRelease.version}.md`)
  // A re-run after a half-published release: the release commit is on master with the notes and without the
  // fragments, so they are published as they are. Fragments added since would be left out of them.
  if (!existsSync(join(cwd, batched))) {
    const { title } = batch(cwd, nextRelease.version, [])
    // changie consumed the fragments and the lead text; the lead itself, title line included, goes with them
    rmSync(join(cwd, UNRELEASED, LEAD), { force: true })
    // the versioned file is what CHANGELOG.md is merged from and what the second generateNotes reads
    writeFileSync(join(cwd, batched), withTitle(readFileSync(join(cwd, batched), 'utf8'), title))
  } else if (fragmentCount(cwd) > 0) {
    throw new Error(
      `${batched} exists and ${UNRELEASED} has new fragments: remove that file in a commit and restore the fragments the release commit deleted`,
    )
  }
  changie(cwd, ['merge'])
}
