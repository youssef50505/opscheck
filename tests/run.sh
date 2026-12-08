#!/usr/bin/env bash
# Test suite: pure helpers with fixtures, then smoke tests of the real command.
set -uo pipefail
# shellcheck disable=SC2034  # these names are used by the files that source this one

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=../lib/common.sh
. "$ROOT/lib/common.sh"
# shellcheck source=../lib/checks.sh
. "$ROOT/lib/checks.sh"
# shellcheck source=../lib/report.sh
. "$ROOT/lib/report.sh"

# shellcheck disable=SC2034  # the renderers read VERSION
VERSION="test"
# shellcheck disable=SC2034  # read by the renderers and the checks
CHECK_TIMEOUT=20
PASS=0
FAIL=0

assert_eq() {
  local label=$1 want=$2 got=$3
  if [ "$want" = "$got" ]; then
    PASS=$((PASS + 1))
    printf 'ok   %s\n' "$label"
  else
    FAIL=$((FAIL + 1))
    printf 'FAIL %s\n     want: %s\n     got:  %s\n' "$label" "$want" "$got"
  fi
}

assert_contains() {
  local label=$1 needle=$2 haystack=$3
  case "$haystack" in
    *"$needle"*) PASS=$((PASS + 1)); printf 'ok   %s\n' "$label" ;;
    *) FAIL=$((FAIL + 1)); printf 'FAIL %s\n     missing: %s\n' "$label" "$needle" ;;
  esac
}

assert_not_contains() {
  local label=$1 needle=$2 haystack=$3
  case "$haystack" in
    *"$needle"*) FAIL=$((FAIL + 1)); printf 'FAIL %s\n     unexpected: %s\n' "$label" "$needle" ;;
    *) PASS=$((PASS + 1)); printf 'ok   %s\n' "$label" ;;
  esac
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# --- grade_percent -----------------------------------------------------------
assert_eq "grade 42 is ok" "ok" "$(grade_percent 42 80 90)"
assert_eq "grade 80 is warn" "warn" "$(grade_percent 80 80 90)"
assert_eq "grade 89.9 is warn" "warn" "$(grade_percent 89.9 80 90)"
assert_eq "grade 90 is fail" "fail" "$(grade_percent 90 80 90)"

# --- human_bytes -------------------------------------------------------------
assert_eq "bytes stay bytes" "512 B" "$(human_bytes 512)"
assert_eq "kilobytes" "1.5 KiB" "$(human_bytes 1536)"
assert_eq "gigabytes" "2.0 GiB" "$(human_bytes 2147483648)"

# --- os_pretty_name ----------------------------------------------------------
printf 'PRETTY_NAME="Ubuntu 22.04.5 LTS"\nNAME="Ubuntu"\n' >"$tmp/os-release"
assert_eq "os-release pretty name" "Ubuntu 22.04.5 LTS" "$(os_pretty_name "$tmp/os-release")"
printf "PRETTY_NAME='Debian GNU/Linux 12'\n" >"$tmp/os-single"
assert_eq "single quotes are stripped" "Debian GNU/Linux 12" "$(os_pretty_name "$tmp/os-single")"
printf 'NAME="Alpine Linux"\n' >"$tmp/os-name"
assert_eq "NAME is the fallback" "Alpine Linux" "$(os_pretty_name "$tmp/os-name")"
assert_eq "a missing file is unknown" "unknown" "$(os_pretty_name "$tmp/nope")"
# shellcheck disable=SC2016  # the command substitution must stay literal in the file
printf 'PRETTY_NAME="Testing"\nEVIL=$(touch %s/pwned)\n' "$tmp" >"$tmp/os-evil"
assert_eq "a crafted line is read, not executed" "Testing" "$(os_pretty_name "$tmp/os-evil")"
if [ -e "$tmp/pwned" ]; then
  FAIL=$((FAIL + 1)); printf 'FAIL os-release executed a command substitution\n'
else
  PASS=$((PASS + 1)); printf 'ok   os-release executed nothing\n'
fi

