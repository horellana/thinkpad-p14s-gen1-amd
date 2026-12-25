# Design

## Context

See `proposal.md` for motivation. Facts that shape the approach:

- Run 51730611897 (2026-12-25, one run, GCC, 7.3.6): build 1316 s, `post-build`
  11 s, on 4 vCPU (Intel Xeon 6975P-C) with 16 GB of RAM. Peak memory is unknown:
  the spike timed the Guix client, not the daemon.
- That run and the laptop computed the same store path (`82az2dif...-7.3.6`) with
  different Guix revisions. The path is computed from the inputs, so this does not
  show that the two builds have the same bytes.
- The kernel refers to no other store item. It takes 38 MiB, and about 30 MB as a
  tar compressed with `zstd -10`.
- When Guix looks up a substitute's metadata (`.narinfo`), any answer other than
  HTTP 200 is a miss (`handle-narinfo-response` in `guix/substitutes.scm`).
  Redirects are not followed.
- The laptop has one user, who is also the maintainer and the only expected
  consumer.

## Goals / Non-Goals

**Goals:**
- A kernel update needs no compilation on the laptop and no manual publishing.
- The signing key is out of reach of pull requests and of the build itself.

**Non-Goals:**
- A general substitute server (Cuirass, `guix publish` on a host).
- Proving that GitHub's machines built the kernel honestly (see D3).
- Protecting the laptop from someone who controls the GitHub repository or account.
- Fixing the spike's memory measurement, which matters for LTO.

## Decisions

### D1. A separate workflow, `kernel-build.yml`

It installs Guix with `ci/setup-guix.sh` and runs `scripts/verify.sh --from build
--to post-build`. Path filters keep documentation changes from building. The job
timeout is 90 minutes, about four times the measured time.

It is not a required check: with path filters GitHub would leave a required check
pending on pull requests that do not trigger it. The maintainer checks it before
merging a kernel change.

Alternatives: a job in `ci.yml` (every documentation push would build a kernel);
reusing `build-spike.yml` (a measurement that is green even when the build fails).

### D2. Build and publish are separate jobs

The `build` job has no secrets. It writes the store item as a nar compressed with
zstd and a JSON description, and uploads both as an artifact kept 14 days. The
`publish` job runs only on pushes to `master`, after `build`. It authenticates the
commit, checks the archive against its description, signs and deploys. It does not
run anything from the kernel it receives, so the key is never on a machine that
compiled code.

### D3. The signing key is a GitHub environment secret

The maintainer chose to keep the key in GitHub, so that an update needs no manual
step. The rejected alternative was a key kept on the laptop, with one command per
update.

The accepted consequence: authorizing a key in Guix is not limited to one package.
Its holder can provide any store item. Whoever controls the repository or the
maintainer's GitHub account can therefore sign and serve any package to the
laptop. Commit authentication in the job does not prevent it, because that person
can also change the workflow.

Measures that reduce the exposure:
- The job signs only the store path that the authenticated commit's package
  definition yields. It computes the path itself, without building, and refuses
  an item with references, which the kernel has none of.
- The secret belongs to an environment, `substitutes`, restricted to `master`, not
  to the whole repository. Pull requests and other branches do not receive it.
- Only the `publish` job may name it; `workflows.bats` enforces that.
- The key is written to a private temporary file, never passed as an argument or
  printed.
- It is a key pair made only for this, not the laptop's `/etc/guix/signing-key.*`
  or the commit key. The maintainer keeps no other copy: a lost key is replaced by
  a new one (see the rotation procedure).

A kernel that builds reproducibly could be compared with a local build. Task 1.1
measures that.

### D4. GitHub Pages of this repository, deployed from an artifact

The site is static: `nix-cache-info`, one `.narinfo` per kernel and the archives.
The `publish` job deploys it with GitHub's Pages actions, pinned by SHA. These need
`pages: write` and `id-token: write`, but no commit, branch or extra credential.

- GitHub Releases answers with redirects, which the metadata lookup does not
  follow.
- A branch of this repository would add the archives to a repository that
  `guix pull` clones.
- A second repository would need another credential in GitHub.
- A host running `guix publish` is one more machine to maintain.

A deployment replaces the whole site, so the job first downloads the previous
kernels from the live site and keeps the last three (about 90 MB; Pages allows
1 GB). An index, `kernels.json`, lists them, newest first; kernels are copied
unchanged, and one that the current public key does not verify is dropped. If it
cannot read them, it publishes only the new one. Publish jobs do not
run at the same time.

### D5. Metadata comes from Guix's own code

The signing script uses Guix's modules for the archive hash, the metadata format
and the signature, instead of formatting them by hand. The tests make Guix read
the result, with a throwaway key and a local HTTP server.

### D6. The laptop's Guix must compute the same path

A substitute is used only if the store path matches. Different Guix revisions
often give the same path, but an update of the compiler or another build input
changes it. The documentation shows `guix build -n` before a reconfigure. When the
paths differ, the options are to bump `ci/channels.lock` to the laptop's revision,
which builds and publishes again, or to compile locally.

### D7. The system configuration changes by hand

The URL and public key go into `guix-configuration` in the maintainer's system
configuration, as nonguix's are today. That file is in another repository, so this
change documents the edit and does not make it.

## Risks / Trade-offs

- [Someone takes over the GitHub account or repository] -> they can give the
  laptop any package as root. Accepted (D3). Two-factor authentication on GitHub
  matters more than before; to recover, remove the key from the configuration and
  reconfigure from a known commit.
- [An action used by `publish` is malicious] -> actions are pinned by SHA and kept
  to GitHub's own.
- [Pages is down] -> metadata lookups fail and Guix builds; a download that fails
  halfway may need `--fallback`.
- [The runner is slower or its image changes] -> four times the measured time as
  timeout, and local builds keep working.
- [Pull request and `master` build the same commit twice] -> accepted: about 25
  minutes on free runners, and only `master` builds are signed.
- [CI does not boot the kernel] -> run `vm-a` and `vm-b` on the laptop against the
  downloaded kernel, then the smoke check after installing it.

## Migration Plan

1. Create the key, the `substitutes` environment and Pages, before the merge: a
   job that names a missing environment makes GitHub create it unrestricted.
2. Merge the workflow; the first kernel change on `master`, or a manual run there,
   publishes a kernel.
3. Add the URL and key to the system configuration and reconfigure.

Rollback: remove the URL and key from the configuration and reconfigure; the
laptop compiles again. Then delete the secret,
the workflow and the site.
