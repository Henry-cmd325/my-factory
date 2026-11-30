# Changelog

All notable changes to this project are documented here. Entries are generated from [Conventional Commits](https://www.conventionalcommits.org/) and follow [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

## [0.1.0] - 2026-11-30

### Changed

- Skills updated with inventory run 1 findings: plain Npgsql instead of Dapper.AOT, Native AOT publish as the real AOT check, parse all input before loading, HTTP model-based properties, tested error messages, and Stryker's `mtp` runner for xUnit v3.

### Added

- Claude Code plugin marketplace (`.claude-plugin/`): projects install the skills as the `factory` plugin, pinned to a release tag, instead of copying them.
- First factory skills from the inventory experiment: `domain-modeling`, `vertical-slice`, `property-testing`, `mutation-testing` and `docker`.
- Repository skeleton: README with the factory vision, agent rules, and a placeholder for skills.
- Apache 2.0 license.
