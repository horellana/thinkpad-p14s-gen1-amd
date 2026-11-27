# Measurement protocol

Any performance claim about this kernel rests on this protocol: the nonguix
kernel is measured first (baseline), then the custom one, the same way. No claim
without numbers from this machine. Results go to `docs/results/`
(`baseline.md`, `comparison.md`; format in `docs/results/README.md`).

Commands marked "run by the user" need sudo, a long build or the physical
machine state (battery). On 2026-11-27 every command here was run on this
machine as written, except the 600-sample battery loop on battery (run only as
a 3-sample check on AC), `brightnessctl set`, `sudo powertop` and the hyperfine
form of the build (the single `time` run was executed).

## Environment record

Record this for every set of runs, for each kernel, in the results file:

```sh
guix describe                                  # channels and commits
uname -r                                       # running kernel
cat /sys/class/dmi/id/bios_version             # BIOS (here: R1BET85W(1.54 ))
cat /sys/class/power_supply/AC/online          # 1 = on AC
cat /sys/class/power_supply/BAT0/status        # Charging / Discharging / ...
cat /sys/class/power_supply/BAT0/capacity      # percent at start
brightnessctl -m                               # backlight value (amdgpu_bl0)
```

Also note: dock connected or not, Wi-Fi state, and which user services run. Keep
them identical between the baseline and the custom kernel. If `guix pull`
changed the toolchain between the two, say so: the build-time comparison is then
weaker.

## Workload

One workload per metric, fixed before the first run and not changed afterwards:

| Metric | Workload |
|---|---|
| Build time | `guix build` of the kernel package, from scratch (no substitute, no cached output) |
| Boot time | cold boot to the login prompt or Sway, same boot entry, same disk state |
| Idle battery power | session logged in, display on at a fixed brightness, no user activity, on battery |
| Size | the installed kernel store item |

## Runs

N is stated in the results file next to every value.

- Build time: N = 3 (it takes hours; the limit to check is a median of 3 h or
  less). Fewer runs means the p95 is not meaningful, and the file says so.
- Boot time: N = 10 boots.
- Idle battery power: N = 5 samples of 10 minutes each.
- Size: deterministic, N = 1.

These N are proposals, not measured requirements; the user may change them
before the first run. Whatever is used goes in the results file.

Report the median and the p95 of the N values, plus the raw values. Nearest-rank
p95 with a small N is the maximum; state that when it applies. To compute both
from a file with one number per line:

```sh
sort -n values.txt | awk '{a[NR]=$1} END {
  m = (NR % 2) ? a[(NR+1)/2] : (a[NR/2] + a[NR/2+1]) / 2
  i = int(0.95 * NR); if (i < 0.95 * NR) i++; if (i < 1) i = 1
  print "median", m, "p95", a[i] }'
```

## Build time

Run by the user. A cached output is not a build, so force a rebuild: either
garbage-collect the output first or use `--check`, which rebuilds an existing
output and compares it.

```sh
# one run, wall clock (bash keyword `time`)
time guix build --no-substitutes --check --cores=$(nproc) -L "$PWD/channel" linux-thinkpad-p14s-gen1-amd

# N runs with hyperfine (from Guix: guix shell hyperfine)
guix shell hyperfine -- hyperfine -i --runs 3 --warmup 0 \
  "guix build --no-substitutes --check --cores=$(nproc) -L $PWD/channel linux-thinkpad-p14s-gen1-amd"
```

`--cores=$(nproc)` matters: this machine's guix-daemon runs with `--cores=2`,
so without it the kernel builds with `make -j 2` and takes several times longer
(the recorded runs in `docs/results/build-time.md` use all 16 threads).

Run these from the repository root; `-L` must be an absolute path (a relative
`-L channel` fails, because linux.scm's `local-file`s resolve against the load
path).

