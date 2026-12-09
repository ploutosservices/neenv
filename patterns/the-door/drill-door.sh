#!/usr/bin/env bash
# drill-door.sh: a sign-in door keeps its six promises. Every address a client may send a person back to belongs to
# the environment of the realm the client is in; no such address is a wildcard; a client's secret differs in every
# environment; every given role on a client is one that client's manifest declares; a per-tenant role names a tenant
# that exists; and every role a manifest declares is on its client.
#
#   ./drill-door.sh facts <environment> <realm-export.json>   # a realm export, as client, redirect and role lines
#   ./drill-door.sh check <facts>       # exit 0 when the facts keep every promise
#   ./drill-door.sh selftest            # the collector, then the check on an example: one passing, six broken
#   ARM=<noenv|nowild|noshared|noundeclared|notenant|nomissing> ./drill-door.sh selftest
#
# facts reads a realm export (the door's own JSON export of one realm, without users) and writes one client line per
# client, one redirect line per address it may return a person to, and one role line per client role that carries
# the given-role mark (the attribute named by MARK, default "given"), the mark the converge puts on every role it
# makes, so that roles made by hand or built into the door are left out. It reads no secret. The other lines come from
# the places that know them: one declare line per role a manifest declares, on the client that enforces it; one
# tenant line per tenant; and one secret line per confidential client and environment, a short digest of its secret
# that you compute where the secret is read (never the secret itself). One fact per line:
#   client <env> <client>
#   redirect <env> <client> <url>
#   role <env> <client> <role>
#   declare <client> <role> per_tenant=<0|1>
#   tenant <name>
#   secret <env> <client> sha=<hex>
# A per-tenant role is named <tenant>:<role>. A redirect's environment is read from its host name: a label equal to
# an environment in ENVS (default "dev staging"), or starting with it and a hyphen, names that environment; the
# loopback names LOOPBACK_ENV (default dev); a host naming none is production; the last label (the top-level domain) is
# never read. So the <environment> given to facts must be spelt as in ENVS, or "production". facts also reads the
# post-logout and back-channel sign-out addresses; it leaves out an address relative to the door's own (starting
# with /) and Keycloak's "+" (the same as the return addresses), and stops on any id, address or role with a space.
# Exit codes, the same in every neenv drill: 0 the run proved what it set out to; 1 it did not; 2 it could not run.
# With ARM, one guard is removed from the check, and selftest exits 0 only when exactly that guard's case came out
# wrong and every other case came out as it must. ARM is refused outside selftest.
set -u
set -o pipefail
ARM=${ARM:-}
case $ARM in ''|noenv|nowild|noshared|noundeclared|notenant|nomissing) ;; *) echo "unknown arm: $ARM" >&2; exit 2 ;; esac
[[ -n $ARM && ${1:-} != selftest ]] && { echo "ARM is for selftest only; a real check keeps every guard" >&2; exit 2; }
command -v awk >/dev/null || { echo "awk is required" >&2; exit 2; }

