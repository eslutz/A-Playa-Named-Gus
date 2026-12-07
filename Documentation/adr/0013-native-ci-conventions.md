# 0013 — Native CI conventions

Status: accepted on 2026-12-04 and revised on 2026-12-07.

## Context

Gus used GitHub Actions for static PR checks and Xcode Cloud for PR unit tests
and distribution. Moving PR unit tests into GitHub Actions keeps all PR checks
under the same required status and reserves Cloud builds for releases.

## Decision

- **GitHub Actions** reports **PR Checks** on every PR. Markdown-only and
  `Design/`-only PRs take the Markdown path. Code and configuration changes
  run SwiftFormat, Semgrep, SwiftLint quality rules, project and configuration
  validation, and the arm64 macOS `PR` unit test plan.
- **Local validation** covers affected platforms, simulator builds and tests,
  fixture-backed UI tests, and device checks that need local hardware.
- **Xcode Cloud** runs the manual **Gus Internal TestFlight** and **Gus Release
  Candidate** archive workflows from `main`. Archive audiences remain distinct,
  and promotion to external TestFlight is manual. See the
  [pipeline policy](../AppStore/pipeline-policy.md).

## Consequences

- GitHub's required check waits for the macOS unit job on qualifying PRs.
  The job verifies raw build diagnostics, Xcode-recorded diagnostics, and arm64
  executables. Markdown and Design changes require no macOS runner.
- The retired Cloud PR test workflow stays disabled with its build history.
- Release eligibility is chosen at archive time. External distribution requires
  an App Store-eligible release-candidate build.