`hyperfine -i` ignores non-zero exit codes. If the kernel build is not
bit-reproducible, `--check` exits non-zero on a mismatch and hyperfine would
abort without it; the timings remain valid, but a mismatch means the build is
not reproducible. Observed on 2026-11-27 (run 2 in `docs/results/build-time.md`):
`--check` exited 1 with `may not be deterministic: output ... differs`: the
build was not reproducible in that run, so use `hyperfine -i`.

`--check` needs the output to exist, so build it once first (that first build
can be run under `time` as run 1). For the baseline, use the nonguix `linux`
package with the same flags (select it with `-e` on the nonguix module). The
build must run on AC with nothing else heavy running. `scripts/update-linux.sh`
also reports the elapsed build time; that value is a single run.

`hyperfine` 2.0.0 and `powertop` 2.15 are available from Guix on this machine
(`guix shell hyperfine -- hyperfine --version` was run).

## Boot time

The kernel log needs root on this machine (`kernel.dmesg_restrict=1`), so run
by the user:

```sh
sudo dmesg -T | head -n 5                         # first lines, wall clock
sudo dmesg | awk '/Run \/init|Freeing unused kernel/'
sudo herd status                                  # services started
cat /proc/uptime                                  # seconds since boot (no sudo)
```

Method: the kernel-side time is the dmesg timestamp (seconds since boot) of the
line `Run /init as init process` (end of kernel boot) and of the last
`Freeing unused kernel` line. The userspace side is the timestamp at which
Shepherd finished starting its services: take the seconds from `/proc/uptime`
read in a script launched at login, or the dmesg timestamp of the last line
logged during boot. Pick one and keep it for both kernels. `/var/log/messages`
is root-only and also holds Shepherd's log lines.

Collect right after the cold boot, before any suspend. The kernel ring buffer
wraps: on this machine, after about ten days of uptime with suspends, the
`Run /init` and `Freeing unused kernel` lines were gone and the `awk` above
printed nothing. `dmesg -T` converts timestamps with the current boot time and
is wrong after an s2idle suspend (it showed a date three days ahead); use the
raw seconds from plain `dmesg` for the measurement.

One boot is one run. Reboot, wait the same time, collect, repeat N times.

## Idle battery power draw

Run by the user, on battery. `power_now` is in microwatts and reads `0` on AC,
so the machine must be unplugged and `status` must be `Discharging`.

1. Unplug AC, wait 5 minutes for the system to settle, and set the brightness
   to a fixed value, e.g. `brightnessctl set 40%`. Record it.
2. Sample once a second for the chosen duration (10 minutes = 600 samples) and
   convert to watts:

```sh
cat /sys/class/power_supply/BAT0/status    # must say Discharging
for i in $(seq 1 600); do
  cat /sys/class/power_supply/BAT0/power_now
  sleep 1
done | awk '{ s += $1; n++ } END { printf "mean %.3f W over %d samples\n", s / n / 1e6, n }'
```

One run is the mean of that window. Do not touch the machine during it. Repeat
with the same procedure for each kernel, from a similar charge level.

Optional: `guix shell powertop -- sudo powertop` for per-device attribution
(powertop needs root and calibrates on battery; use it to explain a difference,
not as the number).

## Kernel and modules size

```sh
K=$(dirname "$(readlink -f /run/booted-system/kernel/bzImage)")
echo "$K"
du -sh "$K"                      # whole store item: kernel image + modules
du -sh "$K/bzImage"; du -sh "$K/lib/modules"   # separate calls: du skips what it already counted
```

Use `du -sh "$K"` as the headline number, from the store item of the booted
kernel (`du` of the profile symlink alone shows almost nothing without `-L`).
For the custom kernel, `$K` is the store item of `linux-thinkpad-p14s-gen1-amd`
(`guix build -L "$PWD/channel" linux-thinkpad-p14s-gen1-amd`). Reference value seen on
this machine for nonguix's 7.2.12: about 181 MiB (`du -sh "$K"`), bzImage 17 MiB,
modules 152 MiB. These are an observation, not the baseline; record the
baseline in `docs/results/baseline.md`.

## Not measured

Scheduler latency: `cyclictest` is not packaged in Guix.