# facts <env> <export>: client, redirect and role lines for one realm.
facts() {
  command -v jq >/dev/null || { echo "jq is required for facts" >&2; return 2; }
  local env=$1 f=$2
  [[ $env =~ ^[a-z][a-z0-9-]*$ ]] || { echo "not an environment name: $env" >&2; return 2; }
  [[ -r $f ]] || { echo "cannot read $f" >&2; return 2; }
  jq -er --arg env "$env" --arg mark "${MARK:-given}" '
    def word: test("^[^[:space:]]+$");
    def need(what): if word then . else error("\(what) with a space or empty: \(.)") end;
    if (.clients | type) != "array" then error("no clients array: is this a realm export?") else . end
    | (.clients[] | (.clientId | need("a client id")) as $id | (.attributes // {}) as $at
        | "client \($env) \($id)",
          ( ((.redirectUris // []) + (($at["post.logout.redirect.uris"] // "") | split("##"))
             + [($at["backchannel.logout.url"] // "")])
            | .[] | select(. != "" and . != "+" and (startswith("/") | not))
            | need("a return address") | "redirect \($env) \($id) \(.)")),
      ((.roles.client // {}) | to_entries[] | .key as $id | .value[]
        | select((.attributes // {}) | has($mark)) | (.name | need("a role name")) as $r
        | "role \($env) \($id) \($r)")' "$f" || { echo "facts could not read $f as a realm export" >&2; return 2; }
}

# check <facts>: prints one REFUSED line per broken promise and exits 1 if there is any, 0 if none.
check() {
  [[ -r $1 ]] || { echo "cannot read $1" >&2; return 2; }
  awk -v arm="$ARM" -v envs="${ENVS:-dev staging}" -v loop="${LOOPBACK_ENV:-dev}" '
    function refuse(guard, msg) { if (arm != "no" guard) { printf "REFUSED %-10s %s\n", guard, msg; n++ } }
    function val(s,   i) { i = index(s, "="); return substr(s, i + 1) }
    function hostof(u,   h) { h = u; sub(/^[a-zA-Z][a-zA-Z0-9+.-]*:(\/\/)?/, "", h); sub(/[\/?#].*$/, "", h)
                              sub(/^.*@/, "", h); sub(/:[0-9*]*$/, "", h); sub(/^\[/, "", h); sub(/\]$/, "", h); return tolower(h) }
    function envof(h,   L, k, j, found, cnt) {
      if (h == "localhost" || h ~ /^127(\.[0-9]+)(\.[0-9]+)(\.[0-9]+)$/ || h == "::1") return loop
      cnt = split(h, L, "."); found = ""
      for (k = 1; k < cnt; k++) for (j = 1; j <= ne; j++)
        if (L[k] == E[j] || index(L[k], E[j] "-") == 1) { if (found != "" && found != E[j]) return "?"; found = E[j] }
      return found == "" ? "production" : found }
    BEGIN { n = 0; ne = split(envs, E, " ") }
    { sub(/\r$/, "") }
    /^[[:space:]]*(#|$)/ { next }
    $1 == "client" && NF == 3 { clients++; C[$2 " " $3] = 1; next }
    $1 == "redirect" && NF == 4 {
      if ($4 ~ /\*/) refuse("wild", $3 " in " $2 " may return a person to " $4 ", a wildcard")
      e = envof(hostof($4))
      if (e != $2) refuse("env", $3 " in " $2 " may return a person to " $4 ", which is " (e == "?" ? "more than one environment" : "in " e))
      next }
    $1 == "role" && NF == 4 { R[NR] = $2 " " $3 " " $4; next }
    $1 == "declare" && NF == 4 && $4 ~ /^per_tenant=[01]$/ {
      if (($2 " " $3) in D && D[$2 " " $3] != val($4) + 0) { printf "line %d declares %s on %s again, differently\n", NR, $3, $2 > "/dev/stderr"; bad = 1 }
      D[$2 " " $3] = val($4) + 0; decl++; next }
    $1 == "tenant" && NF == 2 { T[$2] = 1; next }
    $1 == "secret" && NF == 4 && $4 ~ /^sha=[0-9a-f]+$/ {
      s = val($4)
      if ((s, $3) in S && S[s, $3] != $2) refuse("shared", $3 " has the same secret in " S[s, $3] " and " $2)
      else S[s, $3] = $2
      next }
    { printf "malformed line %d: %s\n", NR, $0 > "/dev/stderr"; bad = 1 }
    END {
      if (!clients) { print "no client line: no realm was read" > "/dev/stderr"; bad = 1 }
      if (!decl) { print "no declare line: no manifest was read" > "/dev/stderr"; bad = 1 }
      if (bad) exit 2
      for (k = 1; k <= NR; k++) {
        if (!(k in R)) continue
        split(R[k], a, " "); e = a[1]; c = a[2]; r = a[3]; HAVE[e " " c " " r] = 1
        if ((c " " r) in D && D[c " " r] == 0) continue
        i = index(r, ":")
        if (i > 1) { t = substr(r, 1, i - 1); rb = substr(r, i + 1)
          if ((c " " rb) in D && D[c " " rb] == 1) { if (!(t in T)) refuse("tenant", r " on " c " in " e " names " t ", which is no tenant"); continue } }
        refuse("undeclared", r " on " c " in " e " is a given role no manifest declares for " c)
      }
      for (k in D) { if (D[k] != 0) continue
        split(k, a, " ")
        for (ce in C) { split(ce, b, " "); if (b[2] == a[1] && !((b[1] " " a[1] " " a[2]) in HAVE))
          refuse("missing", a[2] " is declared for " a[1] " but is not on that client in " b[1]) } }
      exit n > 0 ? 1 : 0 }' "$1"
}

selftest() {
  command -v jq >/dev/null || { echo "jq is required for selftest" >&2; exit 2; }
  local d; d=$(mktemp -d "${TMPDIR:-/tmp}/drill-door.XXXXXX") || exit 2
  trap 'rm -rf "$d"' EXIT
  # The collector, on a made-up realm export: one marked role is read, a built-in role is left out.
  cat >"$d/export.json" <<'EOF'
{ "realm": "dev",
  "clients": [ { "clientId": "app1", "redirectUris": ["https://app1.dev.example.org/callback"] },
               { "clientId": "account", "redirectUris": [] } ],
  "roles": { "client": { "app1": [ { "name": "t1:principal", "attributes": { "given": ["manifest"] } },
                                   { "name": "uma_protection", "attributes": {} } ] } } }
EOF
  local got want
  got=$(facts dev "$d/export.json") || { echo "facts could not run" >&2; exit 2; }
  want=$'client dev app1\nredirect dev app1 https://app1.dev.example.org/callback\nclient dev account\nrole dev app1 t1:principal'
  if [[ $got != "$want" ]]; then echo "facts wrote the wrong lines: $got" >&2; exit 2; fi
  echo "ok    collector        reads clients, return addresses and marked roles, and leaves the rest"
  cat >"$d/facts" <<'EOF'
# one application, two environments, two tenants
client dev app1
client production app1
redirect dev app1 https://app1.dev.example.org/callback
redirect dev app1 http://localhost:3000/callback
redirect production app1 https://app1.example.org/callback
declare app1 principal per_tenant=1
declare app1 operator per_tenant=0
tenant t1
tenant t2
role dev app1 t1:principal
role dev app1 operator
role production app1 t2:principal
role production app1 operator
secret dev app1 sha=1a2b3c4d
secret production app1 sha=9f8e7d6c
EOF
  local fails=0 wrong=()
  run_case() {
    local name=$1 guard=$2 f out rc got want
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
    if [[ $got == "$want" ]]; then printf 'ok    %-16s %s\n' "$name" "$got, as it must"
    else printf 'WRONG %-16s %s, not %s\n' "$name" "$got" "$want"; fails=$((fails + 1)); wrong+=("$guard"); fi
  }
  run_case as-published     -          ''
  run_case crossed-return   env        's#^redirect production app1 https://app1.example.org/callback#redirect production app1 https://app1.dev.example.org/callback#'
  run_case wildcard-return  wild       's#^redirect dev app1 https://app1.dev.example.org/callback#redirect dev app1 https://app1.dev.example.org/*#'
  run_case one-secret       shared     's/^secret production app1 sha=9f8e7d6c$/secret production app1 sha=1a2b3c4d/'
  run_case hand-made-role   undeclared 's/^role dev app1 t1:principal$/role dev app1 principal/'
  run_case unknown-tenant   tenant     's/^role production app1 t2:principal$/role production app1 t9:principal/'
  run_case role-not-made    missing    '/^role production app1 operator$/d'
  if [[ -z $ARM ]]; then
    (( fails == 0 )) && { echo "proved: every guard refuses its own case"; exit 0; }
    echo "NOT proved: $fails case(s) wrong"; exit 1
  fi
  if (( fails == 1 )) && [[ ${wrong[0]} == "${ARM#no}" ]]; then
    echo "arm $ARM: exactly its own case came out wrong, so that guard is what catches it"; exit 0; fi
  echo "arm $ARM: ${fails} case(s) wrong (${wrong[*]:-none}); the drill cannot tell"; exit 1
}

case ${1:-} in
  facts)    [[ $# == 3 ]] || { echo "usage: $0 facts <environment> <realm-export.json>" >&2; exit 2; }; facts "$2" "$3"; exit $? ;;
  check)    [[ $# == 2 ]] || { echo "usage: $0 check <facts>" >&2; exit 2; }; check "$2"; exit $? ;;
  selftest) selftest ;;
  *)        echo "usage: $0 facts <environment> <realm-export.json> | check <facts> | selftest" >&2; exit 2 ;;
esac
