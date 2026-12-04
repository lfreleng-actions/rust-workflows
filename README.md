<!--
SPDX-License-Identifier: Apache-2.0
SPDX-FileCopyrightText: 2025 The Linux Foundation
-->

# 🦀 Rust Workflows

<!-- prettier-ignore-start -->
<!-- markdownlint-disable-next-line MD013 -->
[![Linux Foundation](https://img.shields.io/badge/Linux-Foundation-blue)](https://linuxfoundation.org/) [![Source Code](https://img.shields.io/badge/GitHub-100000?logo=github&logoColor=white&color=blue)](https://github.com/lfreleng-actions/rust-workflows) [![License](https://img.shields.io/badge/License-Apache_2.0-blue.svg)](https://opensource.org/licenses/Apache-2.0) [![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/lfreleng-actions/rust-workflows/badge)](https://scorecard.dev/viewer/?uri=github.com/lfreleng-actions/rust-workflows)
<!-- prettier-ignore-end -->

Reusable GitHub Actions workflows that build, test, audit, describe,
scan, release and publish Rust projects, in the Linux Foundation's
canonical pipeline shape. They compose the organisation's Rust actions
the way `python-workflows` composes the Python ones, with matching
input names wherever Rust has a counterpart.
[`docs/BRIEF.md`](docs/BRIEF.md) records the design and the reasons
behind it.

## Quick start

Copy a caller from [`examples/`](examples/) into your project's
`.github/workflows/`, replace the all-zero SHA with a release of this
repository, and uncomment the inputs you need:

<!-- markdownlint-disable MD013 -->

```yaml
jobs:
  build-test:
    permissions:
      contents: read
      pull-requests: read
      issues: read
    uses: lfreleng-actions/rust-workflows/.github/workflows/build-test.yaml@<sha>  # vX.Y.Z
    with:
      test_matrix: 'msrv'
      grype_remediation_window_start: '2026-10-30'  # the day you adopt it
```

<!-- markdownlint-enable MD013 -->

Every input is optional. A project with a `Cargo.toml` at its root, a
committed `Cargo.lock` and, optionally, a `rust-toolchain.toml` needs
none.

## Lanes

<!-- markdownlint-disable MD013 -->

| Workflow                                    | Purpose                                                        | Trigger             | Examples                                                       |
| ------------------------------------------- | -------------------------------------------------------------- | ------------------- | -------------------------------------------------------------- |
| `.github/workflows/build-test.yaml`         | Verify: build, test, audit, SBOM, Grype scan and optional CBOM | Pull request        | [`examples/build-test/`](examples/build-test/)                 |
| `.github/workflows/build-test-release.yaml` | Model A: tag-driven release, with opt-in crates.io publishing  | Release tag push    | [`examples/build-test-release/`](examples/build-test-release/) |
| `.github/workflows/merge.yaml`              | Model B: merge-driven, release-file triggered publishing       | Merge to `main`     | [`examples/merge/`](examples/merge/)                           |
| `.github/workflows/rust-metadata.yaml`      | Internal: shared toolchain, matrix and lockfile resolution     | Called by the lanes | none                                                           |
| `.github/workflows/release-check.yaml`      | Internal: shared Model B release-file check                    | Called by the lanes | none                                                           |

<!-- markdownlint-enable MD013 -->

Each lane has a GitHub-native caller (`github.yaml`) and a
Gerrit-wrapped caller (`gerrit.yaml`). Jobs in `{ }` run concurrently;
`->` denotes sequence:

```text
Verify:   rust-metadata -> { check-release | build }
          build -> { tests | audit | sbom -> grype | cbom }

Release:  tag-validate -> rust-metadata -> build
            -> { audit | sbom -> grype } -> tests
            -> crate-verify -> attach-artefacts -> publish -> promote-release

Merge:    resolve-commit -> check-release -> rust-metadata -> build
            -> { tests | audit | sbom -> grype }
            -> crate-verify -> publish -> tag
```

### One toolchain per run

`rust-metadata` reads the project with `build-metadata-action` and
resolves one exact toolchain, which every job then uses:

- the `toolchain` input, when set, wins over the toolchain file;
- `rust-toolchain.toml` or `rust-toolchain` comes next;
- without either, the lane uses `stable`;
- a moving channel (`stable`, `beta`, `nightly`, or a minor such as
  `1.90`) resolves to the release it points at, such as `1.90.0` or
  `nightly-2026-10-08`, so a release landing mid-run can't give two
  jobs different compilers; the test legs resolve the same way;
- a path toolchain, a name no runner can install, or a toolchain file
  rustup rejects fails the run.

`test_matrix` picks the test legs: `project` (the project toolchain),
`msrv` (adds the declared `rust-version`, the default) or `full` (adds
recent stable minors and `stable`). `runners` adds platforms, for
example an `ubuntu-24.04-arm` leg; build and tests run once per entry.

### Lockfiles

The lanes use a committed `Cargo.lock` as is. Without one, the verify lane
resolves a lockfile once in `rust-metadata` and hands it to every job,
and the build, tests, audit and SBOM then read one dependency graph. The
release and merge lanes default `lockfile_required` to `true`: crates
publish with `--locked`, so a release without a lockfile fails at its
first job.

## Behavioural toggles

Every stage can switch off or turn advisory without forking a
workflow. The defaults gate; the inputs below relax them.

<!-- markdownlint-disable MD013 -->

| Input                                         | Lanes          | Default                                | Effect                                                                                                                                              |
| --------------------------------------------- | -------------- | -------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------- |
| `tests_enabled`                               | all            | `true`                                 | `false` skips the test jobs                                                                                                                         |
| `test_permit_fail`                            | all            | `false`                                | Report test failures without failing the job                                                                                                        |
| `audit_enabled`                               | all            | `true`                                 | `false` skips `cargo audit`                                                                                                                         |
| `audit_permit_fail`                           | all            | `false`                                | Report audit failures without failing the job                                                                                                       |
| `audit_ignore_vulns`, `audit_allow_list_path` | all            | `''`                                   | RUSTSEC advisories to ignore                                                                                                                        |
| `deny_enabled`, `deny_checks`                 | all            | `false`                                | Also run `cargo deny` checks                                                                                                                        |
| `sbom_enabled`                                | all            | `true`                                 | `false` skips the SBOM, and with it the Grype scan                                                                                                  |
| `sbom_include_dev`                            | all            | `false`                                | Include Cargo build-dependencies in the SBOM, marked `scope: excluded`; dev-dependencies stay out                                                   |
| `grype_enabled`                               | all            | `true`                                 | `false` skips the Grype scan but keeps the SBOM                                                                                                     |
| `grype_fail_on`                               | all            | `medium`                               | Lowest severity that fails the scan; `none` reports without gating                                                                                  |
| `grype_permit_fail`                           | all            | `false`                                | Report Grype findings without failing the job                                                                                                       |
| `grype_only_fixed`                            | all            | `true` on verify, otherwise `false`    | Report advisories that have no fix as warnings rather than gating                                                                                   |
| `grype_dependency_policy`                     | all            | `declared` on verify, otherwise `all`  | `declared` gates the crates the project declares and reports inherited ones as warnings                                                             |
| `grype_transitive_fail_on`                    | all            | `critical` on verify, otherwise `none` | Under `declared`, the lowest severity at which an inherited crate still gates                                                                       |
| `grype_bypass_repository`                     | all            | `''`                                   | `owner/name` holding the approved `cve-bypass` issues; empty reads the calling repository                                                           |
| `grype_gate_when`                             | verify         | `dependencies-changed`                 | Gates when the change touches a dependency file, and otherwise reports findings as warnings; `always` gates every scan                              |
| `grype_dependency_ecosystems`                 | verify         | `''`                                   | Comma-separated dependency file presets: `node`, `python`, `go`, `maven`, `gradle`, `rust`, `docker`; empty means all                               |
| `grype_dependency_patterns`                   | verify         | `''`                                   | Extra dependency file patterns, one per line, added to the presets                                                                                  |
| `grype_remediation_window_days`               | verify         | `14`                                   | Days a finding stays a warning after its fix became available, in a change that leaves the dependencies alone; empty turns the window off           |
| `grype_remediation_window_start`              | verify         | `''`                                   | `YYYY-MM-DD` floor for the window clock, such as the adoption day, so an existing backlog gets the full window                                      |
| `grype_cache_db`                              | verify         | `true`                                 | Grype database cache: `true`, `false`, or restore without saving                                                                                    |
| `cbom_enabled`                                | verify         | `false`                                | Advisory CBOM job; see [CBOM](#cbom)                                                                                                                |
| `cache`                                       | verify         | `false`                                | Cache `~/.cargo` and `target/`; the release and merge lanes never restore a cache                                                                   |
| `publish_enabled`                             | release, merge | `false`                                | Publish to crates.io through Trusted Publishing                                                                                                     |
| `version_source`                              | release        | `manifest`                             | `tag`: the tag sets the version, and `Cargo.toml` keeps `0.0.0` (see "Model A versions")                                                            |
| `dry_run`                                     | release, merge | `false`                                | Verify everything, publish and tag nothing                                                                                                          |
| `harden_runner_egress`                        | all            | `block`                                | `audit` logs egress instead of blocking it                                                                                                          |
| `harden_runner_allowlist`                     | all            | pinned organisation list               | Baseline egress allow-list; see [Runner hardening](#runner-hardening)                                                                               |
| `harden_runner_supplemental_allowlist`        | all            | `''`                                   | Extra allow-list merged with the baseline, not substituted for it                                                                                   |
| `harden_runner_supplemental_unpinned`         | all            | `false`                                | Let the supplemental list omit `@ref` and follow its default branch; the caller's organisation alone qualifies                                      |
| `harden_runner_extra_endpoints`               | all            | `''`                                   | Inline `host[:port]` entries merged into the allow-list, for a short-lived fix; see [Inline extra endpoints](#inline-extra-endpoints)               |

<!-- markdownlint-enable MD013 -->

The test, audit and Grype jobs of the verify lane also honour the
`NO_BLOCK_AUDIT_FAIL` repository variable: set it to `true` to make
them advisory across every caller without editing one. On the release
and merge lanes the variable relaxes the Grype scan alone. Callers
grant `issues: read`, which Grype needs to read approved `cve-bypass`
issues.

The Grype gate can tell the crates a project declares from those it
inherits, reading the Cargo graph in the SBOM. On the verify lane, by
default, a change that touches a dependency file gates on the crates
the project declares at `grype_fail_on` and on inherited crates at
`critical`. A change that leaves them alone reports findings as
warnings until a fix has been available for 14 days, then gates.
Advisories with no fix warn. An unresolvable change signal or
provenance still gates. Set
`grype_remediation_window_start` to the day you adopt the window, so
an existing backlog gets the full 14 days. To gate on every finding in
every pull request, as before, opt out:

```yaml
    with:
      grype_gate_when: 'always'
      grype_dependency_policy: 'all'
      grype_only_fixed: false
```

The `repository-metadata` job decides whether a change touched a
dependency file, through repository-metadata-action's
[dependency change detection](https://github.com/lfreleng-actions/repository-metadata-action#dependency-change-detection).
It compares a pull request with its base, a push with the commit
before it, and a Gerrit change with its parent, across the whole
repository. Every preset counts by default, so a `Dockerfile`,
`package.json` or `go.mod` beside the crate counts as well as
`Cargo.toml`, `Cargo.lock` and `.cargo/config*`. Narrow the presets
with `grype_dependency_ecosystems`, such as `rust`, or add paths with
`grype_dependency_patterns`. The check fails closed: a scheduled or
manual run, a checkout of another repository or ref, a missing base
commit, or a failed `repository-metadata` job leaves the verdict
unresolved, and Grype then gates every finding.

The release and merge lanes keep the full-set gate: every finding
gates, under the policy the caller chose, whatever changed. A project
can opt in there:

```yaml
    with:
      grype_dependency_policy: 'declared'
      # Optional: still gate an inherited crate at this severity
      grype_transitive_fail_on: 'high'
```

The action reads the graph from the JSON SBOM, so with
`sbom_format: xml` every finding counts as declared and gates.

With `grype_gate_when`, `grype_fail_on`, `grype_only_fixed` and
`grype_permit_fail` these cover the common cases, and maintainers can
approve a bypass for a single CVE through a `cve-bypass` issue, which
the action honours. Set `grype_bypass_repository` to read those issues
from one shared repository instead of the calling one.

Each lane's `gerrit-validate` job checks the `grype_*` inputs before
anything builds, by running grype-scan-action in its validation mode
with the same inputs the scan gets: the action checks them and stops,
installing no Grype and scanning nothing, so a typo fails in seconds
under the action's own rules. `grype_dependency_ecosystems` belongs
to repository-metadata-action and keeps a shell check there.

## Runner hardening

Every job hardens its runner with `harden-runner`, by default in
`block` mode, loading its egress allow-list through
[harden-runner-block-action](https://github.com/lfreleng-actions/harden-runner-block-action).
`harden_runner_allowlist` names the baseline: by default the
organisation list, pinned to a commit. A project that needs extra
endpoints, such as a package host its tests reach, names its own list
in `harden_runner_supplemental_allowlist`. Every job merges that list
with the baseline rather than substituting it, so the project keeps
following the organisation list and adds what it alone needs.

Both inputs take the action's `config` coordinate grammar; see
[pinned allow-list via config](https://github.com/lfreleng-actions/harden-runner-block-action#pinned-allow-list-via-config-git-sha-pinnable).
A pinned list names a ref:

<!-- markdownlint-disable MD013 -->

```yaml
    with:
      # yamllint disable-line rule:line-length
      harden_runner_supplemental_allowlist: 'my-org/my-repo//.github/harden-runner/allow_list.txt@<commit sha>'
```

<!-- markdownlint-enable MD013 -->

An unpinned list follows its repository's default branch, so the
project can change it without a pin bump in every caller:

```yaml
    with:
      harden_runner_supplemental_allowlist: '//'
      harden_runner_supplemental_unpinned: true
```

`//` reads the caller organisation's `.github` repository at its
default branch: `.github/harden-runner/<org>/allow_list.txt`, then
`.github/harden-runner/allow_list.txt`.

The action trusts an unpinned list from the caller's own organisation
and no other. The comparison is exact and case-sensitive, so `//`,
which takes the caller's organisation, is the form the action is least
apt to refuse. A list in any other organisation must name a ref, and
should name a commit SHA: the action accepts a branch or tag as
pinned, but a branch or tag can move and a commit cannot.

Naming a list makes every job depend on it: if the list can't load,
the job fails at once rather than at its first blocked connection. A
supplemental list with an empty `harden_runner_allowlist` fails the
run, since it extends a baseline and cannot replace one.

A run inside a fork takes the fork's owner as the organisation, so
there an unpinned list is missing (`//`) or refused as
cross-organisation. Pull requests from forks run as the base
repository, so this does not affect them. Projects whose contributors run the
lanes in their own forks should pin.

The five `harden_runner_*` inputs are the same in every `*-workflows`
repository.

### Inline extra endpoints

`harden_runner_extra_endpoints` is for emergencies: a job blocked by
one missing host gets a one-line fix in the caller's own workflow,
reviewed there, while the lasting change goes through review where it
belongs. A project's standing needs belong in its supplemental list,
and needs the whole organisation shares belong in the baseline; remove
the entry once that change lands. The input takes `host[:port]` tokens
separated by spaces or newlines, with `#` comments, so a block scalar
reads well:

```yaml
    with:
      harden_runner_extra_endpoints: |
        # Until my-org/.github adds it to the baseline
        downloads.example.org:443
```

Every job merges the entries into its allow-list, after any
supplemental list, and the lanes pass the value through unchanged. The
action checks each entry as it checks every other: a malformed token
fails the run, naming `extra_endpoints` and the token, and under its
default DNS policy the action drops an entry that does not resolve.
Every job logs the entries it adds. The job that writes the allow-list
summary (the nested `rust-metadata` in the verify and merge lanes,
`tag-validate` in the release lane) also lists them there and raises a
notice, so the stopgap stays visible. See
[inline extra endpoints](https://github.com/lfreleng-actions/harden-runner-block-action#inline-extra-endpoints).

### APT over HTTPS

GitHub's Ubuntu runners point APT at plain HTTP. When the caller sets
`setup_script`, each job that runs it (`build`, `tests` and, in the
release and merge lanes, `crate-verify`) first runs
[apt-https-enforce-action](https://github.com/lfreleng-actions/apt-https-enforce-action)
on a GitHub-hosted Linux runner. The action rewrites the APT sources
to HTTPS and refreshes the package indexes, so the script reaches the
package mirrors on port 443. A self-hosted runner keeps its operator's
sources, since a site mirror or caching proxy may serve HTTP alone,
and a job with no `setup_script` skips the step.

The organisation list opens port 443 to the arm64 mirror
(`ports.ubuntu.com`) from v0.19.0 and to the amd64 runner's first
mirror (`azure.archive.ubuntu.com`) from v0.23.1; the default
`harden_runner_allowlist` is newer than both. A caller that passes its
own baseline needs one that does the same.

The `APT_HTTP_FALLBACK` Actions variable, set on the calling
repository or its organisation, is the emergency switch: set to
`true`, it lets the action fall back to HTTP when the HTTPS update
fails, for example while a caller's allow-list still closes port 443
to a mirror. Unset it once HTTPS works again.

## Publishing to crates.io

Both release lanes publish inside the reusable workflow. crates.io
matches its trusted publishers against the OIDC `workflow_ref` claim,
which names the **caller's** workflow file, so the reusable workflow
can publish where PyPI's rules force the Python lanes to publish from
the caller. Before setting `publish_enabled: true`:

1. Create the publish environment (`publish_environment`, default
   `production`) **before** the first release, with a deployment rule:
   - Model A: a tag rule such as `v[0-9]*.[0-9]*.[0-9]*`;
   - Model B: the protected default branch.

   GitHub creates a missing environment, without protection rules, the
   first time a job names it.
2. On crates.io, add a trusted publisher for each crate, naming the
   repository, the **caller's** workflow filename and the environment.
   A project running both models registers two entries with two
   environments.
3. Optionally enable "Require trusted publishing" on crates.io, which
   then rejects API tokens.

The publish job alone holds a crates.io credential. It
runs no crate code: `crate-verify` compiles the packaged crates and
records their digests, and the publisher uploads nothing but archives
byte-identical to those. A re-run after a partial failure skips crates
already on crates.io with identical content.

Model A attaches the `.crate` files (checked against those digests),
binaries, SBOMs and a `SHA256SUMS` file to the GitHub release, with
build provenance attestations and Sigstore bundles (`attestations` and
`sigstore_sign`, both `true` by default). It publishes the crates
before it promotes the release, so a failed upload leaves a draft
rather than a release without its crates.

Keep one workflow per tag push: remove the `release.yaml` that
`actions-template` ships when a project adopts the release lane.

### Model A versions

The release tag names the version; `version_source` decides where the
crates carry it.

- `manifest` (the default): every publishable `Cargo.toml` already
  holds the tag's version, and the lane fails before compiling when
  one doesn't. Bump the manifests, merge, then tag.
- `tag`: every workspace member keeps the placeholder `0.0.0` in
  `Cargo.toml` and `Cargo.lock`, and tagging `v1.2.3` releases 1.2.3.
  The build, `crate-verify` and `publish` each write the version over
  the placeholder in their own checkout before compiling, through the
  `version` input of rust-build-action and rust-crate-publish-action,
  which rewrite the files identically, so the archives still match.
  Binaries embed the release version. The lane fails before compiling
  when a publishable crate carries anything but `0.0.0`.

  The SBOM names the project's own crates at the release version too,
  through sbom-action's `cargo_version`, which restores the files
  afterwards. The tests and audit read the checkout as committed, so a
  test of `CARGO_PKG_VERSION` sees `0.0.0`; the third-party
  dependencies the audit checks are the same either way.

### Model B release files

On a merge, the merge lane reads the YAML files (`.yaml` or `.yml`)
the merge adds directly under `releases/`; on a push, that covers
every commit the push added. Other files there, such as a README,
don't count. Add one file per release, holding the version every
published crate carries, as three numbers with no pre-release part:

```yaml
# releases/1.4.0.yaml
version: 1.4.0
```

The lane then verifies and, with `publish_enabled`, publishes that
version, and tags the merged commit `v1.4.0` (`create_tag`, default
`true`). Gerrit projects set `create_tag: false` and tag in Gerrit.
Merges without a release file still build, test, audit, scan and
dry-run the publish; their packaged crates stay a workflow artefact,
as crates.io has no snapshots.

The verify lane reads the same file on the pull request or Gerrit
patch set that adds it, through the check the merge lane runs, so a
file the merge would refuse fails review instead: a file YAML can't
parse, or that isn't one mapping with a single `version` key, two
files in one change, a name outside letters, digits, `.`, `_` and
`-`, a version that isn't a final `X.Y.Z`, or a
version the publishable crates don't carry, each crate named. A
`v<version>` tag that already exists is a warning there, whichever
commit it names, since the merged commit doesn't exist yet; the merge
lane refuses one on another commit. A change without a release file
passes with a note, so Model A projects lose nothing.

#### More than one project in a repository

A repository holding more than one Rust project calls each lane once per
project, with that project's `path_prefix` and its own
`artefact_suffix`. Two optional keys scope a release file to one of
those calls and name its tag:

```yaml
# releases/cli-1.2.0.yaml
project: crates/cli
version: 1.2.0
git_tag: cli-v1.2.0
```

- `project` names the directory of the project the file releases, as
  the lane call's `path_prefix` names it. The lanes compare the two
  after dropping any leading `./` and trailing `/`; `.` names the root
  project. It must be a relative path inside the repository, as a
  string, with no `..` component. A file without `project` applies to
  every call, so every project must carry its version.
- `git_tag` names the tag the merge creates, so projects can keep
  separate tag namespaces. It uses letters, digits, `.`, `_`, `-` and
  `/`, with no empty, `.`-led or `.lock`-ended component, and must end
  with the file's version: `cli-v1.2.0`, `cli/1.2.0` and `1.2.0` all
  qualify. Without it the tag is `v<version>`. The tag checks above
  apply to this name, and both lanes report it in their `tag` output,
  the merge lane on a dry run or with `create_tag: false` too.

Each call checks every release file the change adds, so a malformed
file fails every call, then reads the files naming its own project or
none. More than one such file fails the call: add one release file
per project per change. A file naming another project is not the
call's release, and the call reports it in a notice. The lanes cannot
know which calls exist, so a file whose `project` no lane call names
never releases; that notice, on every call, is the signal a reviewer
sees.

## Gerrit support

The workflows are Gerrit-aware: when a caller sets `gerrit_refspec`
they check out the change with `checkout-gerrit-change-action` instead
of `actions/checkout`. Voting and comments live in the `gerrit.yaml`
caller examples, never inside the reusable workflows, which need no
Gerrit secret.

On a change-merged dispatch the merge lane's `resolve-commit` job asks
Gerrit, not the mirror, for the commit that merged the change, and
every job checks out that commit. Forward `GERRIT_PATCHSET_REVISION`
as `gerrit_patchset_revision`, as `examples/merge/gerrit.yaml` does:
the lane then checks out the change itself when Gerrit fast-forwarded
it, or its merge commit, so a merge landing first can't hide this
one's release file. A revision missing from the branch, such as a
patch set that a rebase or cherry-pick replaced, fails the run.
Without the input the lane checks out the branch tip and emits a
notice (`docs/BRIEF.md` Q8).

## CBOM

`cbom-action` can't analyse Rust: CBOMkit and sonar-cryptography have
no Rust support yet. The verify lane's opt-in `cbom`
job scans any Java, Python or Go sources a Rust project also carries,
such as Python bindings, and skips a pure Rust project. It's advisory
and never fails the run. Don't set `cbom_languages` to `rust`; the lane
rejects it.

## Linting

The lanes don't lint. Linting runs through the organisation's linting
workflow and
[standalone-linting-action](https://github.com/lfreleng-actions/standalone-linting-action),
which prepares the project's Rust toolchain for `cargo fmt` and
`cargo clippy` hooks declared as `language: system` in
`.pre-commit-config.yaml`.

## Building blocks

<!-- markdownlint-disable MD013 -->

| Stage    | Action                                                                                     |
| -------- | ------------------------------------------------------------------------------------------ |
| Metadata | [build-metadata-action](https://github.com/lfreleng-actions/build-metadata-action)         |
| Build    | [rust-build-action](https://github.com/lfreleng-actions/rust-build-action)                 |
| Test     | [rust-test-action](https://github.com/lfreleng-actions/rust-test-action)                   |
| Audit    | [rust-audit-action](https://github.com/lfreleng-actions/rust-audit-action)                 |
| SBOM     | [sbom-action](https://github.com/lfreleng-actions/sbom-action)                             |
| Scan     | [grype-scan-action](https://github.com/lfreleng-actions/grype-scan-action)                 |
| CBOM     | [cbom-action](https://github.com/lfreleng-actions/cbom-action)                             |
| Publish  | [rust-crate-publish-action](https://github.com/lfreleng-actions/rust-crate-publish-action) |

<!-- markdownlint-enable MD013 -->

## GitHub CLI telemetry

The release and merge lanes shell out to `gh`, which posts usage
events to `cafe.github.com` unless told otherwise. Both set
`GH_TELEMETRY: 'false'`: no step needs that endpoint, a blocked call
adds noise under harden-runner's `block` policy, and allowing it would
widen egress across the organisation. A workflow-level `env:` block
does not cross the `workflow_call` boundary, so a caller that adds its
own `gh` jobs sets it too.

## Testing

[`.github/workflows/testing.yaml`](.github/workflows/testing.yaml)
calls the lanes by self-repository path
(`uses: $/.github/workflows/build-test.yaml`), which resolves this
repository at the commit already running, against
[test-rust-project](https://github.com/lfreleng-actions/test-rust-project):

- the verify lane against the root crate and each fixture variant
  (`workspace`, `no-lockfile`, `msrv`, `dependencies`, `native`,
  `features`), across two platforms for the root crate;
- the verify lane's release-file check on the commit that adds
  `releases/workspace-0.1.0.yaml`, plus the check's own script against
  scratch repositories and that fixture commit, covering each refusal;
- the release lane as a dry run on the signed tag `v0.1.1`;
- the merge lane as a dry run, on a commit without a release file;
- the merge lane's release path as a dry run, on a commit that adds
  `releases/workspace-0.1.0.yaml` for the `workspace` variant;
- a static check that every `harden-runner-block-action` step in the
  five reusable workflows merges the supplemental allow-list and the
  inline extra endpoints, that every nested call forwards all three
  hardening inputs, and that every reference to the action names the
  same commit;
- the verify lane in `block` mode with the baseline and supplemental
  allow-lists inverted, so the jobs that fetch toolchains and crates
  fail unless the supplemental list reaches them;
- the verify lane in `block` mode on a baseline without the crates.io
  hosts, which the call adds as inline extra endpoints, so build and
  tests of the `dependencies` variant fail unless the entries reach
  them;
- a final job that inspects the artefacts the lanes left behind and
  the merge calls' outputs.

Nobody can take a crates.io version back, so the publish path itself
runs in test-rust-project's own releases.
