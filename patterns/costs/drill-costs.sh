#!/usr/bin/env bash
# drill-costs.sh: one yearly total keeps six promises. The year has a total for each of the three kinds (hardware,
# services, subscriptions) in one currency; every thing that costs money (each machine, each registered domain, each
# outside service you pay) is counted under one kind; none is counted under two; nothing counted is gone from the
# catalogue; no line carries an amount for one item, since per-item cost tracking is declined; and the total was
# written within the last 400 days.
#
#   ./drill-costs.sh facts inventory <inventory.ini>   # an Ansible INI inventory, as machine lines
#   ./drill-costs.sh facts zones <dir>                 # one file per public zone, as domain lines
#   ./drill-costs.sh check <facts>      # exit 0 when the facts keep every promise
#   ./drill-costs.sh selftest           # the collectors, then the check on an example: one passing, nine broken
#   ARM=<nototal|nouncounted|notwice|nogone|noperitem|nostale> ./drill-costs.sh selftest
#
# `facts inventory` reads an INI inventory and writes one line per host: hosts before the first section count,
# `[group:vars]` is skipped, `[group:children]` names groups and no hosts, a host's `:port` is dropped, and a host
# range (web[01:09]) stops the reader (exit 2): expand it first. A comment starts with # or ; at the start of a line
# or after a space. `facts zones` reads the names of the files in a directory, one zone each (a DNS-as-code tree
# such as octoDNS's keeps one file per zone): it drops a `.yaml`, `.yml`, `.json`, `.zone` or `.db` suffix and a
# `db.` prefix, and skips hidden files and subdirectories. The other lines you write by hand, once a year, from the
# year's statements. One fact per line:
#   thing machine|domain|service <name>          # something that costs money (the collectors write the first two)
#   year <YYYY> written=<YYYY-MM-DD> currency=<ISO 4217 code>
#   total hardware|services|subscriptions <amount>     # the year's sum for that kind, e.g. 1234.50
#   counted hardware|services|subscriptions machine|domain|service:<name>
# A `counted` line names the thing and its kind and nothing else: a fourth word is an amount for one item, refused.
# Today is TODAY (default: the system's date, YYYY-MM-DD).
# Exit codes, the same in every neenv drill: 0 the run proved what it set out to; 1 it did not; 2 it could not run.
# With ARM, one guard is removed from the check, and selftest exits 0 only when every case that came out wrong
# belongs to that guard, at least one did, and every other case came out as it must. ARM is refused outside selftest.
set -u
set -o pipefail
ARM=${ARM:-}
case $ARM in ''|nototal|nouncounted|notwice|nogone|noperitem|nostale) ;; *) echo "unknown arm: $ARM" >&2; exit 2 ;; esac
[[ -n $ARM && ${1:-} != selftest ]] && { echo "ARM is for selftest only; a real check keeps every guard" >&2; exit 2; }
command -v awk >/dev/null || { echo "awk is required" >&2; exit 2; }

