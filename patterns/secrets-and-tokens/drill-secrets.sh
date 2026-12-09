#!/usr/bin/env bash
# drill-secrets.sh: a machine-secret store keeps its six promises. Every secret path an identity's policy names is in
# that identity's own environment; a wildcard reaches only the identity's own application, or is declared with a
# reason; each sign-in role admits exactly one identity; the token a sign-in gives lives an hour and can be renewed for
# a day at most; a store holds the sign-in roles of its own environment and no other; and every store records every
# request in an audit log.
#
#   ./drill-secrets.sh facts <policy-dir>    # policy files named <application>@<environment>.hcl, as path lines
#   ./drill-secrets.sh check <facts>         # exit 0 when the facts keep every promise
#   ./drill-secrets.sh selftest              # the collector, then the check on an example: one passing, six broken
#   ARM=<noworld|nowide|noalone|nottl|noforeign|noaudit> ./drill-secrets.sh selftest
#
# facts reads each policy file's `path "..." { capabilities = [...] }` lines, never a secret, and stops (exit 2) on a
# path block that does not fit on one line, rather than skip it. The other lines come from the places that know
# them: one role line per sign-in role, from the store's own list of roles (the identity it admits, and the token
# lifetimes it sets); one store line per store, from its configuration; and one wide line per wildcard you have
# decided to allow outside an application's own paths, with a reason as one word. One fact per line:
#   path <identity> <path> caps=<c[,c...]>
#   wide <identity> <path> reason=<word>
#   role <identity> instance=<env> admits=<identity[,identity...]> ttl_h=<n> max_h=<n>
#   store <env> audit=<0|1>
# An identity is <application>@<environment>. A secret path is secret/data/<environment>/<application>/... (or
# secret/metadata/..., secret/delete/... and the engine's other prefixes); paths outside secret/ (the store's own system
# paths, another mount) are judged by no guard here, and a path is not linked to a role: those are read by hand.
# Tunable through the environment: MAX_TTL_H (default 1), MAX_MAX_H (default 24).
# Exit codes, the same in every neenv drill: 0 the run proved what it set out to; 1 it did not; 2 it could not run.
# With ARM, one guard is removed from the check, and selftest exits 0 only when exactly that guard's case came out
# wrong and every other case came out as it must. ARM is refused outside selftest.
set -u
set -o pipefail
ARM=${ARM:-}
case $ARM in ''|noworld|nowide|noalone|nottl|noforeign|noaudit) ;; *) echo "unknown arm: $ARM" >&2; exit 2 ;; esac
[[ -n $ARM && ${1:-} != selftest ]] && { echo "ARM is for selftest only; a real check keeps every guard" >&2; exit 2; }
command -v awk >/dev/null || { echo "awk is required" >&2; exit 2; }