# --- sshd_value --------------------------------------------------------------
printf 'PermitRootLogin yes\n# PasswordAuthentication no\nPasswordAuthentication no\n' >"$tmp/sshd"
assert_eq "sshd reads a value" "yes" "$(sshd_value "$tmp/sshd" PermitRootLogin)"
assert_eq "sshd ignores comments" "no" "$(sshd_value "$tmp/sshd" PasswordAuthentication)"
printf 'PermitRootLogin yes\nMatch User backup\nPermitRootLogin no\n' >"$tmp/sshd-match"
assert_eq "sshd stops at Match" "yes" "$(sshd_value "$tmp/sshd-match" PermitRootLogin)"
printf 'PasswordAuthentication no\nPasswordAuthentication yes\n' >"$tmp/sshd-twice"
assert_eq "sshd keeps the first value, as sshd does" "no" "$(sshd_value "$tmp/sshd-twice" PasswordAuthentication)"
assert_eq "sshd missing key" "" "$(sshd_value "$tmp/sshd" UsePAM)"
assert_eq "sshd missing file" "" "$(sshd_value "$tmp/nope" PermitRootLogin)"
printf 'PermitRootLogin no\n' >"$tmp/sshd-drop"
printf 'Include /etc/ssh/sshd_config.d/*.conf\nPermitRootLogin no\n' >"$tmp/sshd-include"
assert_eq "an Include that matches nothing falls through" "no" "$(sshd_value "$tmp/sshd-include" PermitRootLogin)"
mkdir -p "$tmp/sshd_config.d"
printf 'PasswordAuthentication yes\n' >"$tmp/sshd_config.d/50-cloud-init.conf"
printf 'Include %s/sshd_config.d/*.conf\nPasswordAuthentication no\n' "$tmp" >"$tmp/sshd-inc2"
assert_eq "Include is followed before the main file" "yes" "$(sshd_value "$tmp/sshd-inc2" PasswordAuthentication)"

# --- passwd and shadow parsing ----------------------------------------------
printf 'root:x:0:0:root:/root:/bin/bash\ndaemon:x:1:1::/usr/sbin:/usr/sbin/nologin\nbackup:x:0:0::/:/bin/sh\n' >"$tmp/passwd"
assert_eq "counts two uid 0 accounts" "2" "$(count_uid0 "$tmp/passwd")"
printf 'root:*:19000:0:99999:7:::\nempty::19000:0:99999:7:::\n' >"$tmp/shadow"
assert_eq "counts one empty password" "1" "$(count_empty_passwords "$tmp/shadow")"
assert_eq "unreadable shadow is not a finding" "0" "$(count_empty_passwords "$tmp/missing")"

# --- df_parse ----------------------------------------------------------------
df_fixture=$(
  cat <<'DF'
Filesystem     1024-blocks     Used Available Capacity Mounted on
/dev/root        528443064  8302152 520124528       2% /
tmpfs              1020644        4   1020640       1% /run
/dev/sdb1          1000000   900000    100000      90% /mnt/my disk
proc                    0        0         0        - /proc
DF
)
assert_eq "df_parse keeps the fullest mount" "90	/mnt/my disk" "$(printf '%s\n' "$df_fixture" | df_parse | tail -1)"
assert_eq "df_parse counts three real rows" "3" "$(printf '%s\n' "$df_fixture" | df_parse | wc -l | tr -d ' ')"
assert_not_contains "df_parse drops a row with no capacity" "/proc" "$(printf '%s\n' "$df_fixture" | df_parse)"
assert_contains "df_mounts finds the root filesystem" "/" "$(df_mounts | awk -F'\t' '{ print $2 }')"

# --- count_update_lines ------------------------------------------------------
apt_fixture=$(
  cat <<'APT'
Reading package lists...
Inst base-files [12.2] (12.3 Ubuntu:22.04/jammy-updates [amd64])
Inst curl [7.81.0-1] (7.81.0-2 Ubuntu:22.04/jammy-updates [amd64])
Conf base-files (12.3 Ubuntu:22.04/jammy-updates [amd64])
APT
)
assert_eq "apt counts only Inst lines" "2" "$(printf '%s\n' "$apt_fixture" | count_update_lines apt)"
dnf_fixture=$(
  cat <<'DNF'
Last metadata expiration check: 0:00:01 ago on Mon 08 Dec 2026.
kernel.x86_64                        5.14.0-427   base
Obsoleting Packages
Security: kernel-core-5.14.0-427
DNF
)
assert_eq "dnf does not count its headers as packages" "1" "$(printf '%s\n' "$dnf_fixture" | count_update_lines dnf)"
assert_eq "an unknown package manager counts nothing" "0" "$(printf 'x\n' | count_update_lines zypper)"

