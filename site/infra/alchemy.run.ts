// ntfy-mac.jkrumm.com on Cloudflare Workers: the Astro site of site/ as static assets, no adapter, no SSR.
// Run from site/: `bun run alchemy <deploy|plan|destroy> infra/alchemy.run.ts --stage <stage>`.
// Stages and triggers: .github/workflows/site.yml.
import * as Cloudflare from '@alchemy.run/cloudflare'
import * as Alchemy from 'alchemy'
import * as RemovalPolicy from 'alchemy/RemovalPolicy'
import * as Effect from 'effect/Effect'

export default Alchemy.Stack(
  'ntfy-mac-site',
  { providers: Cloudflare.providers(), state: Cloudflare.state() },
  Effect.gen(function* () {
    const stage = yield* Alchemy.Stage
    // Only `prod` owns the domain. Every other stage is a preview on workers.dev.
    const prod = stage === 'prod'

    const site = yield* Cloudflare.Website.Astro('Website', {
      name: prod ? 'ntfy-mac-site' : `ntfy-mac-site-${stage}`,
      rootDir: '.',
      // Alchemy defaults to `server`; this site is assets-only.
      astro: { output: 'static' },
      prerenderEnvironment: 'node',
      assets: { htmlHandling: 'drop-trailing-slash' },
      compatibility: { date: '2026-12-01' },
      domain: prod ? 'ntfy-mac.jkrumm.com' : undefined,
      workersDev: !prod,
    }).pipe(RemovalPolicy.retain(prod))

    return { url: site.url }
  }),
)
