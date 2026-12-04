# Pull request and release gates

Changes to `main` require a PR with **PR Checks** passing. Record relevant local
test results in the PR and resolve review conversations before merging.

GitHub runs a single required job on every pull request into `main`. It
validates Markdown encoding and runs SwiftFormat, XcodeGen drift and package-pin
checks, release-tooling self-tests, and configuration checks for code and
configuration changes. PRs that change only Markdown or `Design/` use the
Markdown checks alone.

Xcode Cloud's **Gus PR Tests** is the only hosted macOS PR build and test
workflow. Its required Test action builds the app and runs the macOS `PR`
plan, including the repository policy and SwiftUI boundary suites. The test
build hook verifies arm64-only executables and rejects Xcode-recorded build
warnings and errors. Confirm this workflow passed before merging code or
configuration changes. Its file filters skip Markdown-only and `Design/`-only
changes, so the Cloud status stays outside GitHub's required-check list.

Simulator builds and tests, fixture-backed UI tests and device checks run
locally. The on-device model diagnostic requires a ready local model.

## Local qualification

Run macOS tests natively on a local Apple Silicon Mac with
`platform=macOS,arch=arm64`. Run iOS/iPadOS, tvOS, visionOS and watchOS
simulator builds and tests locally, one simulator at a time. Follow the
[generic simulator reuse policy](../local-validation.md#reuse-existing-simulators).
See the [local guide](../local-validation.md).
Retain exact source, compiled-input, artifact, native test-identity and raw-log
provenance outside Git. Existing results keep their original revision/artifact labels;
reuse requires an explicit unchanged-source scope, not a claim that they were rerun.
Requalify affected behavior when source changes or unresolved failures require it.
Record checks that need unavailable hardware or entitlements as unverified.

The warning-free and Apple Silicon policies remain mandatory. Do not suppress build
or tool diagnostics, weaken architecture/concurrency settings, or substitute a passing
older run for the intended candidate. Native macOS unit-host signing retains its
sandbox/network entitlements; distribution signatures remain a separate gate.

## Native archives and distribution

Release qualification combines exact-candidate local test evidence, the current
PR checks, and separately authorized native archives. Verify archive source,
architecture, complete signatures/profiles, raw diagnostics and export/upload outcomes.
App Store Connect processing, beta-group association and actual tester installation
are distinct acceptance steps; no release availability follows from compilation alone.

Cloud archive actions may be used only after explicit authorization and configuration
review. Preserve the global `XCODE_XCCONFIG_FILE` architecture override for compilation
and the normal warning/signing gates. A saved workflow or API template is not evidence
of current successful execution.

## Cloud workflow boundaries

Xcode Cloud workflow settings live in Xcode or App Store Connect. Restrict
Editing is enabled for all three Gus workflows. **Gus PR Tests** runs one
required macOS Test action.

Both distribution workflows start manually from `main`. Each runs clean
archives for iOS, macOS, tvOS, and visionOS and distributes them to the Gus
Internal group:

- **Gus Internal TestFlight** uses **TestFlight (Internal Testing Only)** for
  routine internal beta builds.
- **Gus Release Candidate** uses **App Store Connect** for candidates eligible
  for external TestFlight or App Store submission. Qualify the exact candidate
  with internal testers first, then add it to an external group manually in
  App Store Connect and submit it for TestFlight App Review when required.

All three workflows use the shared, locked `XCODE_XCCONFIG_FILE` variable and
the `Gus Toolchain` alias. The pre-build hook rejects simulator actions and
non-macOS builds and tests. The archive hooks use the two distribution workflow
IDs for Private Cloud Compute signing and signed-export verification.

## Authorized hosted simulator-discovery exception

See the [warning policy](warning-policy.md#authorized-hosted-simulator-discovery-exception)
for the exact hosted native macOS exception. It authorizes no simulator work.

## Cloud project and package recovery

Keep the generated shared project, scheme and package pins in the repository.
Check them locally by running `SWIFT_DETERMINISTIC_HASHING=1 xcodegen generate` and confirm `git status` shows no further project changes. For a dependency
wizard failure, verify the real repository, shared scheme, toolchain and pinned
package graph before escalating through Apple’s supported connection or support
path. A repository connection alone does not establish that Cloud can fetch
packages and archive the intended project. Do not publish a package-free project,
force automatic dependency resolution, or grant unnecessary repository access
to work around onboarding. See [API preparation](app-store-connect.md#api-access-and-cloud-workflow-discovery) for read-only
workflow inspection and [signing](signing-capabilities.md) for distribution setup.