# facts inventory <ini>: one machine line per host.
facts_inventory() {
  [[ -r $1 ]] || { echo "cannot read $1" >&2; return 2; }
  awk '
    BEGIN { mode = "hosts" }
    { sub(/\r$/, ""); line = $0; sub(/(^|[[:space:]])[#;].*$/, "", line) }
    line ~ /^[[:space:]]*$/ { next }
    line ~ /^[[:space:]]*\[/ {
      s = line; gsub(/^[[:space:]]*\[|\][[:space:]]*$/, "", s); mode = "hosts"
      if (s ~ /:children$/) mode = "children"
      else if (s ~ /:vars$/) mode = "vars"
      else if (s ~ /:/) { printf "a section the reader does not know: [%s]\n", s > "/dev/stderr"; bad = 1 }
      next }
    mode != "hosts" { next }
    { split(line, w, /[[:space:]]+/); first = (w[1] == "" ? w[2] : w[1]) }
    first ~ /\[/ { printf "a host range the reader does not expand: %s\n", first > "/dev/stderr"; bad = 1; next }
    { sub(/:[0-9]+$/, "", first) }
    first ~ /[:=]/ { printf "not an INI host line (a YAML inventory?): %s\n", first > "/dev/stderr"; bad = 1; next }
    { if (!(first in SEEN)) { SEEN[first] = 1; ORDER[++n] = first } }
    END {
      if (bad) exit 2
      if (!n) { print "no host in the inventory" > "/dev/stderr"; exit 2 }
      for (i = 1; i <= n; i++) print "thing machine " ORDER[i] }' "$1"
}

# facts zones <dir>: one domain line per zone file.
facts_zones() {
  [[ -d $1 && -r $1 ]] || { echo "cannot read the directory $1" >&2; return 2; }
  local f z n=0
  for f in "$1"/*; do
    [[ -f $f ]] || continue
    z=${f##*/}
    case $z in db.*|*.yaml|*.yml|*.json|*.zone|*.db) ;; *) continue ;; esac
    z=${z#db.}; z=${z%.yaml}; z=${z%.yml}; z=${z%.json}; z=${z%.zone}; z=${z%.db}
    [[ $z =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ && $z == *.* ]] || { echo "not a zone name: ${f##*/}" >&2; return 2; }
    echo "thing domain ${z,,}"; n=$((n + 1))
  done
  (( n > 0 )) || { echo "no zone file in $1" >&2; return 2; }
}

# check <facts>: prints one REFUSED line per broken promise and exits 1 if there is any, 0 if none.
check() {
  [[ -r $1 ]] || { echo "cannot read $1" >&2; return 2; }
  local today=${TODAY:-$(date +%F)}
  awk -v arm="$ARM" -v today="$today" '
    function refuse(guard, msg) { if (arm != "no" guard) { printf "REFUSED %-10s %s\n", guard, msg; n++ } }
    function val(s,   i) { i = index(s, "="); return substr(s, i + 1) }
    function days(d,   p, y, m, dd) { if (d !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/) return -1
      split(d, p, "-"); y = p[1] + 0; m = p[2] + 0; dd = p[3] + 0
      if (m < 1 || m > 12 || dd < 1 || dd > 31) return -1
      if (dd > (m == 2 ? ((y % 4 == 0 && y % 100 != 0) || y % 400 == 0 ? 29 : 28) : (m ~ /^(4|6|9|11)$/ ? 30 : 31))) return -1
      if (m <= 2) { y--; m += 12 }
      return 365 * y + int(y / 4) - int(y / 100) + int(y / 400) + int((153 * (m - 3) + 2) / 5) + dd }
    BEGIN { n = 0; KIND["hardware"]; KIND["services"]; KIND["subscriptions"]
      now = days(today); if (now < 0) { print "TODAY is not a date: " today > "/dev/stderr"; exit 2 } }
    { sub(/\r$/, ""); sub(/[[:space:]]+#.*$/, ""); $0 = $0 }
    /^[[:space:]]*(#|$)/ { next }
    $1 == "thing" && NF == 3 && $2 ~ /^(machine|domain|service)$/ { THING[$2 ":" $3] = 1; things++; next }
    $1 == "year" && NF == 4 && $2 ~ /^[0-9][0-9][0-9][0-9]$/ && $3 ~ /^written=/ && days(val($3)) >= 0 && $4 ~ /^currency=[A-Z][A-Z][A-Z]$/ {
      years++; YEAR = $2; WRITTEN = val($3); next }
    $1 == "total" && NF == 3 && ($2 in KIND) && $3 ~ /^[0-9]+(\.[0-9][0-9]?)?$/ {
      if ($2 in TOTAL) { printf "two totals for %s, line %d\n", $2, NR > "/dev/stderr"; bad = 1 }
      TOTAL[$2] = $3; next }
    $1 == "counted" && NF >= 3 && ($2 in KIND) && $3 ~ /^(machine|domain|service):[^[:space:]]+$/ {
      if (NF > 3) refuse("peritem", $3 " carries an amount of its own (" $4 "); only the kind has a total")
      if (($3 in WHERE) && WHERE[$3] != $2) refuse("twice", $3 " is counted under both " WHERE[$3] " and " $2)
      WHERE[$3] = $2; ORDER[++counted] = $3; next }
    { printf "malformed line %d: %s\n", NR, $0 > "/dev/stderr"; bad = 1 }
    END {
      if (!things) { print "no thing line: no catalogue was read" > "/dev/stderr"; bad = 1 }
      if (years > 1) { print "more than one year line: one facts file holds one year" > "/dev/stderr"; bad = 1 }
      if (bad) exit 2
      if (!years) refuse("total", "no year line: there is no yearly total")
      for (k in KIND) if (!(k in TOTAL)) refuse("total", "the year has no total for " k)
      if (years && (substr(WRITTEN, 1, 4) + 0 < YEAR + 0 || substr(WRITTEN, 1, 4) + 0 > YEAR + 1))
        refuse("stale", "the total for " YEAR " was written on " WRITTEN ", not in that year or the next")
      if (years && now - days(WRITTEN) > 400) refuse("stale", "the total for " YEAR " was written on " WRITTEN ", more than 400 days ago")
      if (years && days(WRITTEN) > now) refuse("stale", "the total for " YEAR " is dated " WRITTEN ", after today")
      for (t in THING) if (!(t in WHERE)) refuse("uncounted", t " costs money and is counted under no kind")
      for (i = 1; i <= counted; i++) if (!(ORDER[i] in THING) && !(ORDER[i] in GONE)) {
        GONE[ORDER[i]] = 1; refuse("gone", ORDER[i] " is counted and is in no catalogue line") }
      exit n > 0 ? 1 : 0 }' "$1"
}

selftest() {
  local d; d=$(mktemp -d "${TMPDIR:-/tmp}/drill-costs.XXXXXX") || exit 2
  trap 'rm -rf "$d"' EXIT
  # The collectors, on a made-up inventory and zone directory.
  cat >"$d/inventory.ini" <<'EOF'
# a host with no group, a server named twice, a cloud machine, variables and children
mon1
[servers]
web1 ansible_host=10.0.1.11 # a comment after a space
db1:2222  ansible_host=10.0.1.12
[cloud]
edge1 ansible_host=edge1.example.org
[cloud:vars]
ansible_user=automation
[frontends]
web1
[all_servers:children]
servers
EOF
  mkdir -p "$d/zones/sub"
  : >"$d/zones/example.org.yaml"; : >"$d/zones/db.Example.net"; : >"$d/zones/.hidden"; : >"$d/zones/README.md"
  local got want
  got=$(facts_inventory "$d/inventory.ini") || { echo "facts inventory could not run" >&2; exit 2; }
  want=$'thing machine mon1\nthing machine web1\nthing machine db1\nthing machine edge1'
  if [[ $got != "$want" ]]; then echo "facts inventory wrote the wrong lines: $got" >&2; exit 2; fi
  printf '[servers]\nweb[01:02]\n' >"$d/range.ini"
  if facts_inventory "$d/range.ini" >/dev/null 2>&1; then echo "facts inventory read a host range instead of stopping" >&2; exit 2; fi
  printf 'all:\n  hosts:\n    web1:\n' >"$d/yaml.ini"
  if facts_inventory "$d/yaml.ini" >/dev/null 2>&1; then echo "facts inventory read a YAML inventory instead of stopping" >&2; exit 2; fi
  got=$(facts_zones "$d/zones" | sort) || { echo "facts zones could not run" >&2; exit 2; }
  want=$'thing domain example.net\nthing domain example.org'
  if [[ $got != "$want" ]]; then echo "facts zones wrote the wrong lines: $got" >&2; exit 2; fi
  echo "ok    collectors       read hosts once each and zones by file name, skip the rest, stop on a range"
  cat >"$d/facts" <<'EOF'
# three machines (one rented), two domains, one paid service; the year written last month
thing machine web1
thing machine db1
thing machine edge1
thing domain example.org
thing domain example.net
thing service mail-provider
year 2026 written=2026-11-15 currency=EUR
total hardware 1800
total services 540.00
total subscriptions 210.5
counted hardware machine:web1   # bought in 2024, counted with nothing this year
counted hardware machine:db1
counted services machine:edge1
counted subscriptions domain:example.org
counted subscriptions domain:example.net
counted subscriptions service:mail-provider
EOF
  printf 'thing machine web1\ntotal hardware 12,50\n' >"$d/badamount.facts"
  TODAY=2026-12-09 check "$d/badamount.facts" >/dev/null 2>&1; [[ $? == 2 ]] || { echo "the check read a malformed amount instead of stopping" >&2; exit 2; }
  printf 'thing machine web1\nyear 2026 written=2026-02-31 currency=EUR\n' >"$d/baddate.facts"
  TODAY=2026-12-09 check "$d/baddate.facts" >/dev/null 2>&1; [[ $? == 2 ]] || { echo "the check read an impossible date instead of stopping" >&2; exit 2; }
  local fails=0 wrong=()
  run_case() {
    local name=$1 guard=$2 f out rc
    f="$d/$name.facts"
    sed -E "$3" "$d/facts" >"$f"
    if [[ $name != as-published ]] && cmp -s "$f" "$d/facts"; then echo "case $name changed nothing" >&2; exit 2; fi
    out=$(TODAY=2026-12-09 check "$f"); rc=$?
    (( rc == 2 )) && { echo "case $name could not run" >&2; exit 2; }
    if [[ $name == as-published ]]; then
      want=pass; [[ $rc == 0 && -z $out ]] && got=pass || got=fail
    else
      want=refused; grep -q "^REFUSED $guard " <<<"$out" && [[ $(grep -c '^REFUSED' <<<"$out") == 1 ]] && got=refused || got=missed
    fi
    if [[ $got == "$want" ]]; then printf 'ok    %-17s %s\n' "$name" "$got, as it must"
    else printf 'WRONG %-17s %s, not %s\n' "$name" "$got" "$want"; fails=$((fails + 1)); wrong+=("$guard"); fi
  }
  run_case as-published     -         ''
  run_case no-year          total     '/^year /d'
  run_case kind-missing     total     '/^total services /d'
  run_case new-machine      uncounted 's/^thing machine edge1$/thing machine edge1\nthing machine web2/'
  run_case counted-twice    twice     's/^counted subscriptions domain:example.net$/counted subscriptions domain:example.net\ncounted services domain:example.net/'
  run_case retired-machine  gone      '/^thing machine db1$/d'
  run_case per-item         peritem   's/^counted services machine:edge1$/counted services machine:edge1 540.00/'
  run_case written-long-ago stale     's/^year 2026 written=2026-11-15/year 2025 written=2025-10-01/'
  run_case dated-ahead      stale     's/written=2026-11-15/written=2027-01-01/'
  run_case old-year-redated stale     's/^year 2026 /year 2024 /'
  if [[ -z $ARM ]]; then
    (( fails == 0 )) && { echo "proved: every guard refuses its own cases"; exit 0; }
    echo "NOT proved: $fails case(s) wrong"; exit 1
  fi
  local w others=0
  for w in "${wrong[@]}"; do [[ $w == "${ARM#no}" ]] || others=$((others + 1)); done
  if (( fails >= 1 && others == 0 )); then
    echo "arm $ARM: exactly its own $fails case(s) came out wrong, so that guard is what catches them"; exit 0; fi
  echo "arm $ARM: ${fails} case(s) wrong (${wrong[*]:-none}); the drill cannot tell"; exit 1
}

case ${1:-} in
  facts)
    [[ $# == 3 ]] || { echo "usage: $0 facts inventory <inventory.ini> | facts zones <dir>" >&2; exit 2; }
    case $2 in
      inventory) facts_inventory "$3"; exit $? ;;
      zones)     facts_zones "$3"; exit $? ;;
      *) echo "usage: $0 facts inventory <inventory.ini> | facts zones <dir>" >&2; exit 2 ;;
    esac ;;
  check)    [[ $# == 2 ]] || { echo "usage: $0 check <facts>" >&2; exit 2; }; check "$2"; exit $? ;;
  selftest) selftest ;;
  *)        echo "usage: $0 facts inventory|zones <path> | check <facts> | selftest" >&2; exit 2 ;;
esac
