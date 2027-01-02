// The facts of the built page, run by `make site-check` after the build: every `ntfy-mac` command in dist/index.html is
// in docs/cli.md with its flags (on /docs/cli: in the released one), and every sentence of src/words.ts has a row in docs/claims.md whose source says so.
import { readdirSync, readFileSync } from 'node:fs'
import * as words from './src/words.ts'

const read = (path: string) => readFileSync(new URL(path, import.meta.url), 'utf8')
const faults: string[] = []

// Commands

/** The sections of docs/cli.md by command, such as `config quiet-hours set`. */
const commandSections = (path: string) =>
  new Map(
    read(path)
      .split(/^#{2,4} (?=`ntfy-mac )/m)
      .slice(1)
      .map((section) => [/^`ntfy-mac ([^`]+)`/.exec(section)?.[1] ?? '', section]),
  )
const sections = commandSections('../docs/cli.md')
/** The file /docs/cli is built from (integrations/released-docs.ts). */
const released = commandSections('./.released/docs/cli.md')

const decode = (html: string) =>
  html
    .replace(/<[^>]*>/g, '')
    .replace(/&#(\d+);/g, (_, code: string) => String.fromCodePoint(Number(code)))
    .replace(/&#x([\da-f]+);/gi, (_, code: string) => String.fromCodePoint(Number.parseInt(code, 16)))
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&amp;/g, '&')

function commandFault(command: string, documented = sections): string | undefined {
  // Quoted text is an argument, never a command word or a flag.
  const parts = command.replace(/"[^"]*"/g, '_').split(/\s+/).slice(1)
  const names = parts.slice(0, parts.findIndex((part) => !/^[a-z][a-z-]*$/.test(part)) >>> 0)
  while (names.length > 0 && !documented.has(names.join(' '))) names.pop()
  const section = documented.get(names.join(' '))
  if (section === undefined) return 'no such command in docs/cli.md'
  // A group is documented, its bare name is not a way to call one of its commands.
  const next = parts[names.length]
  if (next !== undefined && [...documented.keys()].some((name) => name.startsWith(names.join(' ') + ' ')))
    return `no command "${[...names, next].join(' ')}" in docs/cli.md`
  const flag = parts.find((part) => /^--?[a-z]/.test(part) && !section.includes(`\`${part}\``))
  return flag && `no flag ${flag} in its section of docs/cli.md`
}

// The home page and the guides: each built page's commands are checked the same way.
// Astro builds src/guides/<slug>.mdx to dist/guides/<slug>/index.html, so a guide with no page fails the read;
// an empty list must not pass with nothing checked.
const guides = readdirSync(new URL('./src/guides/', import.meta.url))
  .filter((name) => /\.mdx?$/.test(name))
  .map((name) => `./dist/guides/${name.replace(/\.mdx?$/, '')}/index.html`)
