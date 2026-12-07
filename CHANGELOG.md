# Changelog

All notable changes to this project are documented here. Entries are generated from [Conventional Commits](https://www.conventionalcommits.org/) and follow [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- `vertical-slice`: how a response evolves. Adding a field to an existing response is always allowed; removing, renaming or retyping one needs a new version (a new route next to the old one, after asking the human). A new field goes into the owning aggregate's reference model, and whole-body tests are updated with the value each one expects: no default parameter values and no partial assertions. A response contract test in the architecture tests compares an append-only snapshot (`Contracts/responses.txt`) with the fields `AppJsonContext` serializes and fails when one is removed, renamed or retyped; the PR tier checks that no snapshot line was deleted. Inventory run 4 wanted a "being counted" flag on the stock response, and run 6 skipped stock transfers because locations need new fields on existing responses.
- `property-testing`: a new response field is asserted through the aggregate's reference model.

## [0.4.0] - 2026-12-03

### Added

- `domain-modeling` and `vertical-slice`: interim rule for one request that changes many aggregates. With one service and one database, one transaction is allowed only when the business needs all-or-nothing; the deciding aggregate checks every other one (`internal Check<Operation>`) before it changes any, a documented maximum per request is a guard, the store loads them in one batch query and updates them in a fixed key order so requests cannot deadlock. Sagas only across service boundaries. Worked example: inventory run 6, sales orders with up to 50 lines. Marked interim until the DDD decisions for model-driven engineering are reviewed.
- `vertical-slice`: `NpgsqlSlimDataSourceBuilder` has no array types, so `= ANY($1)` fails at run time; use one parameter per value (or `EnableArrays()`), and skip the query for an empty list (inventory run 6).
- `property-testing`: a fixed limit gets its exact edge on every run, from the generator or an example test; a survivor in unchanged code means the property only sometimes reaches the edge (inventory run 6: `Gen.Int[0, 53]` missed the 50-line limit in some runs).

## [0.3.0] - 2026-12-03

### Changed

- `domain-modeling` and `vertical-slice`: 400 or 409 is decided by the cause, on the resource that holds the rule, never by the slice. Worked example from inventory run 5: a quantity too large on its own is 400; stock on hand plus the quantity passing the maximum is 409, for receipts and adjustments alike (run 1 answered 400 for receipts, run 5 answered 409 for adjustments). A missing thing named in the request body is 400 or 409, never 404.
- `vertical-slice`: one shared mapping from error types to status codes (`Infrastructure/ProblemMapping.cs`), with architecture tests that every domain error is listed, only plain `DomainException` is 400, and no slice builds its own 400 or 409.
- `vertical-slice`: HTTP tests cap each test host's connection pool and never assert totals over a shared table; concurrency tests accept a lost race; required JSON numbers are `int?` (inventory run 4 gaps).
- `domain-modeling`: when one aggregate's rule decides what happens to another, it may call an `internal` method of the other in the domain (inventory run 5, stock adjustments).

### Added

- `property-testing`: state-dependent edges are generated as picks ("exactly available", "one more") resolved against the model at run time. Inventory run 5: a planted "release exactly everything reserved" bug was caught in 6 of 10 HTTP property runs with picks, 2 of 10 without.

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
