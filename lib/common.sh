#!/usr/bin/env bash
# Shared helpers: colours, small parsers and the record store.
# shellcheck shell=bash
# shellcheck disable=SC2034  # these names are used by the files that source this one

# disable_colours - plain output, used by --no-color and for pipes
disable_colours() {
  COLOR=0
  C_OK=""
  C_WARN=""
  C_FAIL=""
  C_SKIP=""
  C_BOLD=""
  C_OFF=""
}

if [ -t 1 ] && [ "${NO_COLOR:-0}" != "1" ] && [ "${COLOR:-1}" = "1" ]; then
  C_OK=$'\033[32m'
  C_WARN=$'\033[33m'
  C_FAIL=$'\033[31m'
  C_SKIP=$'\033[90m'
  C_BOLD=$'\033[1m'
  C_OFF=$'\033[0m'
else
  disable_colours
fi

have() {
  command -v "$1" >/dev/null 2>&1
}

# The host name, resolved once. bash keeps it in HOSTNAME, so this costs no
# process; uname is the fallback for a shell that did not set it.
OPS_HOST=${HOSTNAME:-}
[ -n "$OPS_HOST" ] || OPS_HOST=$(uname -n 2>/dev/null || printf 'host')

first_line() {
  printf '%s' "${1%%$'\n'*}"
}

# grade_percent VALUE WARN FAIL -> ok | warn | fail
grade_percent() {
  local value=${1:-0} warn=${2:-80} fail=${3:-90}
  awk -v v="$value" -v w="$warn" -v f="$fail" \
    'BEGIN { if (v >= f) print "fail"; else if (v >= w) print "warn"; else print "ok" }'
}

# human_bytes BYTES -> "1.5 GiB"
human_bytes() {
  awk -v b="${1:-0}" 'BEGIN {
    split("B KiB MiB GiB TiB", unit, " ")
    i = 1
    while (b >= 1024 && i < 5) { b /= 1024; i++ }
    printf (i == 1 ? "%d %s" : "%.1f %s"), b, unit[i]
  }'
}

# os_pretty_name FILE -> the distribution name, read and never executed.
#
# The obvious version sources the file as shell, which runs anything a command
# substitution in it asks for. This reads the two keys it needs instead.
os_pretty_name() {
  local file=${1:-/etc/os-release} line key value name="" pretty=""
  [ -r "$file" ] || {
    printf 'unknown'
    return 0
  }
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      PRETTY_NAME=* | NAME=*)
        key=${line%%=*}
        value=${line#*=}
        case "$value" in
          \"*\") value=${value#\"} value=${value%\"} ;;
          \'*\') value=${value#\'} value=${value%\'} ;;
        esac
        case "$key" in
          PRETTY_NAME) pretty=$value ;;
          NAME) [ -z "$name" ] && name=$value ;;
        esac
        ;;
    esac
  done <"$file"
  printf '%s' "${pretty:-${name:-unknown}}"
}

# sshd_value FILE KEY -> the value sshd would use, or empty.
#
# sshd takes the first value it meets for a keyword, follows Include in place and
# ignores everything inside a Match block, so this does the same.
sshd_value() {
  local file=$1 key=$2
  [ -r "$file" ] || {
    printf ''
    return 0
  }
  _sshd_scan "$file" "$key"
}