# --- escaping ----------------------------------------------------------------
assert_eq "html escapes tags" "&lt;b&gt;bold&lt;/b&gt;" "$(html_escape '<b>bold</b>')"
assert_eq "html escapes ampersands first" "a &amp;amp; b" "$(html_escape 'a &amp; b')"
assert_eq "html escapes quotes" "&quot;x&quot; &#39;y&#39;" "$(html_escape '"x" '"'"'y'"'"'')"
assert_eq "escapes quotes" 'he said \"hi\"' "$(json_escape 'he said "hi"')"
assert_eq "escapes backslashes" 'C:\\path' "$(json_escape 'C:\path')"
assert_eq "drops newlines" "one line" "$(json_escape $'one\nline')"
ctl=$(printf 'a\001b')
assert_eq "drops control characters" "ab" "$(json_escape "$ctl")"

# bash 5.2 can be told that & in a replacement means the matched text, and bash
# 5.3 turns that on by default. The escaping must not depend on it being off.
if shopt -s patsub_replacement 2>/dev/null; then
  assert_eq "html escapes tags with patsub_replacement on" "&lt;b&gt;bold&lt;/b&gt;" "$(html_escape '<b>bold</b>')"
  shopt -u patsub_replacement
else
  printf 'skip patsub_replacement does not exist in bash %s\n' "${BASH_VERSION%%.*}"
fi

# --- record store ------------------------------------------------------------
record alpha ok "fine" "detail"
record beta fail "broken" "detail"
assert_eq "counts ok" "1" "$(count_status ok)"
assert_eq "counts fail" "1" "$(count_status fail)"
assert_eq "overall is fail when something failed" "fail" "$(overall_status)"

# --- renderers ---------------------------------------------------------------
# shellcheck disable=SC2034  # the record store is read by the renderers
REC_IDS=() REC_STATUS=() REC_SUMMARY=() REC_DETAIL=()
record '<script>x</script>' ok '<img src=x>' '"quoted" & more'
assert_not_contains "the html table escapes a crafted summary" "<img src=x>" "$(html_rows)"
assert_contains "the html table keeps the text" "&lt;img src=x&gt;" "$(html_rows)"
if printf '%s' "$(render_json)" | python3 -m json.tool >/dev/null 2>&1; then
  PASS=$((PASS + 1)); printf 'ok   json survives quotes in a summary\n'
else
  FAIL=$((FAIL + 1)); printf 'FAIL json does not parse with quotes in a summary\n'
fi
assert_contains "html has a doctype" "<!doctype html>" "$(render_html | head -1)"

# --- check_units -------------------------------------------------------------
# A degraded systemd is the case this check exists for: it must be graded, not
# skipped as an unreachable one.
mkdir -p "$tmp/fake"
cat >"$tmp/fake/systemctl" <<'SH'
#!/usr/bin/env bash
case "$1" in
  is-system-running) printf 'degraded\n'; exit 1 ;;
  --failed) printf 'cron.service loaded failed failed cron\nnginx.service loaded failed failed nginx\n' ;;
esac
exit 0
SH
chmod +x "$tmp/fake/systemctl"
# shellcheck disable=SC2034  # the record store is read by the checks and the renderers
REC_IDS=() REC_STATUS=() REC_SUMMARY=() REC_DETAIL=()
PATH="$tmp/fake:$PATH" check_units
assert_eq "a degraded systemd is graded, not skipped" "fail" "${REC_STATUS[0]}"
assert_contains "the failed unit count reaches the summary" "2 failed" "${REC_SUMMARY[0]}"

cat >"$tmp/fake/systemctl" <<'SH'
#!/usr/bin/env bash
printf 'offline\n'
exit 1
SH
chmod +x "$tmp/fake/systemctl"
# shellcheck disable=SC2034  # the record store is read by the checks and the renderers
REC_IDS=() REC_STATUS=() REC_SUMMARY=() REC_DETAIL=()
PATH="$tmp/fake:$PATH" check_units
assert_eq "systemd offline is a skip" "skip" "${REC_STATUS[0]}"

# --- check_updates -----------------------------------------------------------
cat >"$tmp/fake/apt-get" <<'SH'
#!/usr/bin/env bash
printf 'Inst libc6 [2.35-0ubuntu3] (2.35-0ubuntu3.1 Ubuntu:22.04/jammy-updates [amd64])\n'
printf 'Inst curl [7.81.0-1] (7.81.0-1ubuntu1.15 Ubuntu:22.04/jammy-updates [amd64])\n'
exit 0
SH
chmod +x "$tmp/fake/apt-get"
# shellcheck disable=SC2034  # the record store is read by the checks and the renderers
REC_IDS=() REC_STATUS=() REC_SUMMARY=() REC_DETAIL=()
PATH="$tmp/fake:$PATH" check_updates
assert_eq "two pending updates are a warn" "warn" "${REC_STATUS[0]}"
assert_contains "the pending count reaches the summary" "2 package(s)" "${REC_SUMMARY[0]}"

