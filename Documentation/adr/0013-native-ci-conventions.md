# 0013 — Native CI conventions

Status: accepted on 2026-12-04.

## Context

GitHub CI ran four checks from one workflow. A Python classifier decided whether
the macOS build ran, a Ruby checker policed the workflow file, and Python wrappers
checked project drift, icons, CarPlay configuration and warnings. Xcode Cloud rules
lived in a hook allowlist. The required-check ruleset was disabled, so none of it
was enforced.

## Decision

Use each platform's own mechanisms and remove the `Scripts/` directory over time:

- **GitHub Actions:** one workflow file per check. Lint and Docs and Config run on
  every PR and are the required checks. Build macOS uses `paths-ignore` for Markdown
  and `Design/`, so any other path builds. It is not required, because a workflow
  skipped by a path filter leaves a required check pending. Checks are inline
  workflow steps that use the tools on the runner (`xcodegen`, `git diff`,
  `plutil`, `jq`, `sips`, `xcresulttool`, `lipo`).
- **Xcode Cloud:** a Gus PR Tests workflow runs the macOS `PR` test plan on pull
  requests, skipped for Markdown and `Design/` changes. Workflow configuration
  (start conditions, Files and Folders conditions, test plans, Restrict Editing)
  defines what runs. `ci_scripts/` keeps only what Xcode Cloud needs at its fixed
  hook points, including the pre-build allowlist that keeps simulator work local.
- **Tests:** policy checks that read the repository become Swift tests in test plans.
- **Local tooling:** only the fixture and demo servers stay, as local test aids.

## Consequences

- PRs that change only Markdown or `Design/` skip the macOS build.
- A failing Build macOS doesn't technically block a merge. Merging while it is red
  or still running is against policy.
- The warning gate reads Xcode's recorded issues from the result bundle instead of
  scanning raw logs, so a tool that prints `warning:` without Xcode recording an
  issue is no longer caught in CI.
- The Xcode Cloud hooks lose their offline tests (`test-cloud-bootstrap.py`).
- Nothing automatically blocks a new workflow file from adding simulator builds or
  tests in GitHub CI; review covers that.
