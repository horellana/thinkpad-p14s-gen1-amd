# Design

## Context

Guix identifies a build by its store path, which is known in about a second without
building (`scripts/lib/expected-kernel.scm`). The CI Guix trusts only the official
servers. `verify.sh --from build --to post-build` works on whatever `guix build`
returns, compiled or downloaded.

## Goals / Non-Goals

**Goals:** no compilation when the store path is already available; the checks run
unchanged; nothing a pull request can write ends up signed.

**Non-Goals:** faster compilation; sharing kernels between pull requests.

## Decisions

### D1. The published kernel comes through Guix itself

Before the build, a step authorizes `keys/substitutes.pub` on the runner and asks the
daemon to get this one store path from the site. It never compiles, and any failure
means "not available". `verify.sh` then runs as today with the official servers only:
`guix build` finds the kernel in the store or compiles it.

The site is not added to the URLs of the build itself: a download that breaks halfway
would fail the build, and the site would be asked for every other package. Whether the
item arrived is asked of the daemon, because `guix build STORE-PATH` exits 0 even when
no substitute exists.

This key is authorized only in `kernel-build`, not in `ci/setup-guix.sh`, so the
other workflows keep trusting only the official servers. A pull request that
replaces the public key affects only its own run, which publishes nothing.

Alternative: look for the narinfo in a script and skip the build. Rejected: it
repeats what Guix does and would also skip `post-build`.

### D2. Pull request kernels are stored with `actions/cache`

The exported archive and description are stored under a key with the store path's
hash. GitHub limits a cache written by a pull request run to that pull request.

On a hit, the job checks the archive against its description, signs it with a key
pair made on the runner for that job, lays it out with `make-substitute-site.sh`
in a local directory and serves it on 127.0.0.1 for the same step as in D1. So there is
one path into the store, and `verify.sh` runs as always. The daemon refuses `file://`
URLs from a client (checked on 2026-12-25), hence the local server.

Alternatives: an artifact of the earlier run (needs `actions: read` and a search);
skipping the checks on a hit (a changed check would not run).

### D3. `master` neither restores nor stores

The cache steps run only for `pull_request` events. What is signed therefore was
compiled on `master` or was already signed. A kernel new to `master` still costs
one compilation there, which `confirm-kernel-hash-before-publishing` uses as an
independent second build.

### D4. `publish` always runs on `master`

With the kernel downloaded, a run takes a few minutes, so republishing the same
kernel is cheap. It also lets a change of the site's format or page go live without
a compilation.

## Risks / Trade-offs

- [The CI Guix trusts our key for any package] -> the site is last in the list and
  holds only kernels; its holder can already publish a kernel.
- [After a key rotation the old signatures do not verify] -> the kernel is compiled
  again: once by `build` and, unless a pull request run of that commit still has its
  kernel, once more by `confirm`.
- [A stored kernel that cannot be used is not replaced] -> that pull request compiles
  on every run until the entry is deleted (`docs/ci.md`) or evicted.
- [GitHub evicts caches after 7 days without use or above 10 GB] -> one more
  compilation. An entry is about 30 MB.

## Migration Plan

Archive `build-kernel-in-ci` before this change. Rollback: remove the cache steps,
the key authorization and the URL; the job compiles every time again.
