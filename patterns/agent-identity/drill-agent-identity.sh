#!/usr/bin/env bash
# drill-agent-identity.sh: each agent's identity keeps its six promises. At every door an agent presents its own
# credential, never a person's or one it shares; its keys and passwords were born on its own machine; any one agent
# can be cut off at each door without touching another; it holds no secret that neither its code reads nor a
# declaration explains; its certificate names the environment of the machine it runs on; and that certificate lives
# a day, so that stopping its renewal is a revocation that needs no list.
#
#   ./drill-agent-identity.sh facts <ground-env> <cert.pem>...   # certificates as fact lines
#   ./drill-agent-identity.sh check <facts>       # exit 0 when the facts keep every promise
#   ./drill-agent-identity.sh selftest            # the collector, then the check on an example: one passing, six broken
#   ARM=<noown|noborn|noalone|noleast|noenv|nolife> ./drill-agent-identity.sh selftest
#
# facts reads each certificate's common name (<agent>@<environment>) and lifetime, never a key. The other lines come
# from the places that know them: one door line per agent and door (the code host, the password manager, the
# service certificate, the servers), from each door's own account list; and one grant line per item an agent can read,
# from the password manager's membership and your derivation of what each agent's code reads. One fact per line:
#   door <agent> <door> own=<0|1> born=<here|elsewhere> alone=<0|1>
#   grant <agent> <item> derived=<0|1> declared=<0|1>
#   cert <cn> ground=<env> life_h=<n>
# Agents, doors and items are single words (no spaces). own=1: the agent signs in with an account or key that is its
# alone. born=here: the key or password was made on the agent's own machine and has not been copied off it. alone=1:
# the door can disable this agent's credential on this machine and nothing else with it. Lifetimes are rounded up to
# the hour after allowing five minutes for a CA that backdates the start (step-ca backdates by one). GNU date is required. Tunable through the environment: MAX_LIFE_H (default 24).
# Exit codes, the same in every neenv drill: 0 the run proved what it set out to; 1 it did not; 2 it could not run.
# With ARM, one guard is removed from the check, and selftest exits 0 only when exactly that guard's case came out
# wrong and every other case came out as it must. ARM is refused outside selftest.
set -u
set -o pipefail
ARM=${ARM:-}
case $ARM in ''|noown|noborn|noalone|noleast|noenv|nolife) ;; *) echo "unknown arm: $ARM" >&2; exit 2 ;; esac
[[ -n $ARM && ${1:-} != selftest ]] && { echo "ARM is for selftest only; a real check keeps every guard" >&2; exit 2; }
command -v awk >/dev/null || { echo "awk is required" >&2; exit 2; }

# facts <ground-env> <cert>...: one cert line per certificate.
facts() {
  command -v openssl >/dev/null || { echo "openssl is required for facts" >&2; return 2; }
  local env=$1 c cn start end; shift
  [[ $env =~ ^[a-z][a-z0-9-]*$ ]] || { echo "not an environment name: $env" >&2; return 2; }
  for c in "$@"; do
    [[ -r $c ]] || { echo "cannot read $c" >&2; return 2; }
    cn=$(openssl x509 -in "$c" -noout -subject -nameopt multiline 2>/dev/null | sed -nE 's/^[[:space:]]*commonName[[:space:]]*=[[:space:]]*//p')
    [[ -n $cn && $cn != *[[:space:]]* ]] || { echo "no usable common name in $c" >&2; return 2; }
    start=$(date -d "$(openssl x509 -in "$c" -noout -startdate | sed 's/^notBefore=//')" +%s) || return 2
    end=$(date -d "$(openssl x509 -in "$c" -noout -enddate | sed 's/^notAfter=//')" +%s) || return 2
    echo "cert $cn ground=$env life_h=$(( (end - start - 300 + 3599) / 3600 ))"
  done
}

