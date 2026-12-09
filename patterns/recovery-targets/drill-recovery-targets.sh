#!/usr/bin/env bash
# drill-recovery-targets.sh: every store has a recovery point and a recovery time, the schedule can meet the point,
# and the latest copy and restore met both.
#
#   ./drill-recovery-targets.sh check <targets> <measured>   # exit 0 when every store meets its targets
#   ./drill-recovery-targets.sh selftest                      # the check on example files: one passing case, five broken
#   ARM=<nocover|nomeasure|noschedule|nostale|noslow> ./drill-recovery-targets.sh selftest
#
# targets:  store point_h time_s interval_h      (one store per line, # starts a comment)
# measured: store age_h restore_s
# Exit codes, the same in every neenv drill: 0 the run proved what it set out to; 1 it did not; 2 it could not run.
# With ARM, one guard is removed from the check, and selftest exits 0 only when exactly that guard's case came out
# wrong and every other case came out as it must.
set -u
set -o pipefail
ARM=${ARM:-}
case $ARM in ''|nocover|nomeasure|noschedule|nostale|noslow) ;; *) echo "unknown arm: $ARM" >&2; exit 2 ;; esac
command -v awk >/dev/null || { echo "awk is required" >&2; exit 2; }

# check <targets> <measured>: prints one REFUSED line per breach and exits 1 if there is any, 0 if none.
check() {
  [[ -r $1 && -r $2 ]] || { echo "cannot read $1 or $2" >&2; return 2; }
  awk -v arm="$ARM" '
    FNR == 1 { file++ }
    /^[[:space:]]*(#|$)/ { next }
    NF < (file == 1 ? 4 : 3) { printf "malformed line in %s: %s\n", FILENAME, $0 > "/dev/stderr"; bad = 1; next }
    file == 1 { point[$1] = $2; time[$1] = $3; every[$1] = $4; next }
    file == 2 { age[$1] = $2; took[$1] = $3; next }
    END {
      if (bad) exit 2
      n = 0
      for (s in age)
        if (!(s in point) && arm != "nocover") { printf "REFUSED cover     %s is measured but has no target\n", s; n++ }
      for (s in point) {
        if (!(s in age)) {
          if (arm != "nomeasure") { printf "REFUSED measure   %s has a target but no measurement: it is not being kept\n", s; n++ }
          continue
        }
        if (point[s] + 0 < every[s] + 0 && arm != "noschedule") {
          printf "REFUSED schedule  %s: a %sh point cannot be met by a copy every %sh\n", s, point[s], every[s]; n++ }
        if (age[s] + 0 > point[s] + 0 && arm != "nostale") {
          printf "REFUSED stale     %s: newest copy %sh old, point %sh\n", s, age[s], point[s]; n++ }
        if (took[s] + 0 > time[s] + 0 && arm != "noslow") {
          printf "REFUSED slow      %s: restore took %ss, time %ss\n", s, took[s], time[s]; n++ }
      }
      exit n > 0 ? 1 : 0
    }' "$1" "$2"
}

selftest() {
  local d; d=$(mktemp -d "${TMPDIR:-/tmp}/drill-recovery.XXXXXX") || exit 2
  trap 'rm -rf "$d"' EXIT
  cat >"$d/targets" <<'EOF'
# store            point_h  time_s  interval_h
accounts-db        26       900     24
accounts-db-twin   30       900     24
door-db            26       300     24
files              26       3600    24
router-config      26       60      24
EOF
  cat >"$d/measured" <<'EOF'
# store            age_h  restore_s
accounts-db        5.1    41
accounts-db-twin   3.8    41
door-db            6.0    22
files              4.4    310
router-config      4.0    1
EOF
  local fails=0 wrong=()
  # case <name> <guard it proves> <sed on targets> <sed on measured>: the as-published case must pass; each broken
  # case must be refused on exactly its own line. Under ARM, the case whose guard was removed must come out wrong.
  run_case() {
    local name=$1 guard=$2 t m out rc want
    mkdir -p "$d/$name"; t="$d/$name/targets"; m="$d/$name/measured"
    sed -E "$3" "$d/targets" >"$t"; sed -E "$4" "$d/measured" >"$m"
    if [[ $name != as-published ]] && cmp -s "$t" "$d/targets" && cmp -s "$m" "$d/measured"; then
      echo "case $name changed nothing" >&2; exit 2; fi
    out=$(check "$t" "$m"); rc=$?
    (( rc == 2 )) && { echo "case $name could not run" >&2; exit 2; }
    if [[ $name == as-published ]]; then
      want=pass; [[ $rc == 0 && -z $out ]] && got=pass || got=fail
    else
      want=refused; grep -q "^REFUSED $guard " <<<"$out" && [[ $(grep -c '^REFUSED' <<<"$out") == 1 ]] && got=refused || got=missed
    fi
    if [[ $got == "$want" ]]; then printf 'ok    %-14s %s\n' "$name" "$got, as it must"
    else printf 'WRONG %-14s %s, not %s\n' "$name" "$got" "$want"; fails=$((fails + 1)); wrong+=("$guard"); fi
  }
  run_case as-published  -        ''                                         ''
  run_case untargeted    cover    ''                                         '$a mail-queue 2.0 5'
  run_case unmeasured    measure  '$a search-index 26 600 24'                 ''
  run_case impossible    schedule 's/^(door-db +)26 /\112 /'                 ''
  run_case stale         stale    ''                                         's/^(files +)4\.4 /\131.0 /'
  run_case slow          slow     ''                                         's/^(router-config +4\.0 +)1$/\1240/'
  if [[ -z $ARM ]]; then
    (( fails == 0 )) && { echo "proved: every guard refuses its own case"; exit 0; }
    echo "NOT proved: $fails case(s) wrong"; exit 1
  fi
  if (( fails == 1 )) && [[ ${wrong[0]} == "${ARM#no}" ]]; then
    echo "arm $ARM: exactly its own case came out wrong, so that guard is what catches it"; exit 0; fi
  echo "arm $ARM: ${fails} case(s) wrong (${wrong[*]:-none}); the drill cannot tell"; exit 1
}

case ${1:-} in
  check)    [[ $# == 3 ]] || { echo "usage: $0 check <targets> <measured>" >&2; exit 2; }; check "$2" "$3"; exit $? ;;
  selftest) selftest ;;
  *)        echo "usage: $0 check <targets> <measured> | selftest" >&2; exit 2 ;;
esac
