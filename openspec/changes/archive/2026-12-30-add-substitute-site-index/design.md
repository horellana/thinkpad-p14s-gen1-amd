# Design

## Context

`make-substitute-site.sh` builds the whole site in a temporary directory and has, at
the end, a verified narinfo for each kernel it keeps. A deployment replaces the
site.

## Goals / Non-Goals

**Goals:** a page that cannot disagree with the site; readable on a phone and
without styles.

**Non-Goals:** a site generator or a second deployment.

## Decisions

### D1. Written by the site script from the site's own files

After the kernels are chosen, a helper writes `index.html` from their narinfos, the
new kernel's description, `keys/substitutes.pub` and a template with a few inline
style rules. If it fails, nothing is published, as with any other step.

Version, store path, hash and size come from narinfos whose signature and format the
script already checked; the helper also escapes every value. The commit is known
only for the newest kernel, because the narinfo has none. `kernels.json` keeps its
format: adding the commit there would mean trusting unsigned data of the live site.

Alternative: a static page in the repository. Rejected: its kernel list would be out
of date after each publication.

### D2. The configuration fragment is the documented one

The page shows the short form and links to `docs/substitutes.md` for the rest. A
test compares the URL and the order of the servers in both, so they do not drift.

### D3. The signing step stays as small as possible

The page is written after signing, by a process that does not get the key file's
path.

## Risks / Trade-offs

- [More code in the job that holds the key] -> no new dependency, and D3.
- [The page invites others to trust the key] -> the warning comes first and says that
  the kernel is made for one laptop model.
- [Pages may serve an old page for some minutes] -> harmless; Guix does not read it.

## Migration Plan

It goes live with the next publication. With `reuse-built-kernels` that takes a few
minutes; without it, a compilation. Rollback: remove the helper and publish again.
