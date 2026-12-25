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
- A kernel update needs no compilation on the laptop.
- Nobody can make the laptop accept a kernel by controlling GitHub alone, without
  the maintainer signing it.

**Non-Goals:**
- A general substitute server (Cuirass, `guix publish` on a host).
- Proving that GitHub's machines built the kernel honestly (see D3).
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

### D2. The artifact is a nar and a description

After the build, a script writes the store item as a nar compressed with zstd, and
a JSON description. The artifact is kept 14 days. It is not signed: `guix archive
--export` would sign with a key generated on the runner, which means nothing.

### D3. The maintainer signs on the laptop

| Option | Work per update | A GitHub compromise gives a trusted kernel |
|---|---|---|
| Key as a GitHub secret | none | yes, at once |
| Key in a GitHub environment with approval | one click | yes, for whoever controls the account |
| **Key on the laptop** | one command | only if the maintainer signs the altered build |

The third is chosen. Authorizing a key in Guix is not limited to one package: its
holder can provide any store item, so a key held by GitHub would put the whole
system in GitHub's hands. It also keeps the existing rule that workflows use no
secrets.

What this does not solve: signing proves which run made the kernel, not that the
runner was honest. A local rebuild with the same hash would show it, if the kernel
builds reproducibly. Task 1.1 measures that. If it does, `docs/substitutes.md`
recommends an occasional comparison; if not, it states the limit.

The key pair is made with `guix archive --generate-key` into a chosen location, or
its equivalent, never replacing `/etc/guix/signing-key.*`. The private key is
readable only by its owner, with an offline backup.

### D4. GitHub Pages in its own repository

The site is static: `nix-cache-info`, one `.narinfo` per kernel and the archives.
It lives in `horellana/guix-substitutes`, served by Pages.

- GitHub Releases answers with redirects, which the metadata lookup does not
  follow.
- A branch of this repository would add the archives to a repository that
  `guix pull` clones.
- A host running `guix publish` is one more machine to maintain.

The site keeps the last three kernels (about 90 MB; Pages allows 1 GB) and is
published as a single commit that replaces the previous one, so the repository
does not grow. That force push is limited to this repository, and the kernels can
be published again from a build.

### D5. Metadata comes from Guix's own code

The signing script uses Guix's modules for the archive hash, the metadata format
and the signature, instead of formatting them by hand. The tests make Guix read
the result, with a throwaway key and a local HTTP server.

### D6. The laptop's Guix must compute the same path

A substitute is used only if the store path matches. Different Guix revisions
often give the same path, but an update of the compiler or another build input
changes it. The script therefore compares the path the laptop computes before
signing, and the documentation shows `guix build -n` before a reconfigure. When
they differ, the options are to bump `ci/channels.lock` to the laptop's revision
and build again, or to compile locally.

### D7. The system configuration changes by hand

The URL and public key go into `guix-configuration` in the maintainer's system
configuration, as nonguix's are today. That file is in another repository, so this
change documents the edit and does not make it.

## Risks / Trade-offs

- [The runner builds an altered kernel] -> signing does not detect it; compare
  with a local build when the bytes are reproducible (D3).
- [The signing key leaks] -> its holder could provide any package, but must also
  control the published site or the connection. Remove the key from the
  configuration, reconfigure and rotate.
- [The laptop's malware signs a kernel] -> the user already has passwordless
  `sudo`, so the key adds no access an attacker there would not have.
- [Pages is down] -> metadata lookups fail and Guix builds; a download that fails
  halfway may need `--fallback`.
- [The runner is slower or its image changes] -> four times the measured time as
  timeout, and local builds keep working.
- [Pull request and `master` build the same commit twice] -> accepted: about 25
  minutes on free runners, and only `master` builds can be signed.
- [CI does not boot the kernel] -> run `vm-a` and `vm-b` on the laptop against the
  downloaded kernel, then the smoke check after installing it.

## Migration Plan

1. Merge the workflow; it builds and uploads, and nothing else changes.
2. Create the site repository and the key, then sign and publish one kernel.
3. Add the URL and key to the system configuration and reconfigure.

Rollback: remove the URL and key from the configuration and reconfigure; the
laptop compiles again. Removing the workflow and the site affects nothing else.
