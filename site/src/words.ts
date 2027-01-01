// Every word of the page. A sentence (a text that ends in a full stop) is a claim: it has a row in docs/claims.md, and
// every `ntfy-mac` command is one of ../docs/cli.md. `make site-check` refuses the build otherwise (check.ts).

export const URL = 'https://ntfy-mac.jkrumm.com'
export const REPO = 'https://github.com/jkrumm/ntfy-mac'

export const META = {
  title: 'ntfy client for Mac: menu bar app and CLI | ntfy-mac',
  description:
    'ntfy-mac is a native ntfy client for the Mac: a menu bar app with history, and a CLI for scripts and agents.',
}

export const BREW = 'brew install --cask jkrumm/tap/ntfy-mac'

/** What "Copy the setup prompt" puts on the clipboard: instructions for the reader's agent. */
export const PROMPT = `Set up ntfy-mac, a native ntfy client, on this Mac.

1. Check that this is an Apple Silicon Mac on macOS 15 or later, then run \`${BREW}\`.
2. Read ${URL}/llms.txt for the commands.
3. Ask me for the ntfy server and the topic. Public topics on https://ntfy.sh need no account.
4. Connect:
   - Public topic: run \`ntfy-mac setup --anonymous --url <server> --topic <topic>\`.
   - Server with an access token: never ask me for the token. Tell me to run \`ntfy-mac setup\` in my own terminal and type it there. When I am done, run \`ntfy-mac subscribe <topic>\`.
5. Run \`ntfy-mac start\` and tell me to allow notifications when macOS asks.
6. Run \`ntfy-mac publish <topic> -m "ntfy-mac works"\` and ask me whether the notification arrived. If it did not, run \`ntfy-mac doctor\` and fix what it names.`

export const LABELS = {
  copy: 'Copy',
  copied: 'Copied',
  download: 'Download',
  prompt: 'Copy the setup prompt',
  github: 'GitHub',
}

export const HERO = {
  title: 'ntfy on your Mac',
  text: [
    'The menu bar panel shows what needs you.',
    'You answer with a button, and the script that asked gets your answer.',
  ],
  terms: 'Free, MIT. macOS 15, Apple Silicon.',
  alt: 'The menu bar panel: what is open with its buttons, what is new, and a count of the rest',
}

export const ALERT = {
  title: 'An alert with buttons',
  text: [
    'This request made the first row of the panel above.',
    'The row stays open until you press Done, and a repeat joins it.',
  ],
  command: `curl https://ntfy.example.com/alerts \\
  -H "Title: Disk almost full on nas-01" \\
  -H "Priority: urgent" \\
  -H "Actions: view, Dashboard, https://nas.example.com; http, Prune, https://nas.example.com/prune; copy, Copy path, /mnt/tank" \\
  -d "/mnt/tank is at 96%"`,
}

export const ASK = {
  title: 'A question from a script',
  text: 'The command waits for you, then prints the button you pressed.',
  command: 'ntfy-mac ask "Deploy v2 to production?" --detail "14 commits, tests green"',
  answer: 'Yes',
  alt: 'The question in the menu bar panel, with the buttons Yes and No',
  use: 'Put it in front of any step that needs your word.',
  script: '[ "$(ntfy-mac ask "Push to main?")" = Yes ] && git push',
  limit: 'Without an answer it gives up after five minutes with exit code 1.',
}

export const HISTORY = {
  title: 'Searchable history',
  text: [
    'Messages stay on your Mac for 90 days, up to 1,000 per topic.',
    'What arrived while you were offline is fetched later, without duplicates.',
  ],
  command: 'ntfy-mac search deploy --since 1d',
  alt: 'The History window: topics on the left, messages by day beside them',
}

export const SCRIPTS = {
  title: 'More from the terminal',
  commands: [
    {
      title: 'Quiet hours',
      text: 'Hold alerts back overnight and let urgent ones through.',
      command: 'ntfy-mac config quiet-hours set --start 22:00 --end 07:00',
    },
    {
      title: 'Local notification',
      text: 'Show one on this Mac, without a server.',
      command: 'ntfy-mac notify -t Build -m "Tests passed"',
    },
    {
      title: 'Wait for a message',
      text: 'Block a script until a matching message arrives.',
      command: 'ntfy-mac wait --topic builds --match approve --timeout 600',
    },
    {
      title: 'Live stream',
      text: 'Follow a topic as one JSON object per line.',
      command: 'ntfy-mac tail --topic builds --follow',
    },
  ],
  text: 'Every command can print JSON, and exit codes are stable.',
  links: [
    { label: 'llms.txt for your agent', href: '/llms.txt' },
    { label: 'All commands', href: `${REPO}/blob/master/docs/cli.md` },
  ],
}

export const INSTALL = {
  title: 'Install',
  steps: [
    { title: 'Install the app', command: BREW },
    { title: 'Connect your server', command: 'ntfy-mac setup' },
    { title: 'Send a test to a topic you follow', command: 'ntfy-mac publish <topic> -m "It works"' },
  ],
  facts: [
    'Works with ntfy.sh or your own server.',
    'Public topics need no account.',
    'Notarized by Apple.',
    'Updates itself.',
    'Connects to one server at a time.',
  ],
}

export const GUIDES = {
  title: 'Guides',
  links: [
    { label: 'How to get ntfy notifications on a Mac', href: '/guides/ntfy-on-mac' },
    { label: 'Claude Code notifications with ntfy', href: '/guides/claude-code-ntfy' },
  ],
}

export const FOOTER = {
  text: 'Not affiliated with ntfy LLC.',
  links: [
    { label: 'MIT', href: `${REPO}/blob/master/LICENSE` },
    { label: 'GitHub', href: REPO },
    { label: 'Imprint', href: 'https://jkrumm.com/imprint' },
  ],
}