if (guides.length === 0) faults.push('no guide is in src/guides')
const pages = ['./dist/index.html', './dist/guides/index.html', ...guides]
const html = pages.map(read).join('\n')
const commands = [...html.matchAll(/<(code|pre)\b[^>]*>([\s\S]*?)<\/\1>/g)]
  .map(([, , body = '']) => decode(body))
  // A text with code spans (the setup prompt) has its commands in them.
  .flatMap((text) =>
    text.includes('`') ? [...text.matchAll(/`([^`]+)`/g)].map(([, span = '']) => span) : text.split('\n'),
  )
  .map((line) => line.trim())
  .filter((line) => /^ntfy-mac(\s|$)/.test(line))
if (commands.length === 0) faults.push('the page shows no ntfy-mac command')
for (const command of new Set(commands)) {
  const fault = commandFault(command)
  if (fault) faults.push(`${command}: ${fault}`)
}

// The docs pages are the released files of ../docs: every command of cli.md is a heading of /docs/cli, its six tasks are real
// commands, and every link between the pages leads to a page and a heading that are there.
const docs = ['', ...Object.keys(words.DOCS.pages)].map((id) => (id === '' ? '/docs' : `/docs/${id}`))
const built = new Map(docs.map((path) => [path, read(`./dist${path}/index.html`)]))
const headings = new Set(
  [...(built.get('/docs/cli') ?? '').matchAll(/<h([2-6])\b[^>]*>([\s\S]*?)<\/h\1>/g)].map(([, , body = '']) =>
    decode(body).trim(),
  ),
)
for (const name of released.keys())
  if (!headings.has(`ntfy-mac ${name}`)) faults.push(`/docs/cli has no heading: ntfy-mac ${name}`)
for (const { command } of words.DOCS.tasks.items) {
  const fault = commandFault(command, released)
  if (fault) faults.push(`/docs/cli: ${command}: ${fault}`)
}
for (const [path, page] of built)
  for (const [, href = ''] of page.matchAll(/<a\b[^>]*?\shref="((?:\/docs|#)[^"]*)"/g)) {
    const [to = '', id] = href.split('#')
    const target = built.get(to || path)
    if (target === undefined) faults.push(`${path}: link to no page: ${href}`)
    else if (id && !target.includes(`id="${id}"`)) faults.push(`${path}: link to no heading: ${href}`)
  }

// The README's commands are checked the same way: the ntfy-mac lines of its code blocks and its code spans.
const readme = read('../README.md')
const readmeCommands: string[] = []
let fenced = false
for (const line of readme.split('\n')) {
  if (line.trim().startsWith('```')) fenced = !fenced
  else if (fenced && /^ntfy-mac(\s|$)/.test(line.trim())) readmeCommands.push(line.trim())
  for (const [, span = ''] of line.matchAll(/`(ntfy-mac\s[^`]+)`/g)) readmeCommands.push(span)
}
for (const command of new Set(readmeCommands)) {
  const fault = commandFault(command)
  if (fault) faults.push(`README.md: ${command}: ${fault}`)
}

// The Claude Code guide carries the hook of docs/usage.md word for word (AgentDocsTests holds that one to its JSON).
const usage = read('../docs/usage.md')
const claudeStart = usage.indexOf('\n## Claude Code\n')
const claudeNext = usage.indexOf('\n## ', claudeStart + 1)
const hook = /```json\n([\s\S]*?)\n```/.exec(usage.slice(claudeStart, claudeNext === -1 ? undefined : claudeNext))?.[1]
if (claudeStart === -1 || hook === undefined) faults.push('docs/usage.md: no hook JSON in its Claude Code section')
else if (!read('./src/guides/claude-code-ntfy.mdx').includes(hook))
  faults.push('src/guides/claude-code-ntfy.mdx: the hook JSON is not the one in docs/usage.md')

// Dashes: a page below /docs keeps a typed "--" (a flag such as --json); an en or em dash before a lowercase letter is one
// the Markdown processor made of it.
for (const [path, page] of built) {
  const dashes = [...page.matchAll(/[–—][a-z]/g)].length
  if (dashes > 0) faults.push(`${path}: ${dashes} en or em dash before a lowercase letter, a typed "--" became a dash`)
}

// Claims

const sentences = new Set<string>()
const collect = (value: unknown): void => {
  if (typeof value === 'string') {
    if (value.endsWith('.')) sentences.add(value)
  } else if (value !== null && typeof value === 'object') Object.values(value).forEach(collect)
}
// The search's words are labels of its controls, not claims about the app.
const { PROMPT: _instructions, SEARCH: _labels, ...claims } = words
collect(claims)

const rows = read('./docs/claims.md')
  .split('\n')
  .filter((line) => line.startsWith('| '))
  .slice(1)
  .map((line) =>
    line
      .split(/(?<!\\)\|/)
      .slice(1, -1)
      .map((cell) => cell.trim().replaceAll('\\|', '|')),
  )
for (const sentence of sentences)
  if (!rows.some(([claim]) => claim === sentence)) faults.push(`no row in docs/claims.md: ${sentence}`)
const workflow = read('../.github/workflows/site.yml')
for (const source of new Set(rows.map(([, source = '']) => source)))
  if (!workflow.includes(`\n      - ${source}\n`))
    faults.push(`docs/claims.md: .github/workflows/site.yml does not run when ${source} changes, add it to its paths`)
for (const [claim = '', source = '', quote = ''] of rows) {
  if (!sentences.has(claim)) faults.push(`docs/claims.md: the page does not say: ${claim}`)
  if (quote === '' || !read(`../${source}`).includes(quote))
    faults.push(`docs/claims.md: ${source} does not say: ${quote}`)
}

if (faults.length > 0) {
  console.error(faults.map((fault) => `site-check: ${fault}`).join('\n'))
  process.exit(1)
}
console.log(`site-check: ${new Set(commands).size} commands and ${sentences.size} claims have a source`)
