# Kernel substitutes

CI builds `linux-thinkpad-p14s-gen1-amd`, signs it and publishes it as a Guix
substitute, so that the laptop downloads the kernel instead of compiling it.
Spec and design: `openspec/changes/build-kernel-in-ci/`.

Status on 2026-12-25: in use. The laptop runs a kernel published this way
(`docs/results/first-substitute.md`). See "What was run" at the end.

## What CI does

The workflow is `.github/workflows/kernel-build.yml` (see `docs/ci.md`). It
starts on a change that can affect the kernel, and by hand.
`.github/workflows/kernel-update.yml` also publishes to the same site, with the
same environment and key, for the automatic updates
(`docs/kernel-updates.md`; not run on GitHub yet).

On a pull request, the `build` job gets the kernel (from the site, from an
earlier run of the pull request, or by compiling it), runs `post-build` and
uploads it as the artifact `kernel`, kept for 14 days. Nothing is signed or
published.

On `master` (a push, or a manual run there), the `confirm` job looks for a
second build of the kernel with the same hash, and the `publish` job runs only if
it found one. `publish` authenticates the commit, checks the archive against its
description, signs it and deploys the site to GitHub Pages:
<https://horellana.github.io/thinkpad-p14s-gen1-amd>

The site holds:

- `nix-cache-info`;
- one `<hash>.narinfo` per kernel, signed;
- the archives, `nar/<sha256>.nar.zst`, about 30 MB each;
- `kernels.json`, the list of published kernels, newest first;
- `index.html`, a page for a person who opens the site. It lists the kernels
  (version, store path, content hash and download size), names a commit that
  gives the newest one, and shows the URL, the public key, how to use them and what the
  key lets its holder do. The publish job writes it from the site's own files.

It holds up to three kernels. The publish job copies the previous ones from the
live site. It drops one that does not verify with the current public key. If it
cannot read the live site, it publishes only the new kernel.

Only the kernel is published. The initrd and the rest of the system are built
or downloaded as before.

## What you trust

The signature proves that the holder of the private key signed this store path
with this content. It does not prove that the content was built from the source
in this repository, or that GitHub's machines built it honestly.

CI signs a kernel only if a second build, made in another job or run, gave the
same content hash for the same store path, or if the site already offers that
path with that hash (see "The second build" in `docs/ci.md`). A difference stops
the publication.

Two equal builds do not prove that the kernel is good. Both can have:

- the same source, from the same commit;
- the same compiler and other build inputs;
- the same runner image on GitHub;
- this repository, whose workflow and scripts make both builds and compare them;
- the same GitHub account, which controls all of it.

A fault or an attack in any of these gives two equal hashes. One kernel built in
CI was also the same, byte for byte, as the one built on the laptop
(`docs/results/kernel-reproducibility.md`); CI does not compare with the laptop.

Authorizing a key in Guix is not limited to one package. Its holder can provide
any store item, which the laptop may then install and run as root.

The key is a GitHub secret. Whoever controls this repository or the
maintainer's GitHub account therefore controls the key. Use two-factor
authentication on that account.

The publish job computes the store path that the authenticated commit yields and
signs only that one. This stops a bad build job from getting another package, or
another version, signed. It does not prove that the content is right, and it does
not stop someone who can change the workflow or the script. The Guix that does
this comes from the CI image, pinned by digest in `ci/image.lock`.

## Setup by the maintainer

Do this once, before the workflow reaches `master`. The publish job fails until it
is done. Worse, GitHub creates a missing environment by itself when a job names
it, without any branch restriction. A key stored there could be read from any
branch of the repository. Check the restriction before step 4, even if the
environment already exists.

1. In the repository settings, under Pages, set the source to "GitHub Actions".
2. Under Environments, create the environment `substitutes`. Restrict its
   deployment branches to `master`.
