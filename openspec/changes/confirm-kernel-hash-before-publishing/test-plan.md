The shared slice, file ownership, merge order and checked facts are in
`openspec/changes/reuse-built-kernels/test-plan.md`.

# B2. confirm-kernel-hash-before-publishing

## Interfaces

**`scripts/confirm-kernel.sh DESCRIPTION COMMIT SITE_URL`**

- Environment: `GH_TOKEN`, `GITHUB_REPOSITORY`, `SUBSTITUTE_PUBLIC_KEY` (default as above), `KERNEL_BUILD_CORES`.
- stdout on success only, exactly two lines: `nar_hash=sha256:<52 characters>` and `source=site|pull-request|build`.

| Exit | Meaning |
|---|---|
| 0 | Confirmed |
| 1 | Bad input, or no confirmation possible (compilation failed, or gave another path) |
| 3 | Hashes differ. stderr names the store path, both hashes and the source |

| Source, in order | Confirms | Exit 3 | Next source |
|---|---|---|---|
| 1. Site narinfo (`curl` with timeouts and size limit), checked with `substitute-narinfo.scm verify` | Valid signature, same path and hash | Valid signature, same path, other hash | Anything else |
| 2. `gh api` for runs of `kernel-build.yml` with this `head_sha`, `event=pull_request`, `status=success`; then `gh run download ID -R REPO -n kernel`, all under `timeout` | Same path and hash | Same path, other hash, in **any** run examined | API error, no run, expired artifact, invalid or different-path description |
| 3. `guix build --substitute-urls="https://bordeaux.guix.gnu.org https://ci.guix.gnu.org" -L "$repo/channel" linux-thinkpad-p14s-gen1-amd`, then `guix hash -S nar` | Equal | Different | None: exit 1 |

- Source 2 checks `head_sha`, `event`, `status`, `conclusion` and `path` again in the answer. It examines up to five runs. One difference outweighs any match.
- `COMMIT` must equal the description's `commit`. It is an argument, and `guix` comes from PATH, so both later changes can call the script unchanged.

**`scripts/make-substitute-site.sh`**: the arguments stay the same. New **required** environment variable `SUBSTITUTE_CONFIRMED_HASH`, checked right after the description is validated and before the key is used. Missing, malformed or different: refuse. A variable instead of a fifth argument keeps CI-T178 valid and lets reuse merge first.

**`kernel-build.yml`**

- Job `confirm` between `build` and `publish`: `needs: build`; `if: github.ref == 'refs/heads/master'`; 90 minutes; permissions exactly `contents: read` and `actions: read`; output `nar_hash: ${{ steps.confirm.outputs.nar_hash }}`.
- Its steps: checkout (`github.sha`), Install Guix, download artifact `kernel`, then step `confirm` with `GH_TOKEN: ${{ github.token }}` and `run: scripts/confirm-kernel.sh "$RUNNER_TEMP/kernel/kernel.json" "$GITHUB_SHA" <site URL> >>"$GITHUB_OUTPUT"`.
- `publish`: `needs: [build, confirm]`, its `if` unchanged. The key step's `env` gains `SUBSTITUTE_CONFIRMED_HASH: ${{ needs.confirm.outputs.nar_hash }}`.

## Files owned

- `scripts/confirm-kernel.sh`; the confirmation check in `scripts/make-substitute-site.sh`
- `tests/unit/confirm-kernel.bats`, `tests/unit/confirmed-hash.bats`, `tests/unit/workflows-confirm.bats`, `tests/integration/confirm-kernel.bats`, `tests/fixtures/confirm-kernel/**` (its own `gh` stub)
- `confirm` job, `publish` edits and one path filter line of `kernel-build.yml`
- `docs/ci.md`: a new `confirm` bullet and the `publish` bullet. `docs/substitutes.md`: "What you trust" only

**Existing fixture modified:** `ss_run_script` in `tests/fixtures/substitute-site/common.bash`. It sets `SUBSTITUTE_CONFIRMED_HASH` to the description's `nar_hash`, or a well-formed dummy if there is none. `SS_CONFIRMED` overrides it and `none` leaves it unset. All existing cases then keep their meaning.

## Cases

