# opscheck

[![ci](https://github.com/youssef50505/opscheck/actions/workflows/ci.yml/badge.svg)](https://github.com/youssef50505/opscheck/actions/workflows/ci.yml)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![bash 4.1+](https://img.shields.io/badge/bash-4.1%2B-4EAA25.svg)](https://www.gnu.org/software/bash/)

Audit a Linux host and get one report: what is healthy, what needs attention, and what could not be checked on this machine. Written in bash with no dependencies beyond coreutils, so it runs on a fresh server before anything is installed.

It reads only. Every check inspects state; nothing is restarted, edited or installed.

![the html report](docs/screenshots/report.png)

## Why

A health check is the first thing you run when a host misbehaves and the last thing anyone documents. Most scripts for this are one long list of commands with no grading, no exit code you can put in cron, and no way to tell "fine" from "could not tell". opscheck grades every check, reports the ones it had to skip instead of pretending they passed, and can write the same audit as text, JSON or a self-contained HTML page.

## Requirements

- bash 4.1 or newer (arrays, `[[ ]]`, `${var,,}`-free on purpose)
- coreutils: `awk`, `sed`, `grep`, `df`, `ps`, `stat`, `tr`, `cut`, `sort`
- optional, each check skips cleanly without them: `sshd -T` or `/etc/ssh/sshd_config`, `systemctl`, `firewall-cmd`/`nft`/`iptables`, `getenforce`, `timedatectl`, `ss`, `apt-get`/`dnf`

Nothing else. No python, no jq, no package installed by opscheck itself.

## Install

```bash
git clone https://github.com/youssef50505/opscheck.git
cd opscheck
sudo make install            # to /usr/local/bin, libraries to /usr/local/lib/opscheck
```

Or run it in place, straight from the checkout:

```bash
./bin/opscheck
```

## Usage

```
opscheck [options]

  -f, --format FORMAT   text (default), json or html
  -o, --out FILE        write the report to FILE instead of stdout
  -c, --checks LIST     run only these checks, comma separated
  -t, --timeout SECS    how long the package manager may take (default: 20)
  -l, --list            list the checks and exit
      --no-color        plain text output
  -V, --version         print the version
  -h, --help            this text
```

Text output, as it looks in a terminal:

![the text report](docs/screenshots/terminal.png)

A single check, for a quick look during an incident:

```console
$ opscheck --checks disk,memory,load
```

The HTML report is one file with no external assets, so it can be attached to a ticket or dropped on a shared drive:

```bash
opscheck --format html --out /tmp/audit.html
```

The JSON report is meant for a monitor:

```bash
opscheck --format json | jq -r '.checks[] | select(.status != "ok") | "\(.id): \(.summary)"'
```

### Exit status

| Code | Meaning |
| --- | --- |
| `0` | every check passed or was skipped |
| `1` | at least one check failed |
| `2` | usage error, such as an unknown format, an unknown check name, a missing option value, or an output path that cannot be written |

Bad input is refused before any check runs, so a typo in a cron entry shows up as exit 2 in the mail instead of a report that looks fine.

## Configuration

Every setting is an environment variable. See [`.env.example`](.env.example).

| Variable | Same as | Effect |
| --- | --- | --- |
| `OPSCHECK_TIMEOUT` | `--timeout SECS` | seconds the package manager may take before the updates check gives up |
| `NO_COLOR` | `--no-color` | any value turns the colours off |

Command line flags win over the environment. Nothing is written to disk except the report you ask for with `--out`.

```bash
OPSCHECK_TIMEOUT=60 NO_COLOR=1 opscheck --format json
```

## Deploy

opscheck is a one-shot command, not a service: there is no daemon, no port, no state. Deploying it means installing the files and pointing a timer at it.

1. Install it:

   ```bash
   sudo make install PREFIX=/usr/local
   /usr/local/bin/opscheck --version    # opscheck 1.1.1
   ```

2. Run it once by hand and read the exit code:

   ```bash
   sudo NO_COLOR=1 /usr/local/bin/opscheck --format json --out /var/log/opscheck/report.json; echo "exit $?"
   ```

3. Schedule it. The units in [`contrib/`](contrib) run it every morning at 06:17 with a randomised delay:

   ```bash
   sudo install -d /var/log/opscheck
   sudo install -m 0644 contrib/opscheck.service contrib/opscheck.timer /etc/systemd/system/
   sudo systemctl daemon-reload
   sudo systemctl enable --now opscheck.timer
   systemctl list-timers opscheck.timer
   ```

   The service uses `SuccessExitStatus=0 1`, so a failing check (exit 1) is recorded as a finding rather than a broken unit. Read the JSON with your monitor of choice.

4. A cron entry works just as well, and needs no unit files:

   ```cron
   17 6 * * * root NO_COLOR=1 /usr/local/bin/opscheck --format json --out /var/log/opscheck/report.json || mail -s "opscheck: $(hostname)" ops@example.com < /var/log/opscheck/report.json
   ```

5. Upgrade by installing over the top; uninstall with `sudo make uninstall`. `make install PREFIX=/opt/opscheck` keeps it out of `/usr/local`, and `DESTDIR` works for packaging.

There is no container image on purpose: run inside a container, `df`, `ps`, `/proc/meminfo` and `systemctl` describe the container, not the host, and a report that quietly audits the wrong machine is worse than no report.

## What it checks

| Check | What it looks at | Warns or fails when |
| --- | --- | --- |
| `os` | distribution, kernel, architecture | never, it is context for the rest |
| `uptime` | time since boot | never, it is context for the rest |
| `load` | 1, 5 and 15 minute load against cpu count | load per cpu at 1 (warn) or 2 (fail) |
| `memory` | used memory from `/proc/meminfo` | 80% used (warn), 90% (fail) |
| `swap` | swap configured and in use | no swap at all (warn), 60% used (warn), 85% (fail) |
| `disk` | fullest local mount from `df` | 80% full (warn), 90% (fail) |
| `inodes` | inode use per mount | 80% (warn), 90% (fail) |
| `users` | accounts with uid 0, empty password fields | more than one uid 0 account (warn), any empty password (fail) |
| `ssh` | `PermitRootLogin`, `PasswordAuthentication` | root login or password auth enabled (warn) |
| `units` | `systemctl --failed` | any failed unit (fail) |
| `firewall` | firewalld, nftables, iptables | a firewall tool with no rules loaded (warn), or a tool whose rules cannot be read (skip) |
| `selinux` | `getenforce` | reported, never graded |
| `timesync` | `timedatectl` NTP state | clock not synchronised (warn) |
| `ports` | listening TCP sockets from `ss` | reported, never graded |
| `processes` | top three processes by resident memory | reported, never graded |
| `updates` | pending package upgrades from apt or dnf | anything pending (warn) |
| `reboot` | `/var/run/reboot-required` | a reboot is pending (warn) |

A check that cannot run on the host, such as `units` in a container without systemd or `ssh` where no ssh server is installed, reports `skip` with the reason. It is not counted as a pass, and it does not fail the run.

Two details that matter on real hosts:

- `ssh` reads `/etc/ssh/sshd_config` the way sshd does: first value for a keyword wins, `Include` files are read where they appear, and anything after a `Match` block is ignored because it applies to other connections only. When `sshd -T` is available it is preferred, since it shows the effective configuration after every include and default.
- `os` reads `/etc/os-release` line by line. It never sources the file, so a value there cannot run a command.

## Tests

```bash
make test     # 65 assertions: the parsers against fixtures, then the real command
make lint     # shellcheck over every script
make check    # both
```

The suite covers the parsers with hand-written fixtures: an os-release with a quoted name, a single-quoted name, a missing file and a crafted line that would run `touch` if the file were sourced; an sshd_config with comments, a `Match` block, a duplicated keyword, an `Include` that matches nothing and an `Include` that matches a drop-in; a passwd with two uid 0 accounts; a shadow with an empty password; a `df` table with a `-` capacity and a mount point containing a space; apt and dnf update output with headers. Then it runs the real command: the JSON parses, the HTML has a doctype and escapes a crafted summary, a selection runs only what was asked for, bad input exits 2, and every usage error names the option it is about.

The suite needs bash, coreutils and `python3` (only to prove the JSON report parses). It runs in about a third of a second.

## Layout

```
bin/opscheck        argument parsing, validation and the run
lib/common.sh       colours, parsers, the record store, escaping
lib/checks.sh       the seventeen checks
lib/report.sh       text, JSON and HTML renderers
tests/run.sh        the test suite
contrib/            systemd service and timer
```

Each check is a function that records one line. Adding a check means adding a name to `CHECKS` and a `check_<name>` function; the renderers and the tests pick it up with no other change.

## Notes

- Colours are used only when stdout is a terminal, and `NO_COLOR=1` or `--no-color` turns them off.
- The report names the host and the time it was generated, so two audits can be compared.
- `updates` asks the package manager for a simulation (`apt-get -s`, `dnf -q check-update`) with a 20 second timeout, and never locks the package database.
- Every string that comes from the host is escaped before it reaches the HTML report, so a hostname or a process name cannot inject markup.

## Changelog

### 1.1.1

- Fixed: `units` skipped a degraded systemd as "not reachable". `systemctl is-system-running` exits non zero for `degraded`, the state a failed unit leaves behind, so the check reported `skip` on exactly the host it exists for. It now reads the state rather than the exit code, and still skips when systemd is absent or offline.
- Fixed: `updates` reported "no pending updates" when the package manager failed to answer, for example `E: dpkg was interrupted, you must manually run dpkg --configure -a`. A failed run is now a `skip` with the exit code, and `dnf`'s exit code 100, which means it has updates to report, is read as an answer instead of a failure.
- Fixed: the HTML report escaped host text the old way only. bash 5.2 added the `patsub_replacement` option, where `&` in a `${x//a/b}` replacement means the text that matched, and bash 5.3 turns it on by default, so `${s//</&lt;}` inserted `<lt;` and the report showed mangled text instead of escaped text. The escaping now turns that option off for its own work, so the same report comes out on bash 4.1 through 5.3.
- Fixed: the suite asserted that a full run exits zero, which is only true on a host with nothing to report. It now checks that the JSON report is produced and that a selection which cannot fail exits zero, and the exit code of a full run is left to the host.
- Tests: 65 to 77 assertions, with a fake `systemctl` and `apt-get` on `PATH` so the graded paths are covered without a host that has them, and a case that turns `patsub_replacement` on where bash has it.

### 1.1.0

- Fixed: `ssh` reported the last value of a keyword, but sshd keeps the first, so a drop-in followed by the main file was graded backwards. `Include` is now followed where it appears, as sshd does.
- Fixed: `firewall` reported "no rules loaded" when the rules could not be read at all. It now reports `skip` with the reason.
- Fixed: `disk` and `inodes` counted pseudo filesystems and a `-` capacity row; both now share one `df` parser that skips them and handles a mount point with a space.
- Fixed: host-derived strings were pasted into the HTML report unescaped.
- Fixed: a missing option value silently shifted past the end of the arguments and looped forever; it is now a usage error that names the option.
- Fixed: `--out` to a missing directory, or to a directory, wrote nothing and said nothing. Both are caught before the checks run.
- Fixed: `os` sourced `/etc/os-release`, so the file could run a command.
- Added: `--timeout` / `OPSCHECK_TIMEOUT` for the package manager, validated as a whole number.
- Added: `.env.example`, systemd service and timer, a Deploy section, pinned shellcheck in CI, and the installed copy is smoke tested.
- Faster: the report no longer starts a process per field. `json_escape`, `html_escape`, the four counts and the host name are all computed in the shell now, so the JSON report went from 0.0576 s to 0.0556 s, the text report from 0.0525 s to 0.0501 s and the HTML report from 0.0499 s to 0.0493 s (best of 30 runs, same host).
- Tests: 30 to 65 assertions, and the suite now runs the installed copy too.
- Docs: both screenshots regenerated from the 1.1.0 output.

### 1.0.0

- First release: seventeen checks, text, JSON and HTML reports, exit codes for cron.

## License

MIT, © 2026 Youssef Hassan. See [LICENSE](LICENSE).
