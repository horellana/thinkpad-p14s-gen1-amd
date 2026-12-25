The shared slice, file ownership, merge order and checked facts are in
`openspec/changes/reuse-built-kernels/test-plan.md`.

# B3. skip-tests-already-passed-on-master

## Interfaces

**`scripts/commit-already-tested.sh WORKFLOW_FILE COMMIT`**: prints exactly `true` or `false`, always exits 0, reason on stderr. Environment: `GH_TOKEN`, `GITHUB_REPOSITORY`.

- One call under `timeout 60`: `gh api "repos/$GITHUB_REPOSITORY/actions/workflows/$WORKFLOW_FILE/runs?event=pull_request&head_sha=$COMMIT&status=success&per_page=20"`.
- `true` only if some run in the answer has this `head_sha`, event `pull_request`, status `completed`, conclusion `success` and path `.github/workflows/$WORKFLOW_FILE`.

**`ci.yml`**

- `authenticate`: job permissions exactly `contents: read` and `actions: read`; output `tested: ${{ steps.lookup.outputs.tested }}`.
- Last step, id `lookup`: `if: github.event_name == 'push'`; `continue-on-error: true`; `GH_TOKEN: ${{ github.token }}`; `run: echo "tested=$(scripts/commit-already-tested.sh ci.yml "$GITHUB_SHA")" >>"$GITHUB_OUTPUT"`.
- `unit`, `integration`, `slow`: `if: needs.authenticate.outputs.tested != 'true'`. Without a status function GitHub still requires `authenticate` to succeed.

## Files owned

`scripts/commit-already-tested.sh`, `.github/workflows/ci.yml`, `tests/unit/commit-already-tested.bats`, `tests/unit/workflows-skip.bats`, `tests/fixtures/commit-already-tested/**` (its own `gh` stub), the `ci.yml` bullet of `docs/ci.md`. Existing tests modified: none.

## Cases

| ID | Level | Pri | Asserts | Why |
|---|---|---|---|---|
| CI-T284 | Unit | must | One passed pull request run of this commit: `true`. The request names repository, workflow, event and commit | Contract |
| CI-T285 | Unit | must | Failed, cancelled, timed out, skipped, in progress, null conclusion: `false`, even if the API returns them | **Doubt runs the tests** |
| CI-T286 | Unit | must | Run of another commit, event `push`, or another workflow file: `false` | D2 |
| CI-T287 | Unit | must | No run: `false`. A failed and a passed run of the same commit: `true` | Boundary |
| CI-T288 | Unit | must | API error, timeout, empty answer, HTML, JSON of another shape, `true` as the whole answer: `false`, exit 0 | Unexpected answers |
| CI-T289 | Unit | must | Missing or malformed arguments or repository, or no `gh`: `false`, exit 0, no request | Never fails the job |
| CI-T290 | Unit (workflow) | must | `authenticate` has no `if`. Its authentication step has no `if` or `continue-on-error` | Every commit is authenticated |
| CI-T291 | Unit (workflow) | must | `lookup` comes after authentication and runs only on push. Permissions and output are exactly as above | |
| CI-T292 | Unit (workflow) | must | The three jobs have exactly the condition above. No other job or step reads `tested` | Only `true` skips |
| CI-T293 | Unit (workflow) | must | The step, run in the sandbox: script prints `true` gives `tested=true`. Script missing, crashing or printing nothing: not `true`, and the step succeeds | Wiring fails open to tests |
| CI-T294 | Unit (workflow) | should | `ci.yml` has no `workflow_dispatch` input or variable that forces a skip | |
| CI-T297 | GitHub-only | must | Fast-forward merge: three jobs skipped, `authenticate` ran. Record the run | Task 3.1 |
| CI-T298 | GitHub-only | must | Push without a pull request run: everything runs. Record the run | Task 3.1 |

**Not tested:** GitHub's evaluation of `if`; whether skipped jobs satisfy branch rules (accepted in the design); flaky passes.