cat >"$tmp/fake/apt-get" <<'SH'
#!/usr/bin/env bash
printf 'E: dpkg was interrupted, you must manually run dpkg --configure -a\n' >&2
exit 100
SH
chmod +x "$tmp/fake/apt-get"
# shellcheck disable=SC2034  # the record store is read by the checks and the renderers
REC_IDS=() REC_STATUS=() REC_SUMMARY=() REC_DETAIL=()
PATH="$tmp/fake:$PATH" check_updates
assert_eq "a package manager that fails is a skip, not a pass" "skip" "${REC_STATUS[0]}"

pm_answered apt 0
assert_eq "a clean exit is an answer" "0" "$?"
pm_answered dnf 100
assert_eq "dnf exit 100 is an answer" "0" "$?"
pm_answered apt 100
assert_eq "apt exit 100 is a failure" "1" "$?"
pm_answered dnf 1
assert_eq "dnf exit 1 is a failure" "1" "$?"

# --- smoke: the real command -------------------------------------------------
assert_eq "version" "opscheck 1.1.1" "$("$ROOT/bin/opscheck" --version)"
assert_contains "the help explains the timeout" "--timeout" "$("$ROOT/bin/opscheck" --help)"
"$ROOT/bin/opscheck" --help >/dev/null 2>&1
assert_eq "help exits zero" "0" "$?"
assert_contains "the list names a check" "inodes" "$("$ROOT/bin/opscheck" --list)"

# A full run exits 1 when any check fails, which depends on the host, so the
# report has to be judged on its content and the exit code on a selection whose
# verdict cannot change.
json=$("$ROOT/bin/opscheck" --format json 2>/dev/null)
assert_eq "a full run exits 0 or 1, never a usage error" "yes" \
  "$(case $? in 0 | 1) printf yes ;; *) printf no ;; esac)"
assert_contains "json names the tool" '"tool":"opscheck"' "$json"
"$ROOT/bin/opscheck" --checks os --format json >/dev/null 2>&1
assert_eq "a selection that cannot fail exits zero" "0" "$?"
if printf '%s' "$json" | python3 -m json.tool >/dev/null 2>&1; then
  PASS=$((PASS + 1))
  printf 'ok   json parses\n'
else
  FAIL=$((FAIL + 1))
  printf 'FAIL json does not parse\n'
fi

"$ROOT/bin/opscheck" --format html --out "$tmp/report.html" >/dev/null 2>&1
assert_contains "html report is written" "<!doctype html>" "$(head -1 "$tmp/report.html")"
assert_contains "html lists a check" 'class="id"' "$(cat "$tmp/report.html")"

selected=$("$ROOT/bin/opscheck" --format json --checks os 2>/dev/null)
assert_contains "selection runs the named check" '"id":"os"' "$selected"
assert_not_contains "selection skips other checks" '"id":"disk"' "$selected"

text=$("$ROOT/bin/opscheck" --no-color 2>/dev/null)
assert_contains "the text report has a summary line" "ok, " "$text"
assert_not_contains "no colour escapes without a terminal" "$(printf '\033')" "$text"

if "$ROOT/bin/opscheck" --format xml >/dev/null 2>&1; then
  FAIL=$((FAIL + 1))
  printf 'FAIL bad format exited zero\n'
else
  assert_eq "bad format is a usage error" "2" "$?"
fi

if "$ROOT/bin/opscheck" --checks nonsense >/dev/null 2>&1; then
  FAIL=$((FAIL + 1))
  printf 'FAIL unknown check exited zero\n'
else
  assert_eq "unknown check is a usage error" "2" "$?"
fi

assert_contains "a missing option value names the option" "--format" "$("$ROOT/bin/opscheck" --format 2>&1)"
assert_contains "an empty check list is a usage error" "at least one check" "$("$ROOT/bin/opscheck" --checks "" 2>&1)"
assert_contains "a bad timeout is a usage error" "whole number" "$("$ROOT/bin/opscheck" --timeout soon 2>&1)"
assert_contains "an unwritable out directory is caught early" "no such directory" \
  "$("$ROOT/bin/opscheck" --out "$tmp/missing/report.txt" 2>&1)"
assert_contains "an out path that is a directory is caught" "is a directory" \
  "$("$ROOT/bin/opscheck" --out "$tmp" 2>&1)"
assert_contains "the timeout flag is accepted" "ok" "$("$ROOT/bin/opscheck" --checks os --timeout 5 2>/dev/null | tail -1)"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
