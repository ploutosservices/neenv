#!/usr/bin/env bash
# drill-watching.sh: the watching keeps its five promises. Every alert says what to do first; an alert with no
# owner still reaches someone; a dead-man alert proves the alerting itself is alive; a check that stops running is
# an alert, not a quiet estate; and every silence says who set it and why.
#
#   ./drill-watching.sh facts <rules.json> <silences.json> <default-receiver|->  # the live state as fact lines
#   ./drill-watching.sh check <facts>       # exit 0 when the facts keep every promise
#   ./drill-watching.sh selftest            # the check on an example: one passing case, five broken
#   ARM=<noaction|noowner|nodeadman|nostale|noreason> ./drill-watching.sh selftest
#
# rules.json is Prometheus's GET /api/v1/rules; silences.json is Alertmanager's GET /api/v2/silences (or
# `amtool silence query -o json`); the default receiver is the top of the Alertmanager route (`-` for none).
# facts: one per line (# starts a comment):
#   rule <name> action=<0|1> owner=<label|-> kind=<deadman|check-ok|check-stale|other>
#   route default=<receiver|->
#   silence <id> author=<name|-> comment=<0|1>
# Exit codes, the same in every neenv drill: 0 the run proved what it set out to; 1 it did not; 2 it could not run.
# With ARM, one guard is removed from the check, and selftest exits 0 only when exactly that guard's case came out
# wrong and every other case came out as it must.
set -u
set -o pipefail
ARM=${ARM:-}
case $ARM in ''|noaction|noowner|nodeadman|nostale|noreason) ;; *) echo "unknown arm: $ARM" >&2; exit 2 ;; esac
command -v awk >/dev/null || { echo "awk is required" >&2; exit 2; }

# facts <rules.json> <silences.json> <default>: the live configuration as the lines check reads.
facts() {
  command -v python3 >/dev/null || { echo "python3 is required for facts" >&2; return 2; }
  python3 - "$1" "$2" "$3" <<'EOF'
import json, sys
rules, silences, default = sys.argv[1:4]
groups = json.load(open(rules))["data"]["groups"]
for g in groups:
    for r in g["rules"]:
        if r.get("type") != "alerting":
            continue
        q = " ".join(r.get("query", "").split())
        kind = ("deadman" if q == "vector(1)" else
                "check-stale" if "last_run_timestamp_seconds" in q else
                "check-ok" if q.startswith("estate_check_ok") else "other")
        action = 1 if r.get("annotations", {}).get("action", "").strip() else 0
        owner = r.get("labels", {}).get("owner") or "-"
        print(f"rule {r['name']} action={action} owner={owner} kind={kind}")
print(f"route default={default or '-'}")
for s in json.load(open(silences)):
    if s.get("status", {}).get("state", "active") != "active":
        continue
    author = (s.get("createdBy") or "-").replace(" ", "_")
    comment = 1 if (s.get("comment") or "").strip() else 0
    print(f"silence {s['id']} author={author} comment={comment}")
EOF
}

