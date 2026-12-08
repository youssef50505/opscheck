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

# --- sshd_value --------------------------------------------------------------
printf 'PermitRootLogin yes\n# PasswordAuthentication no\nPasswordAuthentication no\n' >"$tmp/sshd"
assert_eq "sshd reads a value" "yes" "$(sshd_value "$tmp/sshd" PermitRootLogin)"
assert_eq "sshd ignores comments" "no" "$(sshd_value "$tmp/sshd" PasswordAuthentication)"
printf 'PermitRootLogin yes\nMatch User backup\nPermitRootLogin no\n' >"$tmp/sshd-match"
assert_eq "sshd stops at Match" "yes" "$(sshd_value "$tmp/sshd-match" PermitRootLogin)"
assert_eq "sshd missing key" "" "$(sshd_value "$tmp/sshd" UsePAM)"
assert_eq "sshd missing file" "" "$(sshd_value "$tmp/nope" PermitRootLogin)"

# --- passwd and shadow parsing ----------------------------------------------
printf 'root:x:0:0:root:/root:/bin/bash\ndaemon:x:1:1::/usr/sbin:/usr/sbin/nologin\nbackup:x:0:0::/:/bin/sh\n' >"$tmp/passwd"
assert_eq "counts two uid 0 accounts" "2" "$(count_uid0 "$tmp/passwd")"
printf 'root:*:19000:0:99999:7:::\nempty::19000:0:99999:7:::\n' >"$tmp/shadow"
assert_eq "counts one empty password" "1" "$(count_empty_passwords "$tmp/shadow")"
assert_eq "unreadable shadow is not a finding" "0" "$(count_empty_passwords "$tmp/missing")"

# --- json_escape -------------------------------------------------------------
assert_eq "escapes quotes" 'he said \"hi\"' "$(json_escape 'he said "hi"')"
assert_eq "escapes backslashes" 'C:\\path' "$(json_escape 'C:\path')"
assert_eq "drops newlines" "one line" "$(json_escape $'one\nline')"

# --- record store ------------------------------------------------------------
record alpha ok "fine" "detail"
record beta fail "broken" "detail"
assert_eq "counts ok" "1" "$(count_status ok)"
assert_eq "counts fail" "1" "$(count_status fail)"
assert_eq "overall is fail when something failed" "fail" "$(overall_status)"

# --- smoke: the real command -------------------------------------------------
assert_eq "version" "opscheck $("$ROOT/bin/opscheck" --version | awk '{ print $2 }')" "opscheck 1.0.0"

if json=$("$ROOT/bin/opscheck" --format json 2>/dev/null); then
  assert_contains "json names the tool" '"tool":"opscheck"' "$json"
else
  FAIL=$((FAIL + 1))
  printf 'FAIL json run exited non zero\n'
fi
if printf '%s' "$json" | python3 -m json.tool >/dev/null 2>&1; then
  PASS=$((PASS + 1))
  printf 'ok   json parses\n'
else
  FAIL=$((FAIL + 1))
  printf 'FAIL json does not parse\n'
fi

"$ROOT/bin/opscheck" --format html --out "$tmp/report.html" >/dev/null 2>&1
assert_contains "html has a doctype" "<!doctype html>" "$(head -1 "$tmp/report.html")"
assert_contains "html lists a check" 'class="id"' "$(cat "$tmp/report.html")"

selected=$("$ROOT/bin/opscheck" --format json --checks os 2>/dev/null)
assert_contains "selection runs the named check" '"id":"os"' "$selected"
case "$selected" in
  *'"id":"disk"'*) FAIL=$((FAIL + 1)); printf 'FAIL selection ran an unselected check\n' ;;
  *) PASS=$((PASS + 1)); printf 'ok   selection skips other checks\n' ;;
esac

if "$ROOT/bin/opscheck" --format xml >/dev/null 2>&1; then
  FAIL=$((FAIL + 1))
  printf 'FAIL bad format exited zero\n'
else
  PASS=$((PASS + 1))
  printf 'ok   bad format is a usage error\n'
fi

if "$ROOT/bin/opscheck" --checks nonsense >/dev/null 2>&1; then
  FAIL=$((FAIL + 1))
  printf 'FAIL unknown check exited zero\n'
else
  PASS=$((PASS + 1))
  printf 'ok   unknown check is a usage error\n'
fi

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
