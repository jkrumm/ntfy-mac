import assert from 'node:assert/strict'
import {
  cpSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { after, describe, it } from 'node:test'
import { runInNewContext } from 'node:vm'
import { generateNotes, prepare } from './release-notes.mjs'

const ROOT = join(import.meta.dirname, '..')
const VERSION = '1.2.0'
const HEADING = /^## 1\.2\.0 - \d{4}-\d{2}-\d{2}/
const dirs = []

after(() => {
  for (const dir of dirs) rmSync(dir, { recursive: true, force: true })
})

/** A throwaway checkout holding one fragment and, when given, a lead; changie is the repo's pinned one. */
function release(lead) {
  const cwd = mkdtempSync(join(tmpdir(), 'release-notes-'))
  dirs.push(cwd)
  cpSync(join(ROOT, '.changie.yaml'), join(cwd, '.changie.yaml'))
  cpSync(join(ROOT, 'scripts'), join(cwd, 'scripts'), { recursive: true })
  // the tools cache, so changie is downloaded once and not per test
  mkdirSync(join(ROOT, '.tools'), { recursive: true })
  symlinkSync(join(ROOT, '.tools'), join(cwd, '.tools'))
  mkdirSync(join(cwd, '.changes', 'unreleased'), { recursive: true })
  cpSync(join(ROOT, '.changes', 'header.tpl.md'), join(cwd, '.changes', 'header.tpl.md'))
  writeFileSync(
    join(cwd, '.changes', 'unreleased', 'Fixed-20261201-120000.yaml'),
    'kind: Fixed\nbody: A fix\ntime: 2026-12-01T12:00:00.000000+01:00\n',
  )
  if (lead !== undefined) writeFileSync(join(cwd, '.changes', 'unreleased', 'lead.md'), lead)
  const logger = { warn() {} }
  return { cwd, context: { cwd, nextRelease: { version: VERSION }, options: {}, logger } }
}

/** The GitHub release name .releaserc.json's template gives these notes: lodash's `<%= %>` over the same data. */
function releaseName(notes) {
  const config = JSON.parse(readFileSync(join(ROOT, '.releaserc.json'), 'utf8'))
  const github = config.plugins.find((p) => Array.isArray(p) && p[0] === '@semantic-release/github')
  const source = github?.[1]?.releaseNameTemplate
  assert.ok(source, '.releaserc.json sets no releaseNameTemplate for @semantic-release/github')
  assert.ok(!source.includes('${'), 'this renderer reads <%= %> only')
  return source.replace(/<%=([\s\S]+?)%>/g, (_, expression) =>
    runInNewContext(expression, { nextRelease: { notes } }),
  )
}

const titled = new RegExp(`${HEADING.source} — A title$`)
const bare = new RegExp(`${HEADING.source}$`)
const afterHeading = (notes) => notes.split('\n').slice(1).join('\n')

describe('release title', () => {
  it('puts the lead title on the version heading, out of the body, and names the release by it', () => {
    const notes = generateNotes({}, release('# A title\n\nThe lead text.').context)
    assert.match(notes.split('\n')[0], titled)
    assert.ok(!notes.includes('# A title\n'))
    assert.equal(notes.split('\n')[1], 'The lead text.')
    assert.equal(releaseName(notes), 'v1.2.0 — A title')
  })

  it('keeps the bare heading and name for a lead without a title', () => {
    const notes = generateNotes({}, release('The lead text.').context)
    assert.match(notes.split('\n')[0], bare)
    assert.equal(notes.split('\n')[1], 'The lead text.')
    assert.equal(releaseName(notes), 'v1.2.0')
  })

  it('keeps the bare heading and name for a release without a lead', () => {
    const notes = generateNotes({}, release().context)
    assert.match(notes.split('\n')[0], bare)
    assert.equal(releaseName(notes), 'v1.2.0')
  })

  it('does not take a title alone for lead text', () => {
    const plain = generateNotes({}, release().context)
    const notes = generateNotes({}, release('# A title\n').context)
    assert.match(notes.split('\n')[0], titled)
    assert.equal(afterHeading(notes), afterHeading(plain))
    assert.equal(releaseName(notes), 'v1.2.0 — A title')
  })

  it('files the title in the versioned notes and the changelog, and republishes it', () => {
    const { cwd, context } = release('# A title\n\nThe lead text.')
    const dryRun = generateNotes({}, context)
    prepare({}, context)

    const batched = readFileSync(join(cwd, '.changes', `${VERSION}.md`), 'utf8')
    assert.match(batched.split('\n')[0], titled)
    assert.ok(!batched.includes('# A title\n'))
    assert.ok(readFileSync(join(cwd, 'CHANGELOG.md'), 'utf8').includes(batched.split('\n')[0]))
    // the lead and its title line are consumed with the fragments
    assert.ok(!existsSync(join(cwd, '.changes', 'unreleased', 'lead.md')))
    assert.ok(!existsSync(join(cwd, '.changes', 'unreleased', 'Fixed-20261201-120000.yaml')))
    // semantic-release asks for the notes again after the release commit
    assert.equal(generateNotes({}, context), dryRun)
  })
})
