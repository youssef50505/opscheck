#!/usr/bin/env bash
# Renderers: text, json and a single file html report.
# shellcheck shell=bash
# shellcheck disable=SC2034  # these names are used by the files that source this one

status_colour() {
  case "$1" in
    ok) printf '%s' "$C_OK" ;;
    warn) printf '%s' "$C_WARN" ;;
    fail) printf '%s' "$C_FAIL" ;;
    *) printf '%s' "$C_SKIP" ;;
  esac
}

render_text() {
  local i status
  printf '%sopscheck %s%s  %s  %s\n\n' "$C_BOLD" "$VERSION" "$C_OFF" "$(hostname 2>/dev/null || printf host)" "$(date '+%Y-%m-%d %H:%M %Z')"
  printf '%-6s  %-12s  %s\n' "STATUS" "CHECK" "SUMMARY"
  for i in "${!REC_IDS[@]}"; do
    status=${REC_STATUS[$i]}
    printf '%s%-6s%s  %-12s  %s\n' "$(status_colour "$status")" "$status" "$C_OFF" "${REC_IDS[$i]}" "${REC_SUMMARY[$i]}"
  done
  printf '\n%s: %s ok, %s warn, %s fail, %s skip\n' \
    "$(overall_status)" "$(count_status ok)" "$(count_status warn)" "$(count_status fail)" "$(count_status skip)"
}

render_json() {
  local i first=1
  printf '{"tool":"opscheck","version":"%s","host":"%s","generated_at":"%s","overall":"%s",' \
    "$VERSION" "$(json_escape "$(hostname 2>/dev/null || printf host)")" "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$(overall_status)"
  printf '"counts":{"ok":%s,"warn":%s,"fail":%s,"skip":%s},"checks":[' \
    "$(count_status ok)" "$(count_status warn)" "$(count_status fail)" "$(count_status skip)"
  for i in "${!REC_IDS[@]}"; do
    [ "$first" -eq 0 ] && printf ','
    first=0
    printf '{"id":"%s","status":"%s","summary":"%s","detail":"%s"}' \
      "$(json_escape "${REC_IDS[$i]}")" "${REC_STATUS[$i]}" \
      "$(json_escape "${REC_SUMMARY[$i]}")" "$(json_escape "${REC_DETAIL[$i]}")"
  done
  printf ']}\n'
}

html_rows() {
  local i status detail
  for i in "${!REC_IDS[@]}"; do
    status=${REC_STATUS[$i]}
    detail=${REC_DETAIL[$i]}
    printf '<tr><td><span class="pill %s">%s</span></td><td class="id">%s</td><td>%s</td><td class="detail">%s</td></tr>\n' \
      "$status" "$status" "${REC_IDS[$i]}" "${REC_SUMMARY[$i]}" "$detail"
  done
}

render_html() {
  local generated overall rows
  generated=$(date '+%Y-%m-%d %H:%M %Z')
  overall=$(overall_status)
  rows=$(html_rows)
  cat <<HTML
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>opscheck · $(hostname 2>/dev/null || printf host)</title>
<style>
:root{--ink:#0b1220;--muted:#5b6472;--line:#e4e7ee;--bg:#f5f6f8;--card:#fff;
--ok:#067647;--ok-bg:#ecfdf3;--warn:#b54708;--warn-bg:#fffaeb;--fail:#b42318;--fail-bg:#fef3f2;--skip:#475467;--skip-bg:#f2f4f7}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--ink);font:15px/1.55 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,Arial,sans-serif}
.wrap{max-width:1080px;margin:0 auto;padding:28px 24px 56px}
header{display:flex;align-items:baseline;justify-content:space-between;gap:16px;padding-bottom:18px}
h1{font-size:21px;margin:0;letter-spacing:-.01em}
h1 span{color:var(--muted);font-size:13px;font-weight:400;margin-left:10px}
.chip{background:var(--card);border:1px solid var(--line);border-radius:999px;padding:7px 14px;font-size:13px;color:var(--muted)}
.cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:14px;margin-bottom:20px}
.card{background:var(--card);border:1px solid var(--line);border-radius:12px;padding:16px 18px}
.card .k{font-size:12px;letter-spacing:.05em;text-transform:uppercase;color:var(--muted);margin-bottom:8px}
.card .v{font-size:26px;font-weight:650;letter-spacing:-.02em}
.card .v.big{font-size:30px;text-transform:capitalize}
.card .v.ok{color:var(--ok)}.card .v.warn{color:var(--warn)}.card .v.fail{color:var(--fail)}
.panel{background:var(--card);border:1px solid var(--line);border-radius:12px;padding:8px 22px 18px}
table{width:100%;border-collapse:collapse}
th{text-align:left;font-size:11.5px;letter-spacing:.05em;text-transform:uppercase;color:var(--muted);font-weight:600;padding:14px 10px 10px}
td{padding:11px 10px;border-top:1px solid var(--line);font-size:13.5px;vertical-align:top}
td.id{font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;font-size:12.5px}
td.detail{color:var(--muted);font-size:12.5px}
.pill{display:inline-block;border-radius:999px;padding:3px 10px;font-size:12px;font-weight:600;white-space:nowrap}
.pill.ok{background:var(--ok-bg);color:var(--ok)}
.pill.warn{background:var(--warn-bg);color:var(--warn)}
.pill.fail{background:var(--fail-bg);color:var(--fail)}
.pill.skip{background:var(--skip-bg);color:var(--skip)}
footer{color:var(--muted);font-size:12px;margin-top:18px;display:flex;justify-content:space-between;gap:12px;flex-wrap:wrap}
</style>
</head>
<body><div class="wrap">
<header>
  <h1>opscheck<span>host audit</span></h1>
  <div class="chip">$(hostname 2>/dev/null || printf host) · ${generated}</div>
</header>
<div class="cards">
  <div class="card"><div class="k">Overall</div><div class="v big ${overall}">${overall}</div></div>
  <div class="card"><div class="k">Passed</div><div class="v">$(count_status ok)</div></div>
  <div class="card"><div class="k">Warnings</div><div class="v">$(count_status warn)</div></div>
  <div class="card"><div class="k">Failures</div><div class="v">$(count_status fail)</div></div>
  <div class="card"><div class="k">Skipped</div><div class="v">$(count_status skip)</div></div>
</div>
<div class="panel">
<table>
<thead><tr><th>Status</th><th>Check</th><th>Summary</th><th>Detail</th></tr></thead>
<tbody>
${rows}
</tbody>
</table>
</div>
<footer><span>opscheck ${VERSION}</span><span>read only: nothing on this host was changed</span></footer>
</div></body></html>
HTML
}
