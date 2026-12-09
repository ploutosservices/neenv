#!/usr/bin/env bash
# drill-first-day.sh: the first day keeps its six promises. Every credential is in the password manager before it
# is first used; a mint run makes a value once and never over one that exists; the root key is on no machine's
# disk; every secret the password manager needs to come back has a copy outside the estate; a person's device made
# its own key and enrolled with a code used once; and an admin door's token lands on its host only as a hash.
#
#   ./drill-first-day.sh facts <dir>...      # the root keys and admin tokens found under <dir>s, as fact lines
#   ./drill-first-day.sh check <facts>       # exit 0 when the facts keep every promise
#   ./drill-first-day.sh selftest            # the check on an example: one passing case, six broken
#   ARM=<noorder|noonce|nodisk|nocarried|nodevice|noadmin> ./drill-first-day.sh selftest
#
# facts scans what is on a machine: run it on each CA host over the CA's directory and on each service host over
# its environment files. The other lines come from the places that know them: append one secret line per item from
# your password manager's history and the first use your logs show, one mint line per run of a mint script, one
# carried line per secret the password manager needs before it is running, and one enrol line per device
# certificate from your CA's enrolment record. One fact per line (# starts a comment):
#   rootkey <path>                                    (a file that looks like a root CA key; its content is never read)
#   admintoken <file> hashed=<0|1>                    (an admin token in an environment file; the value is never kept)
# A space in a path is written %20. facts reads files named *.env, .env or env, and the last assignment in each,
# as the environment would; a token kept elsewhere (a template, a compose block, a service's own saved settings) is
# not seen. Collect every host's lines into one file, prefixing paths with the host if you scan several.
#   secret <item> stored=<UTC time|-> used=<UTC time|->   times as 2026-01-05T10:00:00Z, so they compare as text
#   mint <item> existed=<0|1> made=<0|1>
#   carried <secret> outside=<0|1>
#   enrol <cn> key=<device|elsewhere> uses=<n>
# Tunable through the environment: ROOTKEY_GLOB (file names that are root keys, space-separated globs),
# TOKEN_KEY (the variable that holds an admin token).
# Exit codes, the same in every neenv drill: 0 the run proved what it set out to; 1 it did not; 2 it could not run.
# check exits 2 on a file with no carried line: a check that cannot see the first secret proves nothing.
# With ARM, one guard is removed from the check, and selftest exits 0 only when exactly that guard's case came out
# wrong and every other case came out as it must.
set -u
set -o pipefail
ARM=${ARM:-}
case $ARM in ''|noorder|noonce|nodisk|nocarried|nodevice|noadmin) ;; *) echo "unknown arm: $ARM" >&2; exit 2 ;; esac
[[ -n $ARM && ${1:-} != selftest ]] && { echo "ARM is for selftest only; a real check keeps every guard" >&2; exit 2; }
command -v awk >/dev/null || { echo "awk is required" >&2; exit 2; }

# facts <dir>...: every file under the directories that is named like a root key, and every admin token line in an
# environment file, with whether it holds a hash. Nothing read is printed.
facts() {
  local d f g v out key=${TOKEN_KEY:-ADMIN_TOKEN} globs
  read -ra globs <<<"${ROOTKEY_GLOB:-root_ca_key* *root*.key *root*key.pem}"
  for d in "$@"; do [[ -d $d ]] || { echo "not a directory: $d" >&2; return 2; }; done
  out=$(
    for d in "$@"; do
      for g in "${globs[@]}"; do
        find "$d" -type f -name "$g" -print || exit 2
      done | while IFS= read -r f; do echo "rootkey ${f// /%20}"; done || exit 2
      find "$d" -type f \( -name '*.env' -o -name '.env' -o -name 'env' \) -print >"$tmp" || exit 2
      while IFS= read -r f; do
        [[ -r $f ]] || { echo "cannot read $f" >&2; exit 2; }
        v=$(grep -E "^[[:space:]]*(export[[:space:]]+)?$key=" "$f" | tail -n1 | sed -E "s/^[^=]*=//; s/^[\"']//; s/[\"'][[:space:]]*$//")
        [[ -n $v ]] || continue                     # no token, or an empty one: no admin door
        [[ $v == '$argon2'* || $v == '$$argon2'* ]] && echo "admintoken ${f// /%20} hashed=1" || echo "admintoken ${f// /%20} hashed=0"
      done <"$tmp"
    done
  ) || { echo "could not read every file under $*" >&2; return 2; }
  [[ -z $out ]] || sort -u <<<"$out"
}

