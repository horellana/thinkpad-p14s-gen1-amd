The shared slice, file ownership, merge order and checked facts are in
`openspec/changes/reuse-built-kernels/test-plan.md`.

# B4. add-substitute-site-index

## Interfaces

**`scripts/lib/site-index.sh SITE_DIR DESCRIPTION PUBLIC_KEY SITE_URL`** prints the page on stdout. Exit 1 with a message otherwise.

- Template: `scripts/lib/site-index.html` (ASCII, and already covered by the filter `scripts/lib/**`).
- Tools: bash, jq (`@html`), sed. No Guix, so unit tests run the real helper.
- It takes the list from `SITE_DIR/kernels.json` and the facts from the narinfos. It checks every value again and has no fixed maximum, because a later change raises it to five.
- The page has no date, so equal input gives equal bytes.
- It is well-formed XML: `yq -p xml -o json` parses such a page, doctype included, so tests need no HTML parser.

| Element | Content |
|---|---|
| `<p id="warning">` | Comes before the key: the key's holder can provide any package; made for one laptop model, may not boot elsewhere |
| `<table id="kernels">`, `<tr class="kernel">` | `<td>` classes `version`, `store-path`, `nar-hash`, `size` (FileSize / 1,000,000, one decimal, `MB`) |
| `<code id="commit">` | Commit of the newest kernel only |
| `<code id="site-url">`, `<pre id="public-key">` | URL, contents of the key file |
| `<pre id="guix-configuration">` | Short form: `thinkpad-kernel-key`, `thinkpad-substitutes.pub`, `%default-substitute-urls`, then the site |
| `<pre id="dry-run">` | `guix build -n linux-thinkpad-p14s-gen1-amd` |

**Hooks in `make-substitute-site.sh`**

1. `keep_previous` also requires exactly one `NarHash` line matching `sha256:` and 52 characters. Otherwise it drops that kernel. Without this, an unsigned extra line would stop the publication or reach the page.
2. Right after `kernels.json` is written and before `filling=1`: `"$repo/scripts/lib/site-index.sh" "$site" "$description" "$public" "$site_url" >"$site/index.html" || die ...`.
3. `index.html` joins the cleanup list and the header comment.

## Files owned

- Helper and template; the three hooks
- `tests/unit/site-index.bats`, `tests/unit/site-index-hook.bats`, `tests/fixtures/site-index/**`
- `docs/substitutes.md`: only the list under "The site holds"

**Existing fixture modified:** `ss_assert_site` in `common.bash` expects `f index.html`.

## Cases

| ID | Level | Pri | Asserts | Why |
|---|---|---|---|---|
| CI-T300 | Unit | must | One kernel: one row with exact version, path, hash and size, plus the commit | Contract |
| CI-T301 | Unit | must | Three kernels, and five: rows in the order of `kernels.json`; the commit appears once | Exact list; later change |
| CI-T302 | Unit | must | Sizes 30005800, 49999, 50000 and 1 give `30.0`, `0.0`, `0.1` and `0.0 MB` | Rounding |
| CI-T303 | Unit | must | The page parses as XML and no `@NAME@` placeholder is left | |
| CI-T304 | Unit | must | Site URL and key file containing `<`, `>`, `&`, `"`, `'`: the parsed text equals the input and no element is added | Escaping |
| CI-T305 | Unit | must | No `script`, `link`, `img`, `iframe`, `object`, `form` or `base`; no `on*`, `src` or `style="url` attribute; no `@import` or `url(`; `href` only `https://` on `<a>` | **Self-contained** |
| CI-T306 | Unit | must | Narinfo with HTML in, or two lines of, any shown field; an unlisted file; a listed kernel without narinfo: exit 1 | **Nothing unvalidated** |
| CI-T307 | Unit | must | The warning comes before the key and names both risks. The page names the laptop and links the repository and `docs/substitutes.md` | Spec |
| CI-T308 | Unit | must | Page and `docs/substitutes.md` agree on URL, key file name, variable name and server order (nonguix removed from the document's list) | D2 |
| CI-T309 | Unit | must | The page's key equals `keys/substitutes.pub` when run with it | |
| CI-T310 | Unit | must | In a copied tree with a recording helper: neither its arguments nor its environment hold the key file's path or content, and it runs after signing | D3 |
| CI-T311 | Unit | must | Helper fails, also after partial output: nonzero, no OUT_DIR | Nothing published |
| CI-T312 | Unit | must | Real helper against a stub: all files except `index.html` are byte for byte equal | What Guix reads is unchanged |
| CI-T313 | Unit | must | A previous kernel with an extra unsigned `NarHash: <script>` line, or HTML in `kernels.json`: dropped with a warning, others kept, none of the text on the page | Spec scenario |
| CI-T314 | Unit | should | Two runs on the same input give identical pages | Republishing changes nothing |
| CI-T315 | Unit | should | The helper passes shellcheck (T69 does not cover `scripts/lib/`) and is executable | |
| CI-T320 | By hand | must | Page of the real kernel, wide and narrow, shown to the maintainer before publishing | Task 2.1 |
| CI-T321 | GitHub-only | must | The live root answers 200, the list equals `kernels.json`, `guix build -n` still finds the kernel | Task 2.2 |

**Not tested:** appearance beyond T320; full wording; Pages caching.