| ID | Level | Pri | Asserts | Why |
|---|---|---|---|---|
| CI-T240 | Unit | must | Site has path and hash with a valid signature: `source=site`, no `gh` call, no build | Republishing is cheap |
| CI-T241 | Unit | must | Site validly signs another hash for the path: exit 3, both hashes named, no `gh` call, no build | **A difference is final** |
| CI-T242 | Unit | must | Site narinfo missing, timing out, with a bad signature (equal or different hash), of another path, or with a second `NarHash` line: goes to source 2 | Unsigned data neither confirms nor blocks |
| CI-T243 | Unit | must | Pull request artifact equal: `source=pull-request`, no build | Usual case |
| CI-T244 | Unit | must | Pull request artifact differs: exit 3, both hashes named, **no build** | **A difference is final** |
| CI-T245 | Unit | must | Two runs, one equal and one different, in either order: exit 3 | A retry cannot hide it |
| CI-T246 | Unit | must | API error, timeout, invalid JSON, no run, expired artifact, failed download: builds | Falls to the next source |
| CI-T247 | Unit | must | The answer holds a run with another commit, event `push`, another workflow, or a conclusion other than success: its artifact is not downloaded; builds | Does not trust the query filter |
| CI-T248 | Unit | must | Artifact names another store path, or its description is malformed: builds | Not evidence |
| CI-T249 | Unit | must | Own build equal: `source=build`. The logged command has exactly the two official servers, an absolute `-L` and the cores option | Independent build |
| CI-T250 | Unit | must | Own build differs: exit 3, one build only | No retry |
| CI-T251 | Unit | must | Build fails, prints another path, or the hash command fails or prints garbage: exit 1, empty stdout | Fails closed |
| CI-T252 | Unit | must | Description missing, malformed, of another package or commit; bad COMMIT or URL: exit 1, nothing called | Input check |
| CI-T253 | Unit | must | stdout is empty on every nonzero exit, and exactly two lines on success | It feeds `GITHUB_OUTPUT` |
| CI-T254 | Unit | should | Every `curl` has both timeouts. A hanging `gh` is cut off | Network rule |
| CI-T255 | Unit | must | Site script with the equal hash: signs | D2 |
| CI-T256 | Unit | must | With a different one: refused, both named, signer not called, no OUT_DIR | **Another hash is never signed** |
| CI-T257 | Unit | must | Unset, empty, malformed, wrong length, or with an extra line: refused, signer not called | Fails closed if a job output is lost |
| CI-T258 | Integration | must | Description and confirmed hash agree but the archive holds another nar: refused | Ties the hash to the bytes |
| CI-T259 | Integration | must | Site made with a real key and served on loopback: confirmed. With another public key: source 2 is tried | Real signature |
| CI-T260 | Integration | should | `guix hash -S nar` of a small item, in the script's form, equals `export-kernel.sh`'s `nar_hash` | The compared formats agree |
| CI-T261 | Unit (workflow) | must | `confirm`: the exact `if`, `needs`, permissions and 90 minutes; no secret, environment or `continue-on-error`; no `always()` | Holds no key |
| CI-T262 | Unit (workflow) | must | `confirm` checks out `github.sha`, installs Guix, downloads `kernel`, then runs the script. It uses no cache action, `reuse-kernel.sh` or `verify.sh` | Its build must be separate |
| CI-T263 | Unit (workflow) | must | `publish` needs both jobs, with its `if` unchanged | A failed or skipped `confirm` stops it |
| CI-T264 | Unit (workflow) | must | The key step gets the variable from exactly `needs.confirm.outputs.nar_hash`, which maps to the `confirm` step. No other workflow line sets it | The hash cannot come from `build` |
| CI-T265 | Unit (workflow) | must | Run in the sandbox: the `confirm` step appends the script's lines to `GITHUB_OUTPUT` and fails when the script exits 1 or 3 | No masked status |
| CI-T266 | Unit (workflow) | must | No `workflow_dispatch` input exists, and no workflow mentions an override | D4 |
| CI-T267 | Unit (workflow) | must | `scripts/confirm-kernel.sh` starts the workflow, for both events | Path filter |
| CI-T268 | Unit | must | One listed run cannot be read, another agrees: the build decides (final review) | An unread run may differ |
| CI-T269 | Unit | should | stderr names a pull request run that could not be read | The reason for the third compilation |
| CI-T277 | Unit | must | More than five runs listed: never confirmed by them; a difference in the first five still blocks | Same |
| CI-T275 | GitHub-only | must | Merged new kernel: `source=pull-request`, no third compilation. Record hashes and times | Task 3.1 |
| CI-T276 | GitHub-only | must | Throwaway branch without `publish`, hash altered: the run fails with both hashes | Task 3.2 |

**Not tested:** two equal but wrong builds (out of scope); a real 90-minute confirming compilation, unless it occurs. The pull request's `nar_hash` is taken as stated, without recomputing its archive: a false one can only block, because the bytes signed are those of `master`.