# check <facts>: prints one REFUSED line per broken promise and exits 1 if there is any, 0 if none.
check() {
  [[ -r $1 ]] || { echo "cannot read $1" >&2; return 2; }
  awk -v arm="$ARM" -v max="${MAX_LIFE_H:-24}" '
    function refuse(guard, msg) { if (arm != "no" guard) { printf "REFUSED %-6s %s\n", guard, msg; n++ } }
    function val(s,   i) { i = index(s, "="); return substr(s, i + 1) }
    BEGIN { n = 0 }
    /^[[:space:]]*(#|$)/ { next }
    $1 == "door" && NF == 6 && $4 ~ /^own=[01]$/ && $5 ~ /^born=(here|elsewhere)$/ && $6 ~ /^alone=[01]$/ {
      doors++
      if (val($4) != "1") refuse("own", $2 " reaches " $3 " with a credential that is not its own")
      if (val($5) != "here") refuse("born", $2 "\x27s credential at " $3 " was made off its own machine")
      if (val($6) != "1") refuse("alone", $2 " cannot be cut off at " $3 " without cutting off another")
      next }
    $1 == "grant" && NF == 5 && $4 ~ /^derived=[01]$/ && $5 ~ /^declared=[01]$/ {
      if (val($4) != "1" && val($5) != "1") refuse("least", $2 " can read " $3 " and neither its code nor a declaration says why")
      next }
    $1 == "cert" && NF == 4 && $3 ~ /^ground=[a-z][a-z0-9-]*$/ && $4 ~ /^life_h=[0-9]+$/ {
      certs++; e = $2; sub(/^[^@]*@/, "", e)
      if ($2 !~ /^[^@]+@[^@]+$/) refuse("env", $2 " is not <who>@<environment>")
      else if (e != val($3)) refuse("env", $2 " runs on a " val($3) " machine and names another environment")
      if (val($4) + 0 > max) refuse("life", $2 " lives " val($4) " hours; stopping its renewal takes that long to cut it off")
      next }
    { printf "malformed line %d: %s\n", NR, $0 > "/dev/stderr"; bad = 1 }
    END { if (!doors) { print "no door line: nothing was measured" > "/dev/stderr"; bad = 1 }
          if (!certs) { print "no cert line: no certificate was measured" > "/dev/stderr"; bad = 1 }
          if (bad) exit 2; exit n > 0 ? 1 : 0 }' "$1"
}

selftest() {
  command -v openssl >/dev/null || { echo "openssl is required for selftest" >&2; exit 2; }
  local d; d=$(mktemp -d "${TMPDIR:-/tmp}/drill-agent-identity.XXXXXX") || exit 2
  trap 'rm -rf "$d"' EXIT
  # The collector, on two made-up certificates: a day-long one for app1@dev, and a year-long one for app1@production.
  mkcert() {   # <cn> <seconds> <out>
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout "$d/k.pem" -out "$d/ca.pem" \
      -days 1 -subj "/CN=Example Workload CA" 2>/dev/null || { echo "openssl could not make a test CA" >&2; exit 2; }
    openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout "$d/l.pem" -subj "/CN=$1" 2>/dev/null |
      openssl x509 -req -CA "$d/ca.pem" -CAkey "$d/k.pem" -not_before "$(date -u +%Y%m%d%H%M%SZ)" \
        -not_after "$(date -u -d "+$2 seconds" +%Y%m%d%H%M%SZ)" -out "$3" 2>/dev/null \
      || { echo "openssl could not sign a test certificate (x509 -not_before needs OpenSSL 3.4 or later)" >&2; exit 2; }
  }
  mkcert app1@dev 86400 "$d/day.pem"
  mkcert app1@production 31536000 "$d/year.pem"
  local got want
  got=$(facts dev "$d/day.pem" "$d/year.pem") || { echo "facts could not run" >&2; exit 2; }
  want=$'cert app1@dev ground=dev life_h=24\ncert app1@production ground=dev life_h=8760'
  if [[ $got != "$want" ]]; then echo "facts wrote the wrong lines: $got" >&2; exit 2; fi
  echo "ok    collector      reads each certificate's name and lifetime"
  cat >"$d/facts" <<'EOF'
# two agents on one development machine
door app1 code-host own=1 born=here alone=1
door app1 password-manager own=1 born=here alone=1
door infra code-host own=1 born=here alone=1
door infra servers own=1 born=here alone=1
grant app1 app1-db-password derived=1 declared=0
grant app1 test-login derived=0 declared=1
cert app1@dev ground=dev life_h=24
cert infra@dev ground=dev life_h=24
EOF
  local fails=0 wrong=()
  run_case() {
    local name=$1 guard=$2 f out rc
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
  run_case as-published -     ''
  run_case borrowed     own   's/^door app1 code-host own=1/door app1 code-host own=0/'
  run_case copied-key   born  's/^door infra servers own=1 born=here/door infra servers own=1 born=elsewhere/'
  run_case shared       alone 's/^door app1 password-manager own=1 born=here alone=1$/door app1 password-manager own=1 born=here alone=0/'
  run_case unexplained  least 's/^grant app1 test-login derived=0 declared=1$/grant app1 test-login derived=0 declared=0/'
  run_case wrong-env    env   's/^cert infra@dev ground=dev/cert infra@production ground=dev/'
  run_case long-lived   life  's/^cert app1@dev ground=dev life_h=24$/cert app1@dev ground=dev life_h=8760/'
  if [[ -z $ARM ]]; then
    (( fails == 0 )) && { echo "proved: every guard refuses its own case"; exit 0; }
    echo "NOT proved: $fails case(s) wrong"; exit 1
  fi
  if (( fails == 1 )) && [[ ${wrong[0]} == "${ARM#no}" ]]; then
    echo "arm $ARM: exactly its own case came out wrong, so that guard is what catches it"; exit 0; fi
  echo "arm $ARM: ${fails} case(s) wrong (${wrong[*]:-none}); the drill cannot tell"; exit 1
}

case ${1:-} in
  facts)    [[ $# -ge 3 ]] || { echo "usage: $0 facts <ground-env> <cert.pem>..." >&2; exit 2; }; shift; facts "$@"; exit $? ;;
  check)    [[ $# == 2 ]] || { echo "usage: $0 check <facts>" >&2; exit 2; }; check "$2"; exit $? ;;
  selftest) selftest ;;
  *)        echo "usage: $0 facts <ground-env> <cert.pem>... | check <facts> | selftest" >&2; exit 2 ;;
esac