3. Create a key pair made only for this. Do not use `/etc/guix/signing-key.*`
   or the key that signs commits.

   Run these commands as your normal user, from the repository root. They write
   the pair to a new private directory in `$XDG_RUNTIME_DIR`, which is in
   memory.

   ```sh
   dir=$(mktemp -d "${XDG_RUNTIME_DIR:?}/substitute-key.XXXXXX")
   cat >"$dir/keygen.scm" <<'EOF'
   (use-modules (gcrypt pk-crypto))
   (define pair
     (generate-key
      (string->canonical-sexp
       "(genkey (ecdsa (curve Ed25519) (flags rfc6979)))")))
   (define (write-key file part)
     (call-with-output-file file
       (lambda (port)
         (display (canonical-sexp->string (find-sexp-token pair part)) port))))
   (umask #o077)
   (define dir (cadr (command-line)))
   (write-key (string-append dir "/substitutes.sec") 'private-key)
   (write-key (string-append dir "/substitutes.pub") 'public-key)
   EOF
   guix repl -- "$dir/keygen.scm" "$dir"
   ```

4. Store the private key, keep the public key and delete the directory:

   ```sh
   gh secret set SUBSTITUTE_SIGNING_KEY --env substitutes < "$dir/substitutes.sec"
   cp "$dir/substitutes.pub" keys/substitutes.pub
   rm -r "$dir"
   ```

   Keep no other copy of the private key. A lost key is replaced by a new one
   (see "Rotating the key").
5. Commit `keys/substitutes.pub` with a signed commit. The first time, put it in
   the pull request that adds the workflow; later, push it to `master`.
6. Publish. Merging the pull request that adds the workflow publishes the first
   kernel. Later, a change to the public key alone does not start the workflow, so
   start it by hand: Actions tab, "kernel-build", "Run workflow" on `master`.

Do not use `guix archive --generate-key` for this. It needs root and writes to
`GUIX_CONFIGURATION_DIRECTORY`, which is `/etc/guix` when unset, where the
machine's own key is.

## On the laptop

Copy `keys/substitutes.pub` next to your system configuration, as
`thinkpad-substitutes.pub`. In the configuration, define it (a relative
`local-file` is looked up next to the file that names it):

```scheme
(define thinkpad-kernel-key
  (local-file "thinkpad-substitutes.pub"))
```

Then add the URL and the key to the `guix-configuration` that already lists
nonguix's:

```scheme
(guix-service-type config =>
                   (guix-configuration
                    (inherit config)
                    ;; ... your other fields ...
                    (substitute-urls
                     (append
                      (list "https://substitutes.nonguix.org")
                      %default-substitute-urls
                      ;; Last: Guix takes the first server that has an item.
                      (list "https://horellana.github.io/thinkpad-p14s-gen1-amd")))
                    (authorized-keys
                     (append
                      (list nonguix-key thinkpad-kernel-key)
                      %default-authorized-guix-keys))))
```

The order matters: with this site last, the official servers are asked first and
what they offer is taken from them. This limits a stolen key but does not make it
harmless: this site could still serve what they do not have, or anything while they
are down.

Reconfigure. The running `guix-daemon` keeps its old URL list until it is
restarted: reboot, or run `sudo herd restart guix-daemon` when nothing is
building.

Do this before the kernel update you want to download. A reconfigure that adds
the key and also changes the kernel would compile the kernel first. That also
happens without a new version, if your Guix is newer than the one that built the
running system and the kernel's path changed in between. To add only the key, use
the revisions of the running system:

```sh
sudo guix time-machine -C /run/current-system/channels.scm -- \
  system reconfigure YOUR-CONFIG.scm
```

### Will it be downloaded?

Run this before a reconfigure, after `guix pull`:

```sh
guix build -n linux-thinkpad-p14s-gen1-amd
```

If you reconfigure through `guix time-machine -C channels.lock`, run the dry run
through it too:

```sh
guix time-machine -C channels.lock -- build -n linux-thinkpad-p14s-gen1-amd
```

- The kernel is listed under "would be downloaded": it will not be compiled.
- It is listed under "would be built": no substitute matches.
- Only the store path is printed: it is already in the store.

A substitute is used only if the store path is exactly the same. To see what
the site has:

