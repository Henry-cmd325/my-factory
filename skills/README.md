# Factory skills

Skills tell coding agents how code must be written in a factory project. Each skill is a folder with a `SKILL.md`: rules to follow, and the checks that prove them.

| Skill | Covers | Status |
| --- | --- | --- |
| [`domain-modeling`](domain-modeling/SKILL.md) | Requirements to C# domain classes, every rule as a guard; changing an old rule; 400 vs 409 by cause | Updated after inventory run 5 |
| [`vertical-slice`](vertical-slice/SKILL.md) | AOT-safe slices with FastSharp endpoint groups; commands, queries, paging, one status mapping, HTTP test isolation, evolving responses with a contract test | Updated after inventory runs 4 to 6, FastSharp 1.0.0-beta.18 |
| [`property-testing`](property-testing/SKILL.md) | CsCheck properties for every domain rule, state-dependent edges, saved seeds, growing and changing properties | Updated after inventory run 5 |
| [`mutation-testing`](mutation-testing/SKILL.md) | Stryker.NET, reading survivors, tiers | First version (inventory run 1) |
| [`docker`](docker/SKILL.md) | App, database, migrations and checks in Docker Compose | Updated after inventory run 2 |
| `ui-testing` | Agent UI exploration turned into Playwright scripts | Not started (needs a frontend) |

FastSharp has no separate factory skill: how factory projects use it is part of `vertical-slice`. FastSharp's own scaffolding skill (`npx skills add Henry-cmd325/FastSharp`) agrees with it and may be installed next to the factory.

## Order for a new feature

1. `domain-modeling`: write or change the domain classes and their guards.
2. `property-testing`: write properties for every guard.
3. `vertical-slice`: build the slice, its store and its HTTP tests.
4. `docker`: run the checks in Compose.
5. `mutation-testing`: measure the score and kill survivors.

## Using the skills in a project

my-factory is a Claude Code plugin marketplace with one plugin, `factory`, that holds these skills. Projects install it instead of copying the files, so there is one source of truth.

Add this to the project's `.claude/settings.json` (committed), pinned to a factory release tag:

```json
{
  "extraKnownMarketplaces": {
    "my-factory": {
      "source": { "source": "github", "repo": "Henry-cmd325/my-factory", "ref": "v0.2.2" }
    }
  },
  "enabledPlugins": {
    "factory@my-factory": true
  }
}
```

After trusting the folder, Claude Code offers to install the plugin. Or run `claude plugin install factory@my-factory --scope project`. The skills appear as `factory:domain-modeling`, `factory:vertical-slice`, and so on.

### Cloud and non-interactive sessions

Cloud sessions never show the install prompt, and a session that starts in a parent folder of the project does not read the project's `.claude/settings.json` (inventory run 2: the plugin did not load). Install the plugin from a setup script or at the start of the session:

```bash
claude plugin marketplace add Henry-cmd325/my-factory@v0.2.2
claude plugin install factory@my-factory
```

A setup script that installs once is cached with the environment, so a later pin change does not reach it (inventory run 5 loaded 0.2.1 while the pin said v0.2.2). For an environment that should always follow the newest release instead of a pin, use [`scripts/setup-latest-plugin.sh`](../scripts/setup-latest-plugin.sh) as its setup script: it resolves the highest `vX.Y.Z` tag at setup time and removes any installed copy before installing.

Every project also says in its `AGENTS.md` where to read the skills when they are not loaded, so an agent never works without them:

```markdown
Follow the factory skills (plugin `factory@my-factory`, tag in `.claude/settings.json`).
If no `factory:*` skills are loaded, read every `skills/*/SKILL.md` from
https://github.com/Henry-cmd325/my-factory/tree/<tag>/skills before writing code, and record in the experiment log that the plugin did not load.
```

To move a project to a newer factory, change `ref` to the new tag and note it in the project's experiment log.

Other agents read the same `SKILL.md` files, for example with the Skills CLI: `npx skills add Henry-cmd325/my-factory`.

## Releasing a new factory version

1. Merge the skill changes to `main` (Conventional Commits, with what the experiment showed).
2. Bump `version` in `.claude-plugin/plugin.json`.
3. Tag `main` as `v<version>` and push the tag.
