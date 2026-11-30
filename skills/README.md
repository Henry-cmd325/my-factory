# Factory skills

Skills tell coding agents how code must be written in a factory project. Each skill is a folder with a `SKILL.md`: rules to follow, and the checks that prove them.

| Skill | Covers | Status |
| --- | --- | --- |
| [`domain-modeling`](domain-modeling/SKILL.md) | Requirements to C# domain classes, every rule as a guard | First version (inventory run 1) |
| [`vertical-slice`](vertical-slice/SKILL.md) | AOT-safe slice anatomy on Clean Architecture + VSA, Minimal APIs | First version (inventory run 1) |
| [`property-testing`](property-testing/SKILL.md) | CsCheck properties for every domain rule, saved seeds | First version (inventory run 1) |
| [`mutation-testing`](mutation-testing/SKILL.md) | Stryker.NET, reading survivors, tiers | First version (inventory run 1) |
| [`docker`](docker/SKILL.md) | App, database and checks in Docker Compose | First version (inventory run 1) |
| `fastsharp` | Modules and endpoints with FastSharp | Waiting for an AOT-clean FastSharp release |
| `ui-testing` | Agent UI exploration turned into Playwright scripts | Not started (needs a frontend) |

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
      "source": { "source": "github", "repo": "Henry-cmd325/my-factory", "ref": "v0.1.0" }
    }
  },
  "enabledPlugins": {
    "factory@my-factory": true
  }
}
```

After trusting the folder, Claude Code offers to install the plugin. Or run `claude plugin install factory@my-factory --scope project`. The skills appear as `factory:domain-modeling`, `factory:vertical-slice`, and so on.

To move a project to a newer factory, change `ref` to the new tag and note it in the project's experiment log.

Other agents read the same `SKILL.md` files, for example with the Skills CLI: `npx skills add Henry-cmd325/my-factory`.

## Releasing a new factory version

1. Merge the skill changes to `main` (Conventional Commits, with what the experiment showed).
2. Bump `version` in `.claude-plugin/plugin.json`.
3. Tag `main` as `v<version>` and push the tag.
