# 0013 — Native CI conventions

Status: accepted on 2026-12-04.

## Context

GitHub CI ran four checks from one workflow. A Python classifier decided whether
the macOS build ran, a Ruby checker policed the workflow file, and Python wrappers
checked project drift, icons, CarPlay configuration and warnings. Xcode Cloud rules
lived in a hook allowlist. The required-check ruleset was disabled, so none of it
was enforced.

## Decision

- **GitHub Actions:** one required job, **PR Checks**, reports on every PR.
  Markdown-only and `Design/`-only PRs take the Markdown path. Code and
  configuration changes also receive SwiftFormat, XcodeGen drift, package-pin,
  plist, entitlement, icon, and offline tooling validation.
- **Xcode Cloud:** **Gus PR Tests** runs the single required macOS Test action
  for code and configuration PRs. It builds the app, checks the build result
  and arm64 executables, and runs the macOS `PR` plan, including the SwiftUI
  boundary suite. Simulator builds and tests run locally.
- **Distribution:** **Gus Internal TestFlight** and **Gus Release Candidate**
  start manually from `main`. They use distinct archive audiences and share
  signing checks. External promotion is manual from a qualified release
  candidate. See the [pipeline policy](../AppStore/pipeline-policy.md).

## Consequences

- Docs-only and Design-only PRs report a required check without waiting for
  Xcode Cloud. The main ruleset requires GitHub's PR Checks only. Confirm
  Gus PR Tests success before merging code or configuration changes.
- Each qualifying PR compiles in Xcode Cloud once. GitHub checks source and
  configuration without building the app.
- Cloud's test build guard reads recorded Xcode diagnostics and verifies the
  app's executables are arm64 only. Local release validation also checks raw
  build and export logs.
- Release eligibility is chosen at archive time. An internal-only build must
  be replaced by a release-candidate build for external distribution.
