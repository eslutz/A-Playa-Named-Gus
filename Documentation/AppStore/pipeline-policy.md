# Pull request and release gates

Changes to `main` require a PR with the **Lint** and **Docs and Config** checks
passing, and **Build macOS** passing whenever it runs. Record relevant local test
results in the PR. Keep conversations resolved and the intended source revision
explicit before merging.
This is project policy. Verify live branch protection and required-check
configuration separately; workflow YAML does not establish remote enforcement.

GitHub CI uses one workflow file per check, each running on PRs targeting main
with read-only repository permissions and cancellation of superseded runs:

| Workflow | Runs | Required |
| --- | --- | --- |
| `lint.yml` (**Lint**) | Every PR | Yes |
| `docs.yml` (**Docs and Config**) | Every PR | Yes |
| `build-macos.yml` (**Build macOS**) | Unless every changed file is Markdown or under `Design/` (`paths-ignore`) | No |

Build macOS checks that the tracked project matches `project.yml`, compiles natively
for Apple Silicon macOS, fails on any warning in the result bundle, and checks that
every executable is arm64 only. It can't be a required check: GitHub leaves a required
check pending when path filters skip its workflow. Don't merge while it is failing or
still running. All workflows skip downloading `Design/`, which no check reads.

Xcode Cloud's **Gus PR Tests** workflow runs the macOS `PR` test plan
(`Tests/TestPlans/PR.xctestplan`, the macOS unit tests including the repository
policy tests) on pull requests into `main`. Its Files and Folders condition skips
PRs that change only Markdown or `Design/`. Simulator builds and tests, fixture-backed
UI tests and device checks run locally.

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

Xcode Cloud workflows are configured in Xcode or App Store Connect, not in the
repository, so Restrict Editing is on for each. **Gus PR Tests** has one macOS
Test action. **Gus TestFlight** starts manually from `main` and runs four clean
native archives. The archives use **TestFlight and App Store** deployment
preparation and go to the Gus Internal group. Promote a qualified build to an
external group manually in App Store Connect and submit it for TestFlight App
Review when required. Both workflows use the shared locked
`XCODE_XCCONFIG_FILE` variable. The Cloud pre-build hook rejects every
simulator action and every non-macOS build or test, but it doesn't replace inspecting
the live workflows; preserve
the global architecture override and use Apple’s `xrOS` identifier for visionOS.
Do not start the old Gus Validation workflow.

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
