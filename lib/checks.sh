#!/usr/bin/env bash
# The checks. Each one records exactly one line, and never exits non zero.
# shellcheck shell=bash

CHECKS=(os uptime load memory swap disk inodes users ssh units firewall selinux timesync ports processes updates reboot)

check_os() {
  local name kernel arch
  name=$(os_pretty_name /etc/os-release)
  kernel=$(uname -r)
  arch=$(uname -m)
  record os ok "$name" "kernel $kernel on $arch"
}

check_uptime() {
  local seconds days hours
  seconds=$(awk '{ printf "%d", $1 }' /proc/uptime 2>/dev/null || printf '0')
  days=$((seconds / 86400))
  hours=$(((seconds % 86400) / 3600))
  record uptime ok "${days}d ${hours}h" "up since $(date -d "-${seconds} seconds" '+%Y-%m-%d %H:%M' 2>/dev/null || printf 'unknown')"
}

check_load() {
  local one five fifteen cpus ratio status
  read -r one five fifteen _ < /proc/loadavg
  cpus=$(nproc 2>/dev/null || printf '1')
  ratio=$(awk -v l="$one" -v c="$cpus" 'BEGIN { printf "%.2f", (c > 0 ? l / c : l) }')
  status=$(awk -v r="$ratio" 'BEGIN { if (r >= 2) print "fail"; else if (r >= 1) print "warn"; else print "ok" }')
  record load "$status" "load $one on $cpus cpus" "1m $one, 5m $five, 15m $fifteen, ratio $ratio"
}

check_memory() {
  local total available used pct status
  total=$(awk '/^MemTotal:/ { print $2 }' /proc/meminfo)
  available=$(awk '/^MemAvailable:/ { print $2 }' /proc/meminfo)
  [ -n "$total" ] && [ "$total" -gt 0 ] || {
    record memory skip "memory unknown" "/proc/meminfo has no MemTotal"
    return 0
  }
  used=$((total - available))
  pct=$(awk -v u="$used" -v t="$total" 'BEGIN { printf "%.1f", u * 100 / t }')
  status=$(grade_percent "$pct" 80 90)
  record memory "$status" "$(human_bytes $((used * 1024))) used of $(human_bytes $((total * 1024)))" "${pct}% of RAM in use"
}

check_swap() {
  local total free used pct
  total=$(awk '/^SwapTotal:/ { print $2 }' /proc/meminfo)
  free=$(awk '/^SwapFree:/ { print $2 }' /proc/meminfo)
  if [ "${total:-0}" -eq 0 ]; then
    record swap warn "no swap configured" "a host without swap cannot page out cold memory"
    return 0
  fi
  used=$((total - free))
  pct=$(awk -v u="$used" -v t="$total" 'BEGIN { printf "%.1f", u * 100 / t }')
  record swap "$(grade_percent "$pct" 60 85)" "$(human_bytes $((used * 1024))) of $(human_bytes $((total * 1024)))" "${pct}% of swap in use"
}

check_disk() {
  local worst=0 worst_mount="" pct mount detail="" status
  while IFS=$'\t' read -r pct mount; do
    [ -n "$pct" ] || continue
    if [ "$pct" -gt "$worst" ]; then
      worst=$pct
      worst_mount=$mount
    fi
    detail="$detail $mount ${pct}%"
  done < <(df_mounts)
  if [ -z "$worst_mount" ]; then
    record disk skip "no local filesystem found" "df returned nothing"
    return 0
  fi
  status=$(grade_percent "$worst" 80 90)
  record disk "$status" "worst mount ${worst}% full" "mount $worst_mount, all mounts:${detail}"
}

