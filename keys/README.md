# kernel.org signing keys

`kernel-org.gpg` is a binary OpenPGP keyring used (via `gpgv --keyring`) by
`scripts/update-linux.sh` and by the `post-build` stage of `scripts/verify.sh`
to verify `linux-<version>.tar.sign`, which signs the uncompressed `.tar`.
Neither consults the user's own keyring.

`signatures/linux-<version>.tar.sign` is the verified kernel.org signature for
each packaged version. `update-linux.sh` writes it together with the new version
and hash; `post-build` checks the package source against it offline.

| Developer | Fingerprint |
|---|---|
| Linus Torvalds | `ABAF 11C6 5A29 70B1 30AB  E3C4 79BE 3E43 0041 1886` |
| Greg Kroah-Hartman | `647F 2865 4894 E3BD 4571  99BE 38DB BDC8 6092 693E` |
| Sasha Levin | `E27E 5D8A 3403 A2EF 6687  3BBC DEA6 6FF7 9777 2CDC` |

Keys were fetched over WKD (`gpg --locate-keys <addr>@kernel.org`) on 2026-11-24.
`gpgv --keyring keys/kernel-org.gpg linux-7.3.6.tar.sign linux-7.3.6.tar`
reports a good signature from Greg Kroah-Hartman.

WKD only proves kernel.org serves these keys. Before trusting the keyring,
compare the fingerprints out of band, e.g. with
<https://www.kernel.org/signature.html>.

To refresh: fetch with WKD into a throwaway `GNUPGHOME`, export the three
fingerprints above with `gpg --export`, and re-verify a release signature.

# Substitute key

`substitutes.pub` verifies the kernels that CI signs and publishes. Its
private half exists only as a GitHub environment secret. See
`docs/substitutes.md`.
