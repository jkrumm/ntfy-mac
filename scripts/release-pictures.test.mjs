import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { END, START, pictureBase, withPictures } from './release-pictures.mjs'

const BASE = pictureBase('jkrumm/ntfy-mac', 'v2.5.0')
const LEAD = '## 2.5.0 - 2027-01-01 — A panel\nThe menu bar panel says first what needs you.'
const SECTION = '### Added\n\n* A new thing.\n'
const BLOCK = new RegExp(`${START}[\\s\\S]*?${END}\\n?`)

/** The text without the marked block and with blank lines collapsed: what the notes said before. */
function withoutBlock(text) {
  return text.replace(BLOCK, '').replace(/\n{3,}/g, '\n\n').trim()
}

describe('withPictures', () => {
  it('puts both pictures between the lead and the first section on a first run', () => {
    const body = `${LEAD}\n\n\n${SECTION}`
    const out = withPictures(body, BASE)
    const lead = out.indexOf('says first what needs you.')
    const block = out.indexOf(START)
    const added = out.indexOf('### Added')
    assert.ok(lead < block && block < added, 'block sits after the lead and before Added')
    assert.equal(out.match(/<picture>/g)?.length, 2)
    assert.equal(withoutBlock(out), withoutBlock(body))
  })

  it('points the dark source at the dark file and the img at the light one', () => {
    const out = withPictures(`${LEAD}\n\n${SECTION}`, BASE)
    for (const name of ['panel', 'history']) {
      assert.ok(out.includes(`srcset="${BASE}${name}-dark.png"`), `dark ${name}`)
      assert.ok(out.includes(`src="${BASE}${name}-light.png"`), `light ${name}`)
    }
    assert.ok(out.includes('media="(prefers-color-scheme: dark)"'))
    assert.match(out, /alt="The menu bar panel[^"]*"/)
    assert.match(out, /alt="The history window[^"]*"/)
  })

  it('adds no more pictures on a second run', () => {
    const once = withPictures(`${LEAD}\n\n${SECTION}`, BASE)
    const twice = withPictures(once, BASE)
    assert.equal(twice, once)
    assert.equal(twice.match(/<picture>/g)?.length, 2)
    assert.equal(twice.match(new RegExp(START, 'g'))?.length, 1)
  })

  it('replaces the block when the base address changes', () => {
    const once = withPictures(`${LEAD}\n\n${SECTION}`, BASE)
    const moved = withPictures(once, pictureBase('jkrumm/ntfy-mac', 'v2.5.1'))
    assert.ok(moved.includes('releases/download/v2.5.1/panel-light.png'))
    assert.ok(!moved.includes('releases/download/v2.5.0/'))
    assert.equal(moved.match(/<picture>/g)?.length, 2)
  })

  it('puts the block after the heading when the notes have no lead', () => {
    const body = `## 2.4.1 - 2026-12-30\n\n### Fixed\n\n* A fix.\n`
    const out = withPictures(body, BASE)
    assert.ok(out.startsWith('## 2.4.1 - 2026-12-30\n\n' + START))
    assert.ok(out.indexOf(END) < out.indexOf('### Fixed'))
    assert.equal(withoutBlock(out), withoutBlock(body))
  })

  it('appends the block when the notes have no section at all', () => {
    const out = withPictures(`## 1.0.0 - 2027-01-01\nJust a lead.`, BASE)
    assert.ok(out.startsWith('## 1.0.0 - 2027-01-01\nJust a lead.\n\n' + START))
    assert.equal(out.match(/<picture>/g)?.length, 2)
  })

  it('writes just the block for empty notes, with no leading blank lines', () => {
    const out = withPictures('', BASE)
    assert.ok(out.startsWith(START))
    assert.ok(out.endsWith(END))
  })
})
