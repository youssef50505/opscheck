# opscheck

[![ci](https://github.com/youssef50505/opscheck/actions/workflows/ci.yml/badge.svg)](https://github.com/youssef50505/opscheck/actions/workflows/ci.yml)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![bash 4+](https://img.shields.io/badge/bash-4%2B-4EAA25.svg)](https://www.gnu.org/software/bash/)

Audit a Linux host and get one report: what is healthy, what needs attention, and what could not be checked on this machine. Written in bash with no dependencies beyond coreutils, so it runs on a fresh server before anything is installed.

It reads only. Every check inspects state; nothing is restarted, edited or installed.

![the html report](docs/screenshots/report.png)

## Why

A health check is the first thing you run when a host misbehaves and the last thing anyone documents. Most scripts for this are one long list of commands with no grading, no exit code you can put in cron, and no way to tell "fine" from "could not tell". opscheck grades every check, reports the ones it had to skip instead of pretending they passed, and can write the same audit as text, JSON or a self-contained HTML page.

## Install

```bash
git clone https://github.com/youssef50505/opscheck.git
cd opscheck
sudo make install            # copies to /usr/local/bin/opscheck
```

Or run it in place:

```bash
./bin/opscheck
```

## Usage

```
opscheck [options]

  -f, --format FORMAT   text (default), json or html
  -o, --out FILE        write the report to FILE instead of stdout
  -c, --checks LIST     run only these checks, comma separated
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
| `2` | usage error, such as an unknown format or check name |

That makes a cron entry enough to notice a host going bad:

```cron
17 6 * * * /usr/local/bin/opscheck --format json --out /var/log/opscheck.json || mail -s "opscheck: $(hostname)" ops@example.com < /var/log/opscheck.json
```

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
| `firewall` | firewalld, nftables, iptables | a firewall tool with no rules loaded (warn) |
| `selinux` | `getenforce` | reported, never graded |
| `timesync` | `timedatectl` NTP state | clock not synchronised (warn) |
| `ports` | listening TCP sockets from `ss` | reported, never graded |
| `processes` | top three processes by resident memory | reported, never graded |
| `updates` | pending package upgrades from apt or dnf | anything pending (warn) |
| `reboot` | `/var/run/reboot-required` | a reboot is pending (warn) |

A check that cannot run on the host, such as `units` in a container without systemd or `ssh` where no ssh server is installed, reports `skip` with the reason. It is not counted as a pass, and it does not fail the run.

## Tests

```bash
make test     # 30 assertions: the parsers against fixtures, then the real command
make lint     # shellcheck over every script
```

The suite covers the parsers with hand-written fixtures (a passwd with two uid 0 accounts, a shadow with an empty password, an sshd_config with a `Match` block), the report store, and then runs the real command to check the JSON parses, the HTML has a doctype, a selection runs only what was asked for, and bad input exits 2.

## Layout

```
bin/opscheck        argument parsing and the run
lib/common.sh       colours, parsers, the record store
lib/checks.sh       the seventeen checks
lib/report.sh       text, JSON and HTML renderers
tests/run.sh        the test suite
```

Each check is a function that records one line. Adding a check means adding a name to `CHECKS` and a `check_<name>` function; the renderers and the tests pick it up with no other change.

## Notes

- Colours are used only when stdout is a terminal, and `NO_COLOR=1` or `--no-color` turns them off.
- The report names the host and the time it was generated, so two audits can be compared.
- `updates` asks the package manager for a simulation (`apt-get -s`, `dnf -q check-update`) with a 20 second timeout. It does not lock the package database and does not install anything.

## License

MIT, © 2026 Youssef Hassan. See [LICENSE](LICENSE).