# check <facts>: prints one REFUSED line per broken promise and exits 1 if there is any, 0 if none.
check() {
  [[ -r $1 ]] || { echo "cannot read $1" >&2; return 2; }
  awk -v arm="$ARM" '
    function refuse(guard, msg) { if (arm != "no" guard) { printf "REFUSED %-8s %s\n", guard, msg; n++ } }
    function val(s,   i) { i = index(s, "="); return substr(s, i + 1) }
    BEGIN { n = 0; T = "[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z" }
    /^[[:space:]]*(#|$)/ { next }
    $1 == "secret" && NF == 4 && $3 ~ "^stored=(" T "|-)$" && $4 ~ "^used=(" T "|-)$" {
      s = val($3); u = val($4)
      if (u != "-" && (s == "-" || u < s)) refuse("order", $2 " was used at " u " and stored at " s ": stored after its first use")
      next }
    $1 == "mint" && NF == 4 && $3 ~ /^existed=[01]$/ && $4 ~ /^made=[01]$/ {
      if (val($3) == "1" && val($4) == "1") refuse("once", "a mint run made a new " $2 " over one that already existed")
      next }
    $1 == "rootkey" && NF == 2 { refuse("disk", "a root key is on a disk at " $2); next }
    $1 == "carried" && NF == 3 && $3 ~ /^outside=[01]$/ {
      carried++
      if (val($3) != "1") refuse("carried", $2 " is needed before the password manager runs and has no copy outside the estate")
      next }
    $1 == "enrol" && NF == 4 && $3 ~ /^key=/ && $4 ~ /^uses=[0-9]+$/ {
      if (val($3) != "device") refuse("device", $2 " was enrolled with a key made off the device")
      else if (val($4) + 0 != 1) refuse("device", $2 " was enrolled with a code used " val($4) " times, not once")
      next }
    $1 == "admintoken" && NF == 3 && $3 ~ /^hashed=[01]$/ {
      if (val($3) != "1") refuse("admin", $2 " holds an admin token in plain text, not its hash")
      next }
    { printf "malformed line %d: %s\n", NR, $0 > "/dev/stderr"; bad = 1 }
    END { if (!carried) { print "no carried line: the check cannot see the first secret" > "/dev/stderr"; bad = 1 }
          if (bad) exit 2; exit n > 0 ? 1 : 0 }' "$1"
}

selftest() {
  local d; d=$(mktemp -d "${TMPDIR:-/tmp}/drill-first-day.XXXXXX") || exit 2
  trap 'rm -rf "$d"' EXIT
  tmp="$d/found"
  # The collector itself, on a made-up CA directory and a service directory: an intermediate key and a hashed
  # token pass; the facts it writes must be exactly these.
  mkdir -p "$d/ca/secrets" "$d/svc"
  : >"$d/ca/secrets/intermediate_ca_key"
  printf '%s\n' 'ADMIN_TOKEN=$$argon2id$v=19$m=65540,t=3,p=4$c2FsdA$aGFzaA' >"$d/svc/admin.env"   # made up. pragma: allowlist secret
  local got; got=$(facts "$d/ca" "$d/svc") || { echo "facts could not run" >&2; exit 2; }
  if [[ $got != "admintoken ${d// /%20}/svc/admin.env hashed=1" ]]; then echo "facts wrote the wrong lines: $got" >&2; exit 2; fi
  : >"$d/ca/secrets/old root.key"
  printf '%s\n' 'export ADMIN_TOKEN="plain-text-token-value"' >>"$d/svc/admin.env"   # made up. pragma: allowlist secret
  got=$(facts "$d/ca" "$d/svc") || { echo "facts could not run" >&2; exit 2; }
  if [[ $got != *"rootkey ${d// /%20}/ca/secrets/old%20root.key"* || $got != *"hashed=0"* ]]; then
    echo "facts missed a root key or a plain token: $got" >&2; exit 2; fi
  echo "ok    collector      finds a root key file and a plain token set last, and passes a hash"
  cat >"$d/facts" <<'EOF'
# the first day, as it went
carried password-manager-master outside=1
carried config-vault-password outside=1
carried offsite-admin outside=1
secret root-ca-key stored=2026-01-05T10:00:00Z used=2026-01-05T10:02:00Z
secret ca-key-password stored=2026-01-05T09:58:00Z used=2026-01-05T10:00:00Z
secret admin-token-hash stored=2026-01-05T09:30:00Z used=2026-01-05T09:40:00Z
secret backup-password stored=2026-01-06T08:00:00Z used=-
mint root-ca-key existed=0 made=1
mint root-ca-key existed=1 made=0
admintoken /srv/vault/admin.env hashed=1
enrol owner-laptop@production key=device uses=1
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
  run_case used-first   order   's/^secret ca-key-password stored=2026-01-05T09:58:00Z/secret ca-key-password stored=2026-01-05T10:05:00Z/'
  run_case reminted     once    's/^mint root-ca-key existed=1 made=0$/mint root-ca-key existed=1 made=1/'
  run_case key-on-disk  disk    '$a rootkey /var/lib/ca/secrets/root_ca_key'
  run_case not-carried  carried 's/^carried config-vault-password outside=1$/carried config-vault-password outside=0/'
  run_case key-sent     device  's/^enrol owner-laptop@production key=device/enrol owner-laptop@production key=elsewhere/'
  run_case plain-token  admin   's/^admintoken \/srv\/vault\/admin.env hashed=1$/admintoken \/srv\/vault\/admin.env hashed=0/'
  if [[ -z $ARM ]]; then
    (( fails == 0 )) && { echo "proved: every guard refuses its own case"; exit 0; }
    echo "NOT proved: $fails case(s) wrong"; exit 1
  fi
  if (( fails == 1 )) && [[ ${wrong[0]} == "${ARM#no}" ]]; then
    echo "arm $ARM: exactly its own case came out wrong, so that guard is what catches it"; exit 0; fi
  echo "arm $ARM: ${fails} case(s) wrong (${wrong[*]:-none}); the drill cannot tell"; exit 1
}

case ${1:-} in
  facts)    [[ $# -ge 2 ]] || { echo "usage: $0 facts <dir>..." >&2; exit 2; }; shift
            tmp=$(mktemp) || exit 2; trap 'rm -f "$tmp"' EXIT; facts "$@"; exit $? ;;
  check)    [[ $# == 2 ]] || { echo "usage: $0 check <facts>" >&2; exit 2; }; check "$2"; exit $? ;;
  selftest) selftest ;;
  *)        echo "usage: $0 facts <dir>... | check <facts> | selftest" >&2; exit 2 ;;
esac
