# setup-xlings

A GitHub Action that installs [xlings](https://github.com/openxlings/xlings), the package manager and
environment tool, on Linux, macOS and Windows runners, puts it on `PATH`, and can install packages and keep
`~/.xlings` in the Actions cache.

```yaml
- uses: openxlings/setup-xlings@v1
- run: xlings --version
```

## Inputs

| Input | Default | Meaning |
|---|---|---|
| `version` | `latest` | xlings release, such as `2026.12.18.1` |
| `mirror` | `GLOBAL` | package mirror, `GLOBAL` or `CN` |
| `packages` | | packages to install; each line is one `xlings install` argument list, text after `#` is ignored |
| `update-index` | `false` | run `xlings update` after installing, so the package index is the newest |
| `add-to-path` | `true` | put xlings, and the executables of the packages installed, on `PATH` for the steps that follow |
| `cache` | `false` | keep `~/.xlings` in the Actions cache |
| `cache-key` | | text added to the cache key, to keep the caches of different jobs apart |
| `cache-save` | `true` | save the cache at the end of the job when the exact key was not restored; `false` only restores |

## Outputs

| Output | Meaning |
|---|---|
| `version` | the installed xlings release |
| `path` | the xlings executable itself, not a link to it, with forward slashes on Windows. A program that copies xlings takes this one, such as mcpp's `MCPP_VENDORED_XLINGS` |
| `home` | the xlings home directory |
| `cache-hit` | `true` when the cache was restored by its exact key |

## Compatibility

**What a workflow can rely on.** The inputs and outputs above, and what each one means. Within a major version
they only grow: an input or an output is not removed, renamed or given another meaning, no input is required,
and a default keeps what it meant. A new input arrives with a default that leaves a workflow that does not
name it as it was.

**What it cannot.** How the action installs xlings: which installer runs, where it comes from, what it falls
back to, how it retries, and what the cache holds. These change in any release without notice, because the
outputs above do not depend on them. A workflow that reads `~/.xlings` itself, or the log of a step, reads
something that is not promised.

**Choosing a reference.**

| Reference | Moves | Use it for |
|---|---|---|
| `@v1` | to each compatible release | a workflow that wants fixes without editing |
| `@v1.2.3` | never | a workflow that wants the same action every run |
| `@<commit sha>` | never | a workflow that audits what it runs |

`version: latest` follows the newest xlings release at the time of the run; a workflow that must not change
with xlings names a `version`.

A change that breaks a workflow that followed this page is a defect in the action, and is fixed in `v1`.

## Cache

`cache: true` keeps `~/.xlings` between runs. The key names the lineage of the cache, the operating system,
the architecture, the xlings release, a hash of `packages` and `cache-key`; when the exact key is absent the
newest cache of the same release is restored, and the packages missing from it are installed. The lineage is
part of the key so that a release of the action that changes what `~/.xlings` holds does not restore an older
cache into a layout it does not fit.

On a repository where a pull request would save a cache of its own, let one job write it and the others only
read it:

```yaml
- uses: openxlings/setup-xlings@v1
  with:
    cache: true
    cache-save: ${{ github.event_name == 'push' && github.ref == 'refs/heads/main' }}
```

## Examples

A pinned release with packages and a cache, on every host:

```yaml
jobs:
  build:
    strategy:
      matrix:
        os: [ubuntu-24.04, ubuntu-24.04-arm, macos-15, windows-2022]
    runs-on: ${{ matrix.os }}
    steps:
      - uses: actions/checkout@v4
      - uses: openxlings/setup-xlings@v1
        with:
          version: 2026.12.18.1
          cache: true
          packages: |
            xim:ninja@1.13.2-mcpp.1   # a comment
      - run: ninja --version
```

Give mcpp a newer xlings than the one its release ships, which it copies into its home:

```yaml
- id: xlings
  uses: openxlings/setup-xlings@v1
  with:
    version: 2026.12.18.1
- run: mcpp self init
  env:
    MCPP_VENDORED_XLINGS: ${{ steps.xlings.outputs.path }}
```

## Platforms

Linux (x86_64, aarch64), macOS (arm64) and Windows (x86_64) hosted runners. On Windows the steps run in Git Bash,
with its path conversion, whatever the workflow sets for its own steps (`MSYS_NO_PATHCONV`), and the installer
runs in PowerShell 7.

## Releasing

Push a tag `vX.Y.Z`; `.github/workflows/release.yml` moves `vX` to it. The action's own tests are
`.github/workflows/ci.yml`.

## License

Apache-2.0