```sh
url=https://horellana.github.io/thinkpad-p14s-gen1-amd
for h in $(curl -fsS "$url/kernels.json" | jq -r '.kernels[]'); do
  curl -fsS "$url/$h.narinfo" | command grep '^StorePath:'
done
```

If your version is listed with another hash, your Guix or channel commit
computes a different path, usually because the compiler or another build input
differs from the one in `ci/channels.lock`. Then either:

- bump `ci/channels.lock` to the laptop's Guix revision, following "Bumping a
  pin" in `docs/ci.md` (it needs a new CI image), and wait for CI to publish; or
- compile on the laptop, with `--cores=N` to use more than the daemon's
  default.

If the version is missing, CI has not published it: check the `kernel-build`
and `kernel-update` runs on `master`.

If the path matches and Guix still wants to build it, check that the key and
URL are in the running configuration. Guix also remembers a failed lookup for a
while, so a dry run made before the publish can hide it for some time.

## Rotating the key

Planned:

1. Create a new pair (setup step 3).
2. On the laptop, authorize the new public key next to the old one, and
   reconfigure.
3. Store the new private key, replace `keys/substitutes.pub` and delete the
   directory (setup steps 4 and 5).
4. Start the workflow by hand on `master` (setup step 6).
5. When the new kernel is on the site, remove the old key from the laptop's
   configuration and reconfigure.

After step 3 the site's kernels no longer verify, so step 4 compiles the kernel
again: once in `build` and, unless a pull request run of that commit still has
its kernel, once more in `confirm`.

The publish job drops kernels signed with the old key, so they leave the site
at that publish. Kernels already in the store stay there.

After a leak:

1. First remove the key from the laptop's configuration and reconfigure. Check
   with `sudo cat /etc/guix/acl` that it is gone.
2. Do not boot or roll back to a system generation that authorizes the old key:
   activating it authorizes the key again. Delete those generations if you do
   not need them.
3. If the GitHub account or repository was taken over, recover it before you
   put a new key there, and reconfigure from a commit you know.
4. Create a new pair, publish and authorize it, as in setup steps 3 to 6.

## Going back to local builds

Remove the URL and `thinkpad-kernel-key` from the configuration, reconfigure and
restart `guix-daemon`. The laptop compiles the kernel again.

To retire the feature, also delete the secret, both publishing workflows and the
site. The automatic updates cannot advance `master` without publishing.

## When the site is down

The lookup fails, and Guix builds the kernel locally. That takes much longer, so
run the dry run above first. If a download fails halfway, run the command again
later or add `--fallback` to build instead. This has not been tried against the
real site.

## What was run

- The key commands of setup step 3, with a scratch directory in place of
  `$XDG_RUNTIME_DIR`. `scripts/make-substitute-site.sh` then signed a small
  made-up artifact with that pair and accepted it. The pair was deleted.
- `guix archive --generate-key` as a normal user with
  `GUIX_CONFIGURATION_DIRECTORY` set to an empty directory: it failed with
  "chown: Operation not permitted".
- `guix build -n` with `-L` on a checkout where the kernel was already built: it
  printed only the store path.
- Setup steps 1 to 4, for real. The maintainer ran the key commands from a script
  equal to them. Afterwards the environment accepted only the branch `master`, and
  the secret was in that environment and not in the repository's secrets. Steps 1
  and 2 were done with `gh api`, not in the settings pages.

- The whole path from `publish` to a laptop running the downloaded kernel:
  `docs/results/first-substitute.md`.

Not run: the key rotation, going back to local builds, `--fallback`, the loop
that lists the site's kernels, and a run from another branch that asks for the
secret. The GitHub setting names were not checked against the current settings
pages. The `confirm` job and the page have been tested only locally; they have
not run on GitHub yet.

`tests/integration/substitute-site.bats` checks, with throwaway keys and a local
HTTP server, that `guix substitute` restores a kernel-named item from such a
site and refuses it with another key or altered content. It does not use the
system's daemon or authorized keys.
