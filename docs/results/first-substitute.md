# First kernel published by CI and used on the laptop

2026-12-25, kernel 7.3.11, channel commit be17dbf, run 51805636772 on `master`.

- `build` took 36 min 24 s and `publish` 1 min 34 s. The log of the run contains
  no private key.
- `nix-cache-info`, `kernels.json`, the narinfo and the archive answer HTTP 200
  without a redirect. The site's root answers 404: there is no index page, and
  Guix does not ask for one.
- `guix substitute`, with a private trust list, restored the kernel when it
  trusted `keys/substitutes.pub` and found no valid substitute when it trusted
  another key. The restored kernel was identical to one compiled on the laptop.
- After adding the key and the URL (generation 116) and `guix pull`,
  `guix build -n linux-thinkpad-p14s-gen1-amd` announced a download of 30.0 MB. The
  laptop's Guix was newer than CI's and the store path was still the same.
- `guix system reconfigure` downloaded the kernel (generation 117) and compiled
  no kernel. The nar hash is the one of `kernel-reproducibility.md`.
- `vm-a` (4 tests, 265 s) and `vm-b` (1 test, 111 s), run at the same time against
  the downloaded kernel, passed.
- The laptop booted it. See `smoke-check.md` and `manual-checks.md`.