# check <facts>: prints one REFUSED line per broken promise and exits 1 if there is any, 0 if none.
check() {
  [[ -r $1 ]] || { echo "cannot read $1" >&2; return 2; }
  awk -v arm="$ARM" '
    function refuse(guard, msg) { if (arm != "no" guard) { printf "REFUSED %-8s %s\n", guard, msg; n++ } }
    function val(s,   i) { i = index(s, "="); return substr(s, i + 1) }
    BEGIN { n = 0; deadman = 0; checkok = 0; stale = 0; unowned = ""; dflt = "" }
    /^[[:space:]]*(#|$)/ { next }
    $1 == "rule" && NF == 5 {
      if (val($3) != "1") refuse("action", "alert " $2 " says nothing about what to do first")
      if (val($4) == "-") unowned = unowned " " $2
      k = val($5)
      if (k == "deadman") deadman = 1; else if (k == "check-ok") checkok = 1; else if (k == "check-stale") stale = 1
      next }
    $1 == "route" && NF == 2 { dflt = val($2); next }
    $1 == "silence" && NF == 4 {
      if (val($3) == "-" || val($4) != "1") refuse("reason", "silence " $2 " does not say who set it and why")
      next }
    { printf "malformed line %d: %s\n", NR, $0 > "/dev/stderr"; bad = 1 }
    END {
      if (bad) exit 2
      if (unowned != "" && (dflt == "" || dflt == "-")) refuse("owner", "alert(s)" unowned " have no owner and the route has no default")
      if (!deadman) refuse("deadman", "no alert fires for ever, so silent alerting looks like a quiet estate")
      if (checkok && !stale) refuse("stale", "checks are judged but a check that stops running raises nothing")
      exit n > 0 ? 1 : 0 }' "$1"
}

selftest() {
  local d; d=$(mktemp -d "${TMPDIR:-/tmp}/drill-watch.XXXXXX") || exit 2
  trap 'rm -rf "$d"' EXIT
  cat >"$d/facts" <<'EOF'
# an estate's watching, as it runs
rule Watchdog action=1 owner=ops kind=deadman
rule CheckFailing action=1 owner=- kind=check-ok
rule CheckStale action=1 owner=- kind=check-stale
rule DiskSpaceLow action=1 owner=- kind=other
rule BackupStale action=1 owner=ops kind=other
route default=ops
silence 5f1c author=ops comment=1
EOF
  local fails=0 wrong=()
  # run_case <name> <guard it proves> <sed on the facts>: the as-published case must pass; each broken case must be
  # refused on exactly its own line. Under ARM, the case whose guard was removed must come out wrong.
  run_case() {
    local name=$1 guard=$2 f out rc want got
    f="$d/$name.facts"
    sed -E "$3" "$d/facts" >"$f"
    if [[ $name != as-published ]] && cmp -s "$f" "$d/facts"; then echo "case $name changed nothing" >&2; exit 2; fi
    out=$(check "$f"); rc=$?
    (( rc == 2 )) && { echo "case $name could not run" >&2; exit 2; }
    if [[ $name == as-published ]]; then
      want=pass; [[ $rc == 0 && -z $out ]] && got=pass || got=fail
    else
      want=refused; grep -q "^REFUSED $guard " <<<"$out" && [[ $(grep -c '^REFUSED' <<<"$out") == 1 ]] && got=refused || got=missed
    fi
    if [[ $got == "$want" ]]; then printf 'ok    %-14s %s\n' "$name" "$got, as it must"
    else printf 'WRONG %-14s %s, not %s\n' "$name" "$got" "$want"; fails=$((fails + 1)); wrong+=("$guard"); fi
  }
  run_case as-published -       ''
  run_case no-runbook   action  's/^rule DiskSpaceLow action=1/rule DiskSpaceLow action=0/'
  run_case nobody       owner   's/^route default=ops$/route default=-/'
  run_case blind        deadman '/^rule Watchdog /d'
  run_case stopped      stale   '/^rule CheckStale /d'
  run_case muted        reason  's/^silence 5f1c author=ops comment=1$/silence 5f1c author=ops comment=0/'
  if [[ -z $ARM ]]; then
    (( fails == 0 )) && { echo "proved: every guard refuses its own case"; exit 0; }
    echo "NOT proved: $fails case(s) wrong"; exit 1
  fi
  if (( fails == 1 )) && [[ ${wrong[0]} == "${ARM#no}" ]]; then
    echo "arm $ARM: exactly its own case came out wrong, so that guard is what catches it"; exit 0; fi
  echo "arm $ARM: ${fails} case(s) wrong (${wrong[*]:-none}); the drill cannot tell"; exit 1
}

case ${1:-} in
  facts)    [[ $# == 4 ]] || { echo "usage: $0 facts <rules.json> <silences.json> <default-receiver|->" >&2; exit 2; }; facts "$2" "$3" "$4"; exit $? ;;
  check)    [[ $# == 2 ]] || { echo "usage: $0 check <facts>" >&2; exit 2; }; check "$2"; exit $? ;;
  selftest) selftest ;;
  *)        echo "usage: $0 facts <rules.json> <silences.json> <default> | check <facts> | selftest" >&2; exit 2 ;;
esac
