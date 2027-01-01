import changelog from '../../CHANGELOG.md?raw'

/** The newest heading of CHANGELOG.md: `## 2.5.0 - 2027-01-01 — title`. */
const heading = /^## (\d+\.\d+\.\d+) - (\d{4}-\d{2}-\d{2})/m.exec(changelog)
if (heading === null) throw new Error('CHANGELOG.md has no release heading')

export const VERSION = heading[1] ?? ''
export const DATE = heading[2] ?? ''
export const DATE_TEXT = new Date(DATE).toLocaleDateString('en-GB', {
  dateStyle: 'long',
  timeZone: 'UTC',
})
