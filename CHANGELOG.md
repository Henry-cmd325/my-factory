# Changelog

All notable changes to this project are documented here. Entries are generated from [Conventional Commits](https://www.conventionalcommits.org/) and follow [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

## [0.2.2] - 2026-12-02

### Changed

- `property-testing` and `vertical-slice`: model-based HTTP properties share one reference model per aggregate (`tests/<App>.Api.Tests/Models/`), which returns the status the API must answer and never calls the domain. Inventory run 4: cycle counts changed how the Stock endpoints answer, so two properties held copies of the Stock rules.

## [0.2.1] - 2026-12-01

### Changed

- `vertical-slice` requires FastSharp 1.0.0-beta.18, which fixes both problems found in inventory run 3: `MapFastSharpEndpoints()` maps the application assembly under `WebApplicationFactory`, and the generated registry no longer clashes (CS0436) with the HTTP test project. Both workarounds are removed from the skill. Checked in inventory-lab: 111 tests and the Native AOT publish pass without them.

## [0.2.0] - 2026-12-01

### Changed

- `vertical-slice` uses FastSharp 1.0.0-beta.17 (AOT-clean): one endpoint group per area, slices implement `IEndpoint`, and `Program.cs` calls `MapFastSharpEndpoints()` instead of mapping each slice by hand. Paging types live in the project, because `FastSharp.Models` is retired.
- `docker` replaces `db/init.sql` with forward-only SQL migrations applied by a `migrate` service (inventory run 2: `init.sql` never reaches an existing database).
- `domain-modeling` and `vertical-slice` state one status-code rule: bad input is 400, a conflict with the current state is 409 (inventory run 2 had to guess for "release more than reserved").
- `property-testing`: a model-based property grows when an operation is added, and a property may change only when a requirement changes its rule, in its own commit, listed in the PR (inventory run 2).
- The skills README explains how cloud and non-interactive sessions install the plugin, and the `AGENTS.md` fallback when it does not load (inventory run 2).

### Added

- `vertical-slice`: query slices (reads by id and paged lists) and a note that duplicated store queries are intended (inventory run 2).
- `domain-modeling`: what to do when a requirement changes an existing rule (inventory run 2).
- `docker`: fixes for sandboxes where Docker is not running, sits behind a TLS-inspecting proxy, or hits the Docker Hub rate limit (inventory runs 1 to 3).
- `vertical-slice`, from inventory run 3: always pass `typeof(Program).Assembly` to `MapFastSharpEndpoints`, remove FastSharp's generator from the HTTP test project, put types shared by an area next to its group, parse route ids instead of constraining them, and save a command that changes two aggregates in one transaction. The 400 vs 409 question now means the same resource: a request it can never accept is 400.

## [0.1.0] - 2026-11-30

### Changed

- Skills updated with inventory run 1 findings: plain Npgsql instead of Dapper.AOT, Native AOT publish as the real AOT check, parse all input before loading, HTTP model-based properties, tested error messages, and Stryker's `mtp` runner for xUnit v3.

### Added

- Claude Code plugin marketplace (`.claude-plugin/`): projects install the skills as the `factory` plugin, pinned to a release tag, instead of copying them.
- First factory skills from the inventory experiment: `domain-modeling`, `vertical-slice`, `property-testing`, `mutation-testing` and `docker`.
- Repository skeleton: README with the factory vision, agent rules, and a placeholder for skills.
- Apache 2.0 license.