_sshd_scan() {
  local file=$1 key=$2 line word rest pattern hit value
  key=$(printf '%s' "$key" | tr '[:upper:]' '[:lower:]')
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%%#*}
    [ -n "${line//[[:space:]]/}" ] || continue
    read -r word rest <<<"$line"
    word=$(printf '%s' "$word" | tr '[:upper:]' '[:lower:]')
    case "$word" in
      match)
        # A Match block is conditional, so nothing after it is the global value.
        return 0
        ;;
      include)
        for pattern in $rest; do
          case "$pattern" in
            /*) ;;
            *) pattern="/etc/ssh/$pattern" ;;
          esac
          for hit in $pattern; do
            [ -r "$hit" ] || continue
            value=$(_sshd_scan "$hit" "$key")
            if [ -n "$value" ]; then
              printf '%s' "$value"
              return 0
            fi
          done
        done
        ;;
      "$key")
        if [ -n "$rest" ]; then
          printf '%s' "$rest"
          return 0
        fi
        ;;
    esac
  done <"$file"
  printf ''
}

# count_uid0 PASSWD -> number of accounts with uid 0
count_uid0() {
  awk -F: '$3 == 0 { n++ } END { print n + 0 }' "${1:-/etc/passwd}"
}

# count_empty_passwords SHADOW -> number of accounts whose password field is empty
count_empty_passwords() {
  [ -r "${1:-/etc/shadow}" ] || {
    printf '0'
    return 0
  }
  awk -F: '$2 == "" { n++ } END { print n + 0 }' "$1"
}

# Filesystems that are not storage: listing them says nothing about free space.
DF_EXCLUDED_TYPES=(
  tmpfs devtmpfs squashfs proc sysfs cgroup cgroup2 devpts securityfs nsfs
  mqueue tracefs debugfs configfs fusectl binfmt_misc ramfs autofs pstore
  hugetlbfs efivarfs
)

# df_parse < df output -> "percent<TAB>mount point" for every usable row.
#
# A mount point may contain spaces, so the mount is everything after the fifth
# field; df prints "-" as the capacity of some filesystems, and those rows are
# dropped instead of being compared as numbers.
df_parse() {
  awk '
    NR > 1 {
      pct = $5
      sub(/%$/, "", pct)
      if (pct !~ /^[0-9]+$/) next
      mount = $0
      sub(/^([^ ]+[ ]+){5}/, "", mount)
      print pct "\t" mount
    }'
}

# df_mounts [inodes] -> df_parse over the local filesystems
df_mounts() {
  local -a args=(-P)
  local type
  if [ "${1:-}" = "inodes" ]; then
    args+=(-i)
  fi
  for type in "${DF_EXCLUDED_TYPES[@]}"; do
    args+=(-x "$type")
  done
  df "${args[@]}" 2>/dev/null | df_parse
}

# count_update_lines apt|dnf < package manager output -> number of pending packages
count_update_lines() {
  case "$1" in
    apt) awk '/^Inst / { n++ } END { print n + 0 }' ;;
    dnf)
      # dnf opens with "Last metadata expiration check: ..." and may add
      # "Obsoleting Packages" and "Security: ..." headers; none of them is a package.
      awk 'NF >= 2 && $0 !~ /^(Last metadata|Obsoleting|Security|Dependencies|No packages)/ { n++ } END { print n + 0 }' ;;
    *) printf '0' ;;
  esac
}

# pm_answered TOOL RC -> true when the package manager ran and printed an answer.
# dnf exits 100 when it has updates to report, which is an answer and not a
# failure, so a plain "did it exit zero" test would hide real pending updates.
pm_answered() {
  local tool=$1 rc=$2
  [ "$rc" -eq 0 ] && return 0
  [ "$tool" = dnf ] && [ "$rc" -eq 100 ] && return 0
  return 1
}

# html_escape_to VARNAME STRING -> put the HTML-safe text in VARNAME.
# printf -v keeps it in this shell; the report escapes every cell of every row,
# so a subshell per cell would cost more than the checks do.
html_escape_to() {
  local s=${2:-} patsub=0
  # bash 5.2 added patsub_replacement, where an & in a ${x//a/b} replacement
  # means the text that matched, and bash 5.3 turns it on by default. With it
  # on, ${s//</&lt;} inserts "<lt;", so the report shows mangled text instead of
  # the escaped text. This escaping is written for the older meaning, so it
  # turns the option off for its own work and puts it back afterwards.
  if shopt -q patsub_replacement 2>/dev/null; then
    patsub=1
    shopt -u patsub_replacement
  fi
  s=${s//&/&amp;}
  s=${s//</&lt;}
  s=${s//>/&gt;}
  s=${s//\"/&quot;}
  s=${s//\'/&#39;}
  [ "$patsub" -eq 1 ] && shopt -s patsub_replacement
  printf -v "$1" '%s' "$s"
}

# html_escape STRING -> text that is safe inside HTML
html_escape() {
  local out
  html_escape_to out "${1:-}"
  printf '%s' "$out"
}

# json_escape STRING -> a value that is safe inside a JSON string
#
# The common case is a plain string, so the control characters are stripped
# only when there are any: [[:cntrl:]] answers that in the shell, and tr runs
# once for the rare line that needs it. This is called for every field of
# every record, so a process per call would cost more than the checks do.
json_escape() {
  local s=${1:-}
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  if [[ $s == *[[:cntrl:]]* ]]; then
    s=$(printf '%s' "$s" | tr '\n\t' '  ' | tr -d '\000-\010\013-\037\177')
  fi
  printf '%s' "$s"
}

REC_IDS=()
REC_STATUS=()
REC_SUMMARY=()
REC_DETAIL=()

# record ID STATUS SUMMARY [DETAIL]
record() {
  REC_IDS+=("$1")
  REC_STATUS+=("$2")
  REC_SUMMARY+=("$3")
  REC_DETAIL+=("${4:-}")
}

count_status() {
  local want=$1 n=0 i
  for i in "${!REC_STATUS[@]}"; do
    [ "${REC_STATUS[$i]}" = "$want" ] && n=$((n + 1))
  done
  printf '%s' "$n"
}

overall_status() {
  count_all
  printf '%s' "$OVERALL"
}

# count_all -> N_OK N_WARN N_FAIL N_SKIP and OVERALL, in the current shell.
# The renderers call it once instead of counting four times through $().
count_all() {
  local i status
  N_OK=0
  N_WARN=0
  N_FAIL=0
  N_SKIP=0
  for i in "${!REC_STATUS[@]}"; do
    status=${REC_STATUS[$i]}
    case "$status" in
      ok) N_OK=$((N_OK + 1)) ;;
      warn) N_WARN=$((N_WARN + 1)) ;;
      fail) N_FAIL=$((N_FAIL + 1)) ;;
      skip) N_SKIP=$((N_SKIP + 1)) ;;
    esac
  done
  if [ "$N_FAIL" -gt 0 ]; then
    OVERALL=fail
  elif [ "$N_WARN" -gt 0 ]; then
    OVERALL=warn
  else
    OVERALL=ok
  fi
}
