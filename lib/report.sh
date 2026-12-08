#!/usr/bin/env bash
# Renderers: text, json and a single file html report.
# shellcheck shell=bash
# shellcheck disable=SC2153  # C_OK, OVERALL and the counts come from lib/common.sh
# shellcheck disable=SC2034  # these names are used by the files that source this one

# Filled by count_all in lib/common.sh, once per report.
OVERALL="" N_OK=0 N_WARN=0 N_FAIL=0 N_SKIP=0

render_text() {
  local i status colour
  count_all
  printf '%sopscheck %s%s  %s  %s\n\n' "$C_BOLD" "$VERSION" "$C_OFF" "${OPS_HOST:-host}" "$(date '+%Y-%m-%d %H:%M %Z')"
  printf '%-6s  %-12s  %s\n' "STATUS" "CHECK" "SUMMARY"
  for i in "${!REC_IDS[@]}"; do
    status=${REC_STATUS[$i]}
    case "$status" in
      ok) colour=$C_OK ;;
      warn) colour=$C_WARN ;;
      fail) colour=$C_FAIL ;;
      *) colour=$C_SKIP ;;
    esac
    printf '%s%-6s%s  %-12s  %s\n' "$colour" "$status" "$C_OFF" "${REC_IDS[$i]}" "${REC_SUMMARY[$i]}"
  done
  printf '\n%s: %s ok, %s warn, %s fail, %s skip\n' \
    "$OVERALL" "$N_OK" "$N_WARN" "$N_FAIL" "$N_SKIP"
}

render_json() {
  local i first=1
  count_all
  printf '{"tool":"opscheck","version":"%s","host":"%s","generated_at":"%s","overall":"%s",' \
    "$VERSION" "$(json_escape "${OPS_HOST:-host}")" "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$OVERALL"
  printf '"counts":{"ok":%s,"warn":%s,"fail":%s,"skip":%s},"checks":[' \
    "$N_OK" "$N_WARN" "$N_FAIL" "$N_SKIP"
  for i in "${!REC_IDS[@]}"; do
    [ "$first" -eq 0 ] && printf ','
    first=0
    printf '{"id":"%s","status":"%s","summary":"%s","detail":"%s"}' \
      "$(json_escape "${REC_IDS[$i]}")" "${REC_STATUS[$i]}" \
      "$(json_escape "${REC_SUMMARY[$i]}")" "$(json_escape "${REC_DETAIL[$i]}")"
  done
  printf ']}\n'
}

# html_rows - one table row per record. Everything that came from the host is
# escaped: a mount point, a process name or a distribution name can contain
# markup, and the report is meant to be opened in a browser.
html_rows() {
  local i status id summary detail
  for i in "${!REC_IDS[@]}"; do
    status=${REC_STATUS[$i]}
    html_escape_to id "${REC_IDS[$i]}"
    html_escape_to summary "${REC_SUMMARY[$i]}"
    html_escape_to detail "${REC_DETAIL[$i]}"
    printf '<tr><td><span class="pill %s">%s</span></td><td class="id">%s</td><td>%s</td><td class="detail">%s</td></tr>\n' \
      "$status" "$status" "$id" "$summary" "$detail"
  done
}

render_html() {
  local generated overall rows host
  generated=$(date '+%Y-%m-%d %H:%M %Z')
  count_all
  overall=$OVERALL
  rows=$(html_rows)
  host=$(html_escape "${OPS_HOST:-host}")
  cat <<HTML
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>opscheck · ${host}</title>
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
  <div class="chip">${host} · ${generated}</div>
</header>
<div class="cards">
  <div class="card"><div class="k">Overall</div><div class="v big ${overall}">${overall}</div></div>
  <div class="card"><div class="k">Passed</div><div class="v">$N_OK</div></div>
  <div class="card"><div class="k">Warnings</div><div class="v">$N_WARN</div></div>
  <div class="card"><div class="k">Failures</div><div class="v">$N_FAIL</div></div>
  <div class="card"><div class="k">Skipped</div><div class="v">$N_SKIP</div></div>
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