check_inodes() {
  local worst=0 worst_mount="" pct mount status
  while IFS=$'\t' read -r pct mount; do
    [ -n "$pct" ] || continue
    if [ "$pct" -gt "$worst" ]; then
      worst=$pct
      worst_mount=$mount
    fi
  done < <(df_mounts inodes)
  if [ -z "$worst_mount" ]; then
    record inodes skip "no local filesystem found" "df -i returned nothing"
    return 0
  fi
  status=$(grade_percent "$worst" 80 90)
  record inodes "$status" "worst inode use ${worst}%" "mount $worst_mount, an inode exhaustion looks like a full disk"
}

check_users() {
  local roots empty status=ok summary
  roots=$(count_uid0 /etc/passwd)
  empty=$(count_empty_passwords /etc/shadow)
  [ "$roots" -gt 1 ] && status=warn
  [ "$empty" -gt 0 ] && status=fail
  summary="$roots account(s) with uid 0"
  record users "$status" "$summary" "empty password fields: $empty (0 means /etc/shadow is unreadable or clean)"
}

check_ssh() {
  local config=/etc/ssh/sshd_config root password status=ok detail
  if [ ! -r "$config" ]; then
    record ssh skip "no sshd_config" "ssh server not installed on this host"
    return 0
  fi
  root=$(sshd_value "$config" PermitRootLogin)
  password=$(sshd_value "$config" PasswordAuthentication)
  detail="PermitRootLogin=${root:-default}, PasswordAuthentication=${password:-default}"
  case "$root" in
    yes) status=warn ;;
  esac
  case "$password" in
    yes) status=warn ;;
  esac
  record ssh "$status" "root login ${root:-default}, passwords ${password:-default}" "$detail"
}

check_units() {
  local failed state
  if ! have systemctl; then
    record units skip "systemd not reachable" "systemctl is not installed"
    return 0
  fi
  # `is-system-running` exits non zero for every state that is not `running`,
  # and `degraded` is the one that has failed units behind it. Asking whether it
  # exited zero would turn the case this check exists for into a skip.
  state=$(systemctl is-system-running 2>/dev/null || true)
  case "$state" in
    running | degraded | starting | initializing | maintenance) ;;
    *)
      record units skip "systemd not reachable" "systemd answered: ${state:-nothing}"
      return 0
      ;;
  esac
  failed=$(systemctl --failed --no-legend --plain 2>/dev/null | wc -l | tr -d ' ')
  if [ "${failed:-0}" -eq 0 ]; then
    record units ok "no failed units" "systemctl --failed is empty"
  else
    record units fail "$failed failed unit(s)" "$(systemctl --failed --no-legend --plain 2>/dev/null | head -5 | tr '\n' ' ')"
  fi
}

check_firewall() {
  local rules lines
  if have firewall-cmd && firewall-cmd --state >/dev/null 2>&1; then
    record firewall ok "firewalld is running" "zones: $(firewall-cmd --get-active-zones 2>/dev/null | head -1)"
    return 0
  fi
  if have nft; then
    # A permission error is not "no rules": saying so would hide a firewall that
    # is loaded and simply not readable by this user.
    if ! rules=$(nft list ruleset 2>/dev/null); then
      record firewall skip "nftables ruleset not readable" "nft list ruleset failed, run opscheck as root to grade the firewall"
      return 0
    fi
    lines=$(printf '%s\n' "$rules" | grep -c '[^[:space:]]' || true)
    if [ "${lines:-0}" -gt 0 ]; then
      record firewall ok "nftables rules loaded" "$lines lines of ruleset"
    else
      record firewall warn "nftables loaded no rules" "nft list ruleset is empty"
    fi
    return 0
  fi
  if have iptables; then
    if ! rules=$(iptables -S 2>/dev/null); then
      record firewall skip "iptables rules not readable" "iptables -S failed, run opscheck as root to grade the firewall"
      return 0
    fi
    lines=$(printf '%s\n' "$rules" | grep -c '[^[:space:]]' || true)
    if [ "${lines:-0}" -gt 1 ]; then
      record firewall ok "iptables rules loaded" "$lines rules"
    else
      record firewall warn "iptables has no rules" "iptables -S shows only the default chains"
    fi
    return 0
  fi
  record firewall skip "no firewall tool found" "neither firewalld, nftables nor iptables is installed"
}

