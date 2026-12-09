#!/usr/bin/env bash
# drill-moving-a-store.sh: a move of a store of record from an old engine to a new one keeps one recorded state,
# lets no write reach the wrong store, boots nothing on the new store before the drain, refuses the cheap way back
# once the new store has been written, and proves the old store was left untouched.
#
#   ./drill-moving-a-store.sh check <events>    # replay a move's event log: exit 0 when no rule was broken
#   ./drill-moving-a-store.sh selftest          # the check on an example log: one passing case, six broken
#   ARM=<noorder|noparity|noboot|nowrite|noundo|nountouched> ./drill-moving-a-store.sh selftest
#
# events: one per line, in the order they happened (# starts a comment):
#   drain              the drain starts: old -> draining
#   sessions <n>       the old store's write login has <n> other sessions open
#   parity <n>         the whole-row compare of every table found <n> differences
#   drained            the drain records drained (and the old store's change-log position)
#   undrain            back to old, from draining or drained
#   boot <old|new>     a service starts on the old or the new store
#   write <old|new>    a write transaction commits on the old or the new store
#   undo               back from new to drained, the way back without a restore
#   oldchanges <n>     the old store's change log holds <n> changes to the application's data since the drain
# Exit codes, the same in every neenv drill: 0 the run proved what it set out to; 1 it did not; 2 it could not run.
# With ARM, one guard is removed from the check, and selftest exits 0 only when exactly that guard's case came out
# wrong and every other case came out as it must.
set -u
set -o pipefail
ARM=${ARM:-}
case $ARM in ''|noorder|noparity|noboot|nowrite|noundo|nountouched) ;; *) echo "unknown arm: $ARM" >&2; exit 2 ;; esac
command -v awk >/dev/null || { echo "awk is required" >&2; exit 2; }

# check <events>: prints one REFUSED line per broken rule and exits 1 if there is any, 0 if none.
check() {
  [[ -r $1 ]] || { echo "cannot read $1" >&2; return 2; }
  awk -v arm="$ARM" '
    function refuse(guard, msg) { if (arm != "no" guard) { printf "REFUSED %-9s line %d: %s\n", guard, NR, msg; n++; return 1 } return 0 }
    BEGIN { state = "old"; sessions = -1; diffs = -1; firstwrite = 0; n = 0 }
    /^[[:space:]]*(#|$)/ { next }
    $1 == "drain" {
      if (state != "old") { if (refuse("order", "drain from " state ", not old")) next }
      state = "draining"; sessions = -1; diffs = -1; next }
    $1 == "sessions" && NF == 2 { sessions = $2 + 0; next }
    $1 == "parity" && NF == 2 { diffs = $2 + 0; next }
    $1 == "drained" {
      if (state != "draining") { if (refuse("order", "drained from " state ", not draining")) next }
      if (sessions != 0 || diffs != 0)
        refuse("parity", "drained with " (sessions < 0 ? "no session count" : sessions " open write session(s)") \
               " and " (diffs < 0 ? "no row compare" : diffs " row difference(s)"))
      state = "drained"; next }
    $1 == "undrain" {
      if (state != "draining" && state != "drained") { if (refuse("order", "undrain from " state)) next }
      state = "old"; next }
    $1 == "boot" && NF == 2 {
      if ($2 == "new") {
        if (state == "drained") { state = "new"; next }
        if (state != "new") refuse("boot", "a service booted on the new store from " state ", not drained")
        next }
      if ($2 == "old") { if (state == "new") refuse("boot", "a service booted on the old store after the move"); next }
      printf "malformed line %d: %s\n", NR, $0 > "/dev/stderr"; bad = 1; next }
    $1 == "write" && NF == 2 {
      if ($2 != "old" && $2 != "new") { printf "malformed line %d: %s\n", NR, $0 > "/dev/stderr"; bad = 1; next }
      if ($2 != state) { refuse("write", "a write committed on the " $2 " store while the record says " state); next }
      if ($2 == "new") firstwrite = 1
      next }
    $1 == "undo" {
      if (state != "new") { if (refuse("order", "undo from " state ", not new")) next }
      if (firstwrite) { if (refuse("undo", "undo after the new store took a write: the way back is a restore")) next }
      state = "drained"; next }
    $1 == "oldchanges" && NF == 2 {
      if ((state == "drained" || state == "new") && $2 + 0 > 0)
        refuse("untouched", $2 " change(s) on the old store since the drain")
      next }
    { printf "malformed line %d: %s\n", NR, $0 > "/dev/stderr"; bad = 1 }
    END { if (bad) exit 2; exit n > 0 ? 1 : 0 }' "$1"
}

selftest() {
  local d; d=$(mktemp -d "${TMPDIR:-/tmp}/drill-move.XXXXXX") || exit 2
  trap 'rm -rf "$d"' EXIT
  cat >"$d/events" <<'EOF'
# one ground's move, as it ran
write old
drain
sessions 0
parity 0
drained
oldchanges 0
boot new
boot new
write new
oldchanges 0
EOF
  local fails=0 wrong=()
  # run_case <name> <guard it proves> <sed on the log>: the as-published case must pass; each broken case must be
  # refused on exactly its own line. Under ARM, the case whose guard was removed must come out wrong.
  run_case() {
    local name=$1 guard=$2 e out rc want got
    e="$d/$name.events"
    sed -E "$3" "$d/events" >"$e"
    if [[ $name != as-published ]] && cmp -s "$e" "$d/events"; then echo "case $name changed nothing" >&2; exit 2; fi
    out=$(check "$e"); rc=$?
    (( rc == 2 )) && { echo "case $name could not run" >&2; exit 2; }
    if [[ $name == as-published ]]; then
      want=pass; [[ $rc == 0 && -z $out ]] && got=pass || got=fail
    else
      want=refused; grep -q "^REFUSED $guard " <<<"$out" && [[ $(grep -c '^REFUSED' <<<"$out") == 1 ]] && got=refused || got=missed
    fi
    if [[ $got == "$want" ]]; then printf 'ok    %-14s %s\n' "$name" "$got, as it must"
    else printf 'WRONG %-14s %s, not %s\n' "$name" "$got" "$want"; fails=$((fails + 1)); wrong+=("$guard"); fi
  }
  run_case as-published -         ''
  run_case out-of-order order     '$a undrain'
  run_case unproved     parity    's/^parity 0$/parity 3/'
  run_case early-boot   boot      's/^drain$/drain\nboot new/'
  run_case stray-write  write     's/^drained$/drained\nwrite old/'
  run_case late-undo    undo      '$a undo'
  run_case touched      untouched '$s/^oldchanges 0$/oldchanges 2/'
  if [[ -z $ARM ]]; then
    (( fails == 0 )) && { echo "proved: every guard refuses its own case"; exit 0; }
    echo "NOT proved: $fails case(s) wrong"; exit 1
  fi
  if (( fails == 1 )) && [[ ${wrong[0]} == "${ARM#no}" ]]; then
    echo "arm $ARM: exactly its own case came out wrong, so that guard is what catches it"; exit 0; fi
  echo "arm $ARM: ${fails} case(s) wrong (${wrong[*]:-none}); the drill cannot tell"; exit 1
}

case ${1:-} in
  check)    [[ $# == 2 ]] || { echo "usage: $0 check <events>" >&2; exit 2; }; check "$2"; exit $? ;;
  selftest) selftest ;;
  *)        echo "usage: $0 check <events> | selftest" >&2; exit 2 ;;
esac
