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

# sshd_value FILE KEY -> the last value of KEY before any Match block
sshd_value() {
  local file=$1 key=$2 value="" line word
  [ -r "$file" ] || return 1
  while IFS= read -r line; do
    case "$line" in
      ''|\#*) continue ;;
    esac
    # shellcheck disable=SC2086  # a config line is whitespace separated on purpose
    set -- $line
    word=$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')
    case "$word" in
      match) break ;;
    esac
    if [ "$word" = "$(printf '%s' "$key" | tr '[:upper:]' '[:lower:]')" ]; then
      value=${2:-}
    fi
  done <"$file"
  printf '%s' "$value"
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

# json_escape STRING -> a value that is safe inside a JSON string
json_escape() {
  local s=${1:-}
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\n'/ }
  s=${s//$'\r'/}
  s=${s//$'\t'/ }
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
  if [ "$(count_status fail)" -gt 0 ]; then
    printf 'fail'
  elif [ "$(count_status warn)" -gt 0 ]; then
    printf 'warn'
  else
    printf 'ok'
  fi
}