# facts <policy-dir>: one path line per path a policy names.
facts() {
  local dir=$1 f id n=0
  [[ -d $dir && -r $dir ]] || { echo "cannot read $dir" >&2; return 2; }
  for f in "$dir"/*@*.hcl; do
    [[ -e $f ]] || continue
    [[ -r $f ]] || { echo "cannot read $f" >&2; return 2; }
    id=$(basename "$f" .hcl)
    [[ $id =~ ^[a-z0-9][a-z0-9-]*@[a-z][a-z0-9-]*$ ]] || { echo "not <application>@<environment>.hcl: $f" >&2; return 2; }
    awk -v id="$id" -v f="$f" '
      /^[[:space:]]*(#|\/\/)/ { next }
      /^[[:space:]]*path[[:space:]]*"/ {
        if ($0 !~ /^[[:space:]]*path[[:space:]]*"[^"[:space:]]+"[[:space:]]*\{[[:space:]]*capabilities[[:space:]]*=[[:space:]]*\[[^]]*\][[:space:]]*\}[[:space:]]*(#.*)?$/) {
          printf "%s line %d: a path block this reader cannot parse (it takes one block per line, with capabilities only)\n", f, NR > "/dev/stderr"; exit 2 }
        p = $0; sub(/^[^"]*"/, "", p); sub(/".*/, "", p)
        c = $0; sub(/^[^[]*\[/, "", c); sub(/\].*/, "", c); gsub(/["[:space:]]/, "", c)
        printf "path %s %s caps=%s\n", id, p, c; k++; next }
      END { if (!k) { printf "%s: no path block read (an empty file, or JSON policy syntax)\n", f > "/dev/stderr"; exit 2 } }' "$f" || return 2
    n=$((n + 1))
  done
  (( n > 0 )) || { echo "no <application>@<environment>.hcl file in $dir" >&2; return 2; }
}

# check <facts>: prints one REFUSED line per broken promise and exits 1 if there is any, 0 if none.
check() {
  [[ -r $1 ]] || { echo "cannot read $1" >&2; return 2; }
  awk -v arm="$ARM" -v maxttl="${MAX_TTL_H:-1}" -v maxmax="${MAX_MAX_H:-24}" '
    function refuse(guard, msg) { if (arm != "no" guard) { printf "REFUSED %-7s %s\n", guard, msg; n++ } }
    function val(s,   i) { i = index(s, "="); return substr(s, i + 1) }
    function app(id) { return substr(id, 1, index(id, "@") - 1) }
    function env(id) { return substr(id, index(id, "@") + 1) }
    BEGIN { n = 0; idre = "^[a-z0-9][a-z0-9-]*@[a-z][a-z0-9-]*$" }
    /^[[:space:]]*(#|$)/ { next }
    $1 == "path" && NF == 4 && $2 ~ idre && $4 ~ /^caps=[a-z,]*$/ { paths++; P[NR] = $2 " " $3; next }
    $1 == "wide" && NF == 4 && $2 ~ idre && $4 ~ /^reason=[^[:space:]]+$/ { W[$2 " " $3] = 1; next }
    $1 == "role" && NF == 6 && $2 ~ idre && $3 ~ /^instance=[a-z][a-z0-9-]*$/ && $4 ~ /^admits=[^[:space:]]+$/ \
      && $5 ~ /^ttl_h=[0-9]+$/ && $6 ~ /^max_h=[0-9]+$/ {
      roles++; INST[val($3)] = 1
      if (val($4) != $2) refuse("alone", "the role for " $2 " admits " val($4) ", so one sign-in role speaks for more than one identity")
      if (val($5) + 0 > maxttl || val($6) + 0 > maxmax)
        refuse("ttl", $2 "\x27s token lives " val($5) " h, renewable to " val($6) " h; a token outlives the decision to stop it")
      if (env($2) != val($3)) refuse("foreign", "the " val($3) " store admits " $2 ", an identity of another environment")
      next }
    $1 == "store" && NF == 3 && $2 ~ /^[a-z][a-z0-9-]*$/ && $3 ~ /^audit=[01]$/ {
      stores++; ST[$2] = 1
      if (val($3) != "1") refuse("audit", "the " $2 " store keeps no audit log, so nobody can say who read what")
      next }
    { printf "malformed line %d: %s\n", NR, $0 > "/dev/stderr"; bad = 1 }
    END {
      if (!paths) { print "no path line: no policy was read" > "/dev/stderr"; bad = 1 }
      if (!roles) { print "no role line: no sign-in role was measured" > "/dev/stderr"; bad = 1 }
      if (!stores) { print "no store line: no store was measured" > "/dev/stderr"; bad = 1 }
      for (s in INST) if (!(s in ST)) { print "a role names the " s " store, and no store line measures it" > "/dev/stderr"; bad = 1 }
      if (bad) exit 2
      for (k = 1; k <= NR; k++) {
        if (!(k in P)) continue
        split(P[k], a, " "); id = a[1]; p = a[2]
        if (p !~ /^secret\//) continue
        if (p !~ /^secret\/(data|metadata|delete|undelete|destroy|subkeys)\/[^\/]+\//) { refuse("world", id " names " p ", which is in no environment"); continue }
        e = p; sub(/^secret\/(data|metadata|delete|undelete|destroy|subkeys)\//, "", e); sub(/\/.*/, "", e)
        if (e != env(id)) { refuse("world", id " names " p ", a secret of the " e " environment"); continue }
        if (p ~ /[*+]/) {
          own1 = "secret/data/" env(id) "/" app(id) "/"; own2 = "secret/metadata/" env(id) "/" app(id) "/"
          if (index(p, own1) != 1 && index(p, own2) != 1 && !((id " " p) in W))
            refuse("wide", id " names the wildcard " p " outside its own application, and no wide line gives a reason")
        }
      }
      exit n > 0 ? 1 : 0 }' "$1"
}

selftest() {
  local d; d=$(mktemp -d "${TMPDIR:-/tmp}/drill-secrets.XXXXXX") || exit 2
  trap 'rm -rf "$d"' EXIT
  # The collector, on two made-up policy files.
  mkdir "$d/policies"
  cat >"$d/policies/app1@dev.hcl" <<'EOF'
# app1 on development: its own secrets, and its sign-in client secret
path "secret/data/dev/app1/*" { capabilities = ["read"] }
path "secret/data/dev/clients/app1" { capabilities = ["read"] }   # the door reads it too
EOF
  cat >"$d/policies/door@dev.hcl" <<'EOF'
path "secret/data/dev/clients/*" { capabilities = ["read", "list"] }
EOF
  local got want
  got=$(facts "$d/policies") || { echo "facts could not run" >&2; exit 2; }
  want=$'path app1@dev secret/data/dev/app1/* caps=read\npath app1@dev secret/data/dev/clients/app1 caps=read\npath door@dev secret/data/dev/clients/* caps=read,list'
  if [[ $got != "$want" ]]; then echo "facts wrote the wrong lines: $got" >&2; exit 2; fi
  printf 'path "secret/data/dev/app2/x" {\n  capabilities = ["read"]\n}\n' >"$d/policies/app2@dev.hcl"
  if facts "$d/policies" >/dev/null 2>&1; then echo "facts accepted a path block it cannot read" >&2; exit 2; fi
  echo "ok    collector       reads each policy's paths, and stops on a block it cannot read"
  cat >"$d/facts" <<'EOF'
# a development store with three identities, and a production store
path app1@dev secret/data/dev/app1/* caps=read
path app1@dev secret/data/dev/clients/app1 caps=read
path door@dev secret/data/dev/clients/* caps=read,list
wide door@dev secret/data/dev/clients/* reason=the-door-sets-every-client-secret
path app2@dev secret/data/dev/app2/db caps=read
path backup@dev sys/storage/raft/snapshot caps=read
role app1@dev instance=dev admits=app1@dev ttl_h=1 max_h=24
role app2@dev instance=dev admits=app2@dev ttl_h=1 max_h=24
role door@dev instance=dev admits=door@dev ttl_h=1 max_h=24
store dev audit=1
store production audit=1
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
    if [[ $got == "$want" ]]; then printf 'ok    %-15s %s\n' "$name" "$got, as it must"
    else printf 'WRONG %-15s %s, not %s\n' "$name" "$got" "$want"; fails=$((fails + 1)); wrong+=("$guard"); fi
  }
  run_case as-published    -       ''
  run_case cross-world     world   's#^path app2@dev secret/data/dev/app2/db#path app2@dev secret/data/production/app2/db#'
  run_case undeclared-glob wide    '/^wide door@dev /d'
  run_case shared-role     alone   's/^role app1@dev instance=dev admits=app1@dev /role app1@dev instance=dev admits=app1@dev,app2@dev /'
  run_case long-token      ttl     's/^role app2@dev instance=dev admits=app2@dev ttl_h=1 max_h=24$/role app2@dev instance=dev admits=app2@dev ttl_h=768 max_h=768/'
  run_case foreign-role    foreign 's/^role door@dev instance=dev /role door@dev instance=production /'
  run_case no-audit        audit   's/^store dev audit=1$/store dev audit=0/'
  if [[ -z $ARM ]]; then
    (( fails == 0 )) && { echo "proved: every guard refuses its own case"; exit 0; }
    echo "NOT proved: $fails case(s) wrong"; exit 1
  fi
  if (( fails == 1 )) && [[ ${wrong[0]} == "${ARM#no}" ]]; then
    echo "arm $ARM: exactly its own case came out wrong, so that guard is what catches it"; exit 0; fi
  echo "arm $ARM: ${fails} case(s) wrong (${wrong[*]:-none}); the drill cannot tell"; exit 1
}

case ${1:-} in
  facts)    [[ $# == 2 ]] || { echo "usage: $0 facts <policy-dir>" >&2; exit 2; }; facts "$2"; exit $? ;;
  check)    [[ $# == 2 ]] || { echo "usage: $0 check <facts>" >&2; exit 2; }; check "$2"; exit $? ;;
  selftest) selftest ;;
  *)        echo "usage: $0 facts <policy-dir> | check <facts> | selftest" >&2; exit 2 ;;
esac
