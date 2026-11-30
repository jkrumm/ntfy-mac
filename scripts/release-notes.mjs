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
 * release has one, is .changes/unreleased/lead.md (docs/release.md).
 */
import { execFileSync } from 'node:child_process'
import { existsSync, readdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'

const CHANGES = '.changes'
const UNRELEASED = join(CHANGES, 'unreleased')
/** changie resolves --header-path inside the unreleased directory. */
const LEAD = 'lead.md'

/** The changie that scripts/tools.sh pins; it downloads it on first use. */
function changie(cwd, args) {
  const bin = execFileSync(join(cwd, 'scripts', 'tools.sh'), ['changie'], { cwd, encoding: 'utf8' }).trim()
  return execFileSync(bin, args, { cwd, encoding: 'utf8', maxBuffer: 16 * 1024 * 1024 })
}

function fragmentCount(cwd) {
  const dir = join(cwd, UNRELEASED)
  return existsSync(dir) ? readdirSync(dir).filter((name) => name.endsWith('.yaml')).length : 0
}

function leadArgs(cwd) {
  return existsSync(join(cwd, UNRELEASED, LEAD)) ? ['--header-path', LEAD] : []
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
  return changie(cwd, ['batch', nextRelease.version, '--dry-run', ...leadArgs(cwd)]).trim()
}

export function prepare(_pluginConfig, context) {
  const { cwd, nextRelease } = context
  const batched = join(CHANGES, `${nextRelease.version}.md`)
  // A re-run after a half-published release: the release commit is on master with the notes and without the
  // fragments, so they are published as they are. Fragments added since would be left out of them.
  if (!existsSync(join(cwd, batched))) {
    changie(cwd, ['batch', nextRelease.version, ...leadArgs(cwd)])
  } else if (fragmentCount(cwd) > 0) {
    throw new Error(
      `${batched} exists and ${UNRELEASED} has new fragments: remove that file in a commit and restore the fragments the release commit deleted`,
    )
  }
  changie(cwd, ['merge'])
}