check_selinux() {
  if have getenforce; then
    record selinux ok "SELinux $(getenforce)" "enforcing is what you want on a RHEL host"
  else
    record selinux skip "SELinux tools not installed" "expected on Debian and Ubuntu, absent on RHEL family"
  fi
}

check_timesync() {
  local synced
  if ! have timedatectl; then
    record timesync skip "timedatectl not available" "no systemd time daemon to ask"
    return 0
  fi
  synced=$(timedatectl show -p NTPSynchronized --value 2>/dev/null)
  case "$synced" in
    yes) record timesync ok "clock synchronised" "timedatectl reports NTPSynchronized=yes" ;;
    no) record timesync warn "clock not synchronised" "timedatectl reports NTPSynchronized=no" ;;
    *) record timesync skip "time sync state unknown" "timedatectl did not answer" ;;
  esac
}

check_ports() {
  local count public
  if ! have ss; then
    record ports skip "ss not available" "install iproute to list listening sockets"
    return 0
  fi
  count=$(ss -H -ltn 2>/dev/null | wc -l | tr -d ' ')
  public=$(ss -H -ltn 2>/dev/null | awk '$4 ~ /^(0\.0\.0\.0|\*|\[::\]):/ { n++ } END { print n + 0 }')
  record ports ok "$count listening tcp socket(s)" "$public of them bound to every interface"
}

check_processes() {
  local top
  top=$(ps -eo rss=,comm= --sort=-rss 2>/dev/null | head -3 | awk '{ printf "%s(%s) ", $2, $1 }')
  top=${top% }
  record processes ok "top 3 by resident memory" "${top:-ps returned nothing} (kB)"
}

check_updates() {
  local count tool rc
  if have apt-get; then
    tool=apt
    count=$(timeout "$CHECK_TIMEOUT" apt-get -s -o Debug::NoLocking=1 -o APT::Get::List-Cleanup=0 upgrade 2>/dev/null)
    rc=$?
  elif have dnf; then
    tool=dnf
    count=$(timeout "$CHECK_TIMEOUT" dnf -q check-update 2>/dev/null)
    rc=$?
  else
    record updates skip "no package manager found" "looked for apt-get and dnf"
    return 0
  fi
  # A package manager that could not answer is not a host with nothing to
  # install: the difference between a clean machine and a broken dpkg.
  if ! pm_answered "$tool" "$rc"; then
    record updates skip "the package manager could not answer" \
      "$tool exited $rc after ${CHECK_TIMEOUT}s, run it by hand to see why"
    return 0
  fi
  count=$(printf '%s\n' "$count" | count_update_lines "$tool")
  if [ "${count:-0}" -eq 0 ]; then
    record updates ok "no pending updates" "the package manager reports nothing to upgrade"
  else
    record updates warn "$count package(s) can be upgraded" "run the upgrade in a maintenance window (checked with $tool, timeout ${CHECK_TIMEOUT}s)"
  fi
}

check_reboot() {
  if [ -e /var/run/reboot-required ]; then
    record reboot warn "reboot required" "$(first_line "$(cat /var/run/reboot-required 2>/dev/null)")"
  else
    record reboot ok "no reboot pending" "/var/run/reboot-required is absent"
  fi
}

# run_checks [ids...] - runs every check, or only the ones named.
run_checks() {
  local id skip want
  for id in "${CHECKS[@]}"; do
    skip=1
    if [ "$#" -eq 0 ]; then
      skip=0
    else
      for want in "$@"; do
        [ "$want" = "$id" ] && skip=0
      done
    fi
    [ "$skip" -eq 1 ] && continue
    if declare -F "check_$id" >/dev/null; then
      "check_$id"
    else
      record "$id" skip "unknown check" "no function check_$id"
    fi
  done
}
