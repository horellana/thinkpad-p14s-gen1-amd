# Is the kernel reproducible?

Yes, for the one version compared, 7.3.11 (GCC 14.3.0), on 2026-12-25: the kernel
built by GitHub Actions and the one built on the laptop are the same, byte for
byte.

| | GitHub Actions | Laptop |
|---|---|---|
| Machine | hosted runner, `ubuntu-24.04` | ThinkPad P14s Gen 1 AMD |
| Guix commit | `b79e740c8be882966bd0f28f3ca0bed50a14d27f` | `732d2f372cb0e27c3214d467846c7b3fe947c5be` |
| Nar hash (`sha256`) | `0gfy0g8w8jb04a9g1hp3jpshdz5qkl5qiygfpg6fjjjnmx6l1kjm` | the same |
| Nar size | 39,644,432 bytes | the same |
| Store path | `ais4q9nn50cwwghkw0n8hl7y4p2bzjg8-...` | `66839ljc6ddi606n430iq0gscisyadhb-...` |

The GitHub kernel is the artifact `kernel` of run 51792953473. Its hash was
recomputed from the downloaded archive. The laptop's is `guix hash -S nar` of the
local store item.

The two were not built from exactly the same derivation. The recipes differed in
one file, see below.

## Why the store paths differed

A store path depends on the recipe, not on the content. Guix downloads a
substitute only if the path matches, so the laptop would have compiled this
kernel again.

Of the 46 inputs, two differed: `7.3-x86_64.conf` and the builder that names it.
That file is the generic linux-libre configuration, which the package inherited
and did not use: its `configure` phase is replaced by one that uses this
repository's defconfig. Guix commit `2e3104e7e3` (2026-12-19, "Enable EROFS
compression") changed it.

The package no longer inherits that file. With this change both Guix commits give
the store path `8z3q2lida9f87xhh2bkdh8xqxfq089c6-...`. GitHub built it in run
51797150117, again with the nar hash above.

A change to the compiler or to another tool of the recipe still changes the path.
Then `ci/channels.lock` has to follow the laptop's Guix (`docs/ci.md`).

## What this does not show

One version was compared, built twice on GitHub and once on the laptop. Another
version or compiler may behave differently.
