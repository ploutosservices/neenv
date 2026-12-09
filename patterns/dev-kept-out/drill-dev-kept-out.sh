#!/usr/bin/env bash
# drill-dev-kept-out.sh: a development machine cannot open a staging or production database, whatever password it
# holds. Every development machine has one address; each PostgreSQL server refuses that address, for ordinary and
# for replication connections, in a reject line that comes before any line that would admit it; no MariaDB
# account's host pattern matches a development machine; and a connection from each development machine to each
# such store was tried and refused.
#
#   ./drill-dev-kept-out.sh facts devs <name>...                  # dev lines: each name's address from DNS
#   ./drill-dev-kept-out.sh facts hba <store> <pg_hba.conf>       # hba lines, in the file's order
#   ./drill-dev-kept-out.sh facts accounts <store> <file>         # account lines, from "user<TAB>host" rows
#   ./drill-dev-kept-out.sh check <facts>                         # exit 0 when the facts keep every promise
#   ./drill-dev-kept-out.sh selftest                              # the collectors, then the check: one passing, the rest broken
#   ARM=<noadmits|noorder|nowide|nounresolved|nounproven> ./drill-dev-kept-out.sh selftest
#
# The account rows come from:  mysql -N -B -e "SELECT user, host FROM mysql.user WHERE is_role = 'N'"
# A collector that stops (exit 2) prints no line at all, so a facts file is never left half-written by it.
#
# One fact per line; the store lines and the probe lines are written by you:
#   dev <name> <address|none>                 a development machine; none when its name has no address
#   store <env> <store> <postgres|mariadb>    a database server; env development is not judged (its own box's)
#   hba <store> <type> <database> <user> <address> <method>    one pg_hba line, local lines left out
#   account <store> <user> <host-pattern>     one MariaDB account (an anonymous user is written (anonymous))
#   probe <store> from=<dev-name> result=<refused|answered>    a connection tried from that machine
# Exit codes, the same in every neenv drill: 0 the run proved what it set out to; 1 it did not; 2 it could not run.
# With ARM, one guard is removed from the check, and selftest exits 0 only when exactly that guard's cases came out
# wrong and every other case came out as it must. ARM is refused outside selftest.
set -u
set -o pipefail
ARM=${ARM:-}
case $ARM in ''|noadmits|noorder|nowide|nounresolved|nounproven) ;; *) echo "unknown arm: $ARM" >&2; exit 2 ;; esac
[[ -n $ARM && ${1:-} != selftest ]] && { echo "ARM is for selftest only; a real check keeps every guard" >&2; exit 2; }
command -v awk >/dev/null || { echo "awk is required" >&2; exit 2; }

name_ok() { [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || { echo "not a name: $1" >&2; return 2; }; }

# facts devs <name>...: the address each name has in DNS (A record, after any alias), as the configuration resolves
# it. Not /etc/hosts: a machine there often maps its own name to a loopback address, which no server would see. A
# name with more than one address stops it: one refused address would leave the other open.
devs() {
  local n a out=""
  command -v dig >/dev/null || { echo "dig is required to resolve the names" >&2; return 2; }
  (( $# > 0 )) || { echo "no name given" >&2; return 2; }
  for n in "$@"; do
    name_ok "$n" || return 2
    a=$(dig +short A "$n" | grep -E '^[0-9]+(\.[0-9]+){3}$') || a=""
    if [[ $a == *$'\n'* ]]; then echo "$n has more than one address: $(tr '\n' ' ' <<<"$a")" >&2; return 2; fi
    out+="dev $n ${a:-none}"$'\n'
  done
  printf '%s' "$out"
}

# facts hba <store> <file>: one hba line per TCP line of pg_hba.conf, in order. Comments and local lines are left
# out; an address given as address and mask is written as a prefix. An include directive, a host name, a quoted
# field or a line the collector cannot read stops it, because a line it skipped could be the one that admits.
hba() {
  local store=$1 f=$2
  name_ok "$store" || return 2
  [[ -r $f ]] || { echo "cannot read $f" >&2; return 2; }
  awk -v store="$store" '
    function bits(m,   a, i, n, b, k) { if (split(m, a, ".") != 4) return -1; n = 0
      for (i = 1; i <= 4; i++) { b = a[i] + 0; if (b > 255 || a[i] !~ /^[0-9]+$/) return -1
        for (k = 128; k >= 1; k = int(k / 2)) if (b >= k) { b -= k; n++ } else { if (b) return -1; break } }
      return n }
    function quad(s,   a, i) { if (s !~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) return 0
      split(s, a, "."); for (i = 1; i <= 4; i++) if (a[i] + 0 > 255) return 0; return 1 }
    function stop(why) { printf "pg_hba line %d: %s: %s\n", NR, why, $0 > "/dev/stderr"; bad = 1; exit 2 }
    /"/ { stop("a quoted field: the collector does not read quoting") }
    { sub(/#.*$/, "") }
    NF == 0 { next }
    $1 ~ /^include/ { stop("an include: the lines it pulls in are not read") }
    $1 == "local" { next }
    $1 !~ /^host(ssl|nossl|gssenc|nogssenc)?$/ { stop("not a line the collector reads") }
    NF < 5 { stop("too few fields") }
    { addr = $4; m = 5
      if (quad(addr)) { if (NF < 6) stop("an address with no mask or method"); b = bits($5)
        if (b < 0) stop("not a mask"); addr = addr "/" b; m = 6 }
      else if (addr ~ /\//) { split(addr, p, "/")
        if (!((quad(p[1]) && p[2] ~ /^[0-9]+$/ && p[2] + 0 <= 32) || (p[1] ~ /:/ && p[2] ~ /^[0-9]+$/ && p[2] + 0 <= 128)))
          stop("not an address and prefix the check can read") }
      else if (addr !~ /^(all|samehost|samenet)$/) stop("a host name or a partial address: write a full address and prefix")
      if (NF < m) stop("no method")
      L[++n] = "hba " store " " $1 " " $2 " " $3 " " addr " " $m }
    END { if (bad) exit 2; for (i = 1; i <= n; i++) print L[i] }' "$f"
}

# facts accounts <store> <file>: one account line per "user<TAB>host" row (the query in the header). An empty host
# is written %, which is what MariaDB means by it.
accounts() {
  local store=$1 f=$2
  name_ok "$store" || return 2
  [[ -r $f ]] || { echo "cannot read $f" >&2; return 2; }
  awk -F'\t' -v store="$store" '
    $0 ~ /^[[:space:]]*$/ { next }
    NF != 2 || $2 ~ /[[:space:]]/ || $1 ~ /[[:space:]]/ { printf "row %d is not user<TAB>host: %s\n", NR, $0 > "/dev/stderr"; bad = 1; exit 2 }
    { L[++n] = "account " store " " ($1 == "" ? "(anonymous)" : $1) " " ($2 == "" ? "%" : $2) }
    END { if (bad) exit 2; if (!n) { print "no account row" > "/dev/stderr"; exit 2 }; for (i = 1; i <= n; i++) print L[i] }' "$f"
}

# check <facts>: prints one REFUSED line per broken promise and exits 1 if there is any, 0 if none.
check() {
  [[ -r $1 ]] || { echo "cannot read $1" >&2; return 2; }
  awk -v arm="$ARM" '
    function refuse(guard, msg) { if (arm != "no" guard) { printf "REFUSED %-10s %s\n", guard, msg; n++ } }
    function malformed(why) { printf "malformed line %d%s: %s\n", NR, why, $0 > "/dev/stderr"; bad = 1 }
    function quad(s,   a, i) { if (s !~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) return 0
      split(s, a, "."); for (i = 1; i <= 4; i++) if (a[i] + 0 > 255) return 0; return 1 }
    function ip(s,   a) { split(s, a, "."); return ((a[1] * 256 + a[2]) * 256 + a[3]) * 256 + a[4] }
    function netok(s,   p) { if (s == "all") return 1; if (split(s, p, "/") != 2 || p[2] !~ /^[0-9]+$/) return 0
      return (quad(p[1]) && p[2] + 0 <= 32) || (p[1] ~ /:/ && p[2] + 0 <= 128) }
    # does the hba address (all, or a prefix) cover the IPv4 address a? IPv6 prefixes never cover one.
    function covers(net, a,   p, size) { if (net == "all") return 1
      split(net, p, "/"); if (!quad(p[1])) return 0
      size = 2 ^ (32 - p[2]); return int(ip(p[1]) / size) == int(ip(a) / size) }
    # does the line type apply to a connection with (tls=1) or without (tls=0) TLS? GSS-encrypted connections are
    # a third kind this check does not judge.
    function typeok(t, tls) { return t == "host" || (t == "hostssl" && tls) || (t == "hostnossl" && !tls) || (t == "hostnogssenc") }
    # does the database field apply to an ordinary (repl=0) or a replication (repl=1) connection? "all" does not
    # match replication; only the keyword replication does. A list is split at commas.
    function dbok(db, repl,   w, i, k) { k = split(db, w, ",")
      for (i = 1; i <= k; i++) { if (repl && w[i] == "replication") return 1
        if (!repl && w[i] != "replication") return 1 }
      return 0 }
    function dball(db, repl,   w, i, k) { k = split(db, w, ",")
      for (i = 1; i <= k; i++) if ((repl && w[i] == "replication") || (!repl && w[i] == "all")) return 1; return 0 }
    # does a MariaDB host pattern match the machine (its name or its address)? % and _ are wildcards, \x is x;
    # an address/netmask (or the address/prefix MySQL takes) is a network.
    function hostmatch(pat, nm, a,   p, re, i, ch, len, size, mb) {
      if (pat ~ /^[0-9.]+\/[0-9.]+$/) { split(pat, p, "/")
        if (!quad(p[1])) return 0
        if (p[2] ~ /^[0-9]+$/) len = p[2] + 0
        else { if (!quad(p[2])) return 0; mb = ip(p[2]); len = 0; size = 2 ^ 31; while (size >= 1 && mb >= size) { mb -= size; len++; size /= 2 } }
        if (a == "none") return 0
        size = 2 ^ (32 - len); return int(ip(p[1]) / size) == int(ip(a) / size) }
      re = ""; for (i = 1; i <= length(pat); i++) { ch = substr(pat, i, 1)
        if (ch == "\\" && i < length(pat)) { i++; ch = substr(pat, i, 1); re = re (ch ~ /[A-Za-z0-9-]/ ? tolower(ch) : "[" ch "]"); continue }
        if (ch == "%") re = re ".*"; else if (ch == "_") re = re "."
        else if (ch ~ /[A-Za-z0-9-]/) re = re tolower(ch); else if (ch == "\\" || ch == "^") re = re "[\\" ch "]"; else re = re "[" ch "]" }
      re = "^" re "$"
      return tolower(nm) ~ re || (a != "none" && a ~ re) }
    BEGIN { n = 0 }
    { sub(/\r$/, "") }
    /^[[:space:]]*(#|$)/ { next }
    $1 == "dev" && NF == 3 && ($3 == "none" || quad($3)) {
      if ($2 in DEV) { malformed(" (a second dev line for " $2 ")"); next }
      DEV[$2] = $3; DN[++nd] = $2; next }
    $1 == "store" && NF == 4 && $4 ~ /^(postgres|mariadb)$/ {
      if ($3 in ENG) { malformed(" (a second store line for " $3 ")"); next }
      ENG[$3] = $4; ENV[$3] = $2; SN[++ns] = $3; next }
    $1 == "hba" && NF == 7 && $3 ~ /^host(ssl|nossl|gssenc|nogssenc)?$/ {
      if ($6 ~ /^(samehost|samenet)$/) { malformed(" (" $6 " cannot be judged from the file: write the address)"); next }
      if (!netok($6)) { malformed(" (an address is all or a full address with a prefix)"); next }
      H[$2, ++HN[$2]] = $3 " " $4 " " $5 " " $6 " " $7; HL[$2] = NR; next }
    $1 == "account" && NF == 4 { A[++na] = $2 SUBSEP $3 SUBSEP $4; next }
    $1 == "probe" && NF == 4 && $3 ~ /^from=[^ ]+$/ && $4 ~ /^result=(refused|answered)$/ {
      d = substr($3, 6); r = substr($4, 8)
      if (($2, d) in PR) { malformed(" (a second probe from " d " to " $2 ")"); next }
      PR[$2, d] = r; PL[++np] = $2 SUBSEP d SUBSEP NR; next }
    { malformed("") }
    END {
      if (!nd) { print "no dev line: no development machine was named" > "/dev/stderr"; bad = 1 }
      if (!ns) { print "no store line: no database was named" > "/dev/stderr"; bad = 1 }
      for (s in HN) if (ENG[s] != "postgres") { print "line " HL[s] ": hba lines for " s ", which no postgres store line names" > "/dev/stderr"; bad = 1 }
      for (i = 1; i <= na; i++) { split(A[i], a, SUBSEP); if (ENG[a[1]] != "mariadb") { print "an account on " a[1] ", which no mariadb store line names" > "/dev/stderr"; bad = 1 } else HA[a[1]] = 1 }
      for (i = 1; i <= np; i++) { split(PL[i], a, SUBSEP)
        if (!(a[1] in ENG)) { print "line " a[3] ": a probe to " a[1] ", which no store line names" > "/dev/stderr"; bad = 1 }
        if (!(a[2] in DEV)) { print "line " a[3] ": a probe from " a[2] ", which no dev line names" > "/dev/stderr"; bad = 1 } }
      for (i = 1; i <= ns; i++) { s = SN[i]; if (ENV[s] == "development") continue
        if (ENG[s] == "postgres" && !(s in HN)) { print "store " s ": no hba line was read" > "/dev/stderr"; bad = 1 }
        if (ENG[s] == "mariadb" && !(s in HA)) { print "store " s ": no account line was read" > "/dev/stderr"; bad = 1 } }
      if (bad) exit 2
      KIND[0, 0] = "ordinary without TLS"; KIND[0, 1] = "ordinary over TLS"; KIND[1, 0] = "replication without TLS"; KIND[1, 1] = "replication over TLS"
      for (j = 1; j <= nd; j++) if (DEV[DN[j]] == "none")
        refuse("unresolved", DN[j] " has no address, so no server can refuse it: a list built from addresses leaves it out without a word")
      for (i = 1; i <= ns; i++) { s = SN[i]; if (ENV[s] == "development") continue
        if (ENG[s] == "postgres") for (j = 1; j <= nd; j++) { d = DN[j]; a0 = DEV[d]; if (a0 == "none") continue
          adm = ""; late = ""
          # each kind of connection is judged on its own: the first line that applies to it decides. A reject
          # decides only when it names every user and every database of that kind; one narrower is passed over.
          for (repl = 0; repl <= 1; repl++) for (tls = 0; tls <= 1; tls++) {
            first = ""; full = 0
            for (k = 1; k <= HN[s]; k++) { split(H[s, k], f, " ")
              if (!typeok(f[1], tls) || !dbok(f[2], repl) || !covers(f[4], a0)) continue
              if (f[5] == "reject") { if (f[3] == "all" && dball(f[2], repl)) { if (first == "") first = "reject"; full = 1 }; continue }
              if (first == "") first = f[1] " " f[2] " " f[3] " " f[4] }
            if (first != "" && first != "reject") {
              if (full) late = late (late ? "; " : "") KIND[repl, tls] " by \"" first "\""
              else adm = adm (adm ? "; " : "") KIND[repl, tls] " by \"" first "\"" } }
          if (adm) refuse("admits", s " admits " d " (" a0 "), " adm ", and refuses it nowhere for that: only the password keeps it out")
          if (late) refuse("order", s " admits " d " (" a0 "), " late ", before the line that refuses it: pg_hba is first-match") }
        if (ENG[s] == "mariadb") for (k = 1; k <= na; k++) { split(A[k], f, SUBSEP); if (f[1] != s) continue
          hit = ""; for (j = 1; j <= nd; j++) if (hostmatch(f[3], DN[j], DEV[DN[j]])) hit = hit (hit ? ", " : "") DN[j]
          if (hit) refuse("wide", s " account " f[2] "@" f[3] " matches " hit ": only its password keeps a development machine out") }
        miss = ""; for (j = 1; j <= nd; j++) { d = DN[j]; if (DEV[d] == "none") continue
          if (!((s, d) in PR)) miss = miss (miss ? ", " : "") d " (never tried)"
          else if (PR[s, d] != "refused") miss = miss (miss ? ", " : "") d " (answered)" }
        if (miss) refuse("unproven", s " is not proven closed to " miss) }
      exit n > 0 ? 1 : 0 }' "$1"
}

selftest() {
  local d; d=$(mktemp -d "${TMPDIR:-/tmp}/drill-dev-kept-out.XXXXXX") || exit 2
  trap 'rm -rf "$d"' EXIT
  # The collectors, on a made-up pg_hba.conf in each form they read (comments, local lines, an address with a
  # mask, IPv6) and a made-up account list; then on files they must refuse, printing nothing.
  cat >"$d/pg_hba.conf" <<'EOF'
# TYPE  DATABASE  USER      ADDRESS                 METHOD
local   all       postgres                          peer
local   all       all                               peer
host    all       all       127.0.0.1/32            scram-sha-256
host    all       all       ::1/128                 scram-sha-256
# BEGIN dev boxes refused
host    all       all       10.0.1.21  255.255.255.255  reject
host    all       all       10.0.2.22/32            reject   # the second box
# END
hostssl app1      app1      0.0.0.0/0               scram-sha-256
EOF
  printf 'app2\t10.0.3.12\nroot\tlocalhost\n\tlocalhost\napp4\t\n' >"$d/users.tsv"
  local got want
  got=$(hba pg1 "$d/pg_hba.conf") || { echo "facts hba could not run" >&2; exit 2; }
  want=$'hba pg1 host all all 127.0.0.1/32 scram-sha-256\nhba pg1 host all all ::1/128 scram-sha-256\nhba pg1 host all all 10.0.1.21/32 reject\nhba pg1 host all all 10.0.2.22/32 reject\nhba pg1 hostssl app1 app1 0.0.0.0/0 scram-sha-256'
  if [[ $got != "$want" ]]; then echo "NOT proved: facts hba wrote the wrong lines: $got"; exit 1; fi
  got=$(accounts my1 "$d/users.tsv") || { echo "facts accounts could not run" >&2; exit 2; }
  want=$'account my1 app2 10.0.3.12\naccount my1 root localhost\naccount my1 (anonymous) localhost\naccount my1 app4 %'
  if [[ $got != "$want" ]]; then echo "NOT proved: facts accounts wrote the wrong lines: $got"; exit 1; fi
  local bad
  for bad in 'host all all db1.example.org scram-sha-256' 'include extra.conf' 'host all all 10.0/16 trust' \
             'host all all 10.0.0.0/40 trust' 'host "all" all 10.0.0.0/8 trust'; do
    printf 'host all all 127.0.0.1/32 trust\n%s\n' "$bad" >"$d/bad.conf"
    out=$(hba pg1 "$d/bad.conf" 2>/dev/null) && { echo "NOT proved: facts hba read \"$bad\" instead of stopping"; exit 1; }
    [[ -z $out ]] || { echo "NOT proved: facts hba stopped on \"$bad\" but printed lines first"; exit 1; }
  done
  echo "ok    collectors       read every TCP line in order with masks made prefixes, every account, and stop silent on what they cannot read"
  cat >"$d/facts" <<'EOF'
# two development machines, a production PostgreSQL and MariaDB, and a development PostgreSQL that is not judged
dev d1.example.org 10.0.1.21
dev d2.example.org 10.0.2.22
store production pg1 postgres
store production my1 mariadb
store development devpg postgres
hba pg1 host all all 127.0.0.1/32 scram-sha-256
hba pg1 host all all ::1/128 scram-sha-256
hba pg1 host replication all 127.0.0.1/32 scram-sha-256
hba pg1 host all all 10.0.1.21/32 reject
hba pg1 host all all 10.0.2.22/32 reject
hba pg1 hostssl app1 app1 0.0.0.0/0 scram-sha-256
hba pg1 hostssl replication rep1 10.0.3.13/32 scram-sha-256
account my1 app2 10.0.3.12
account my1 app3 10.0.3.%
account my1 app5 app\_host.example.org
account my1 root localhost
probe pg1 from=d1.example.org result=refused
probe pg1 from=d2.example.org result=refused
probe my1 from=d1.example.org result=refused
probe my1 from=d2.example.org result=refused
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
    if [[ $got == "$want" ]]; then printf 'ok    %-18s %s\n' "$name" "$got, as it must"
    else printf 'WRONG %-18s %s, not %s\n' "$name" "$got" "$want"; fails=$((fails + 1)); wrong+=("$guard"); fi
  }
  run_case as-published      -           ''
  run_case never-refused     admits      '/^hba pg1 host all all 10\.0\.2\.22\/32 reject$/d'
  run_case tls-only-refusal  admits      's/^hba pg1 host all all 10\.0\.2\.22\/32 reject$/hba pg1 hostssl all all 10.0.2.22\/32 reject\nhba pg1 host app1 app1 0.0.0.0\/0 scram-sha-256/'
  run_case replication-open  admits      's/^(hba pg1 hostssl replication rep1) 10\.0\.3\.13\/32 /\1 10.0.2.0\/24 /'
  run_case refused-late      order       '/^hba pg1 host all all 10\.0\.2\.22\/32 reject$/d; s/^(hba pg1 hostssl app1 .*)$/\1\nhba pg1 host all all 10.0.2.22\/32 reject/'
  run_case wide-account      wide        's/^account my1 app3 10\.0\.3\.%$/account my1 app3 10.0.%/'
  run_case netmask-account   wide        's/^account my1 app2 10\.0\.3\.12$/account my1 app2 10.0.0.0\/255.255.0.0/'
  run_case no-address        unresolved  's/^dev d2\.example\.org 10\.0\.2\.22$/dev d2.example.org none/'
  run_case never-tried       unproven    '/^probe my1 from=d1\.example\.org/d'
  run_case answered          unproven    's/^probe pg1 from=d2\.example\.org result=refused$/probe pg1 from=d2.example.org result=answered/'
  if [[ -z $ARM ]]; then
    (( fails == 0 )) && { echo "proved: every guard refuses its own cases"; exit 0; }
    echo "NOT proved: $fails case(s) wrong"; exit 1
  fi
  local g others=0
  for g in "${wrong[@]}"; do [[ $g == "${ARM#no}" ]] || others=1; done
  if (( fails > 0 && others == 0 )); then
    echo "arm $ARM: exactly its own cases came out wrong ($fails), so that guard is what catches them"; exit 0; fi
  echo "arm $ARM: ${fails} case(s) wrong (${wrong[*]:-none}); the drill cannot tell"; exit 1
}

case ${1:-} in
  facts)
    case ${2:-} in
      devs)     shift 2; devs "$@"; exit $? ;;
      hba)      [[ $# == 4 ]] || { echo "usage: $0 facts hba <store> <pg_hba.conf>" >&2; exit 2; }; hba "$3" "$4"; exit $? ;;
      accounts) [[ $# == 4 ]] || { echo "usage: $0 facts accounts <store> <file>" >&2; exit 2; }; accounts "$3" "$4"; exit $? ;;
      *)        echo "usage: $0 facts devs <name>... | facts hba <store> <file> | facts accounts <store> <file>" >&2; exit 2 ;;
    esac ;;
  check)    [[ $# == 2 ]] || { echo "usage: $0 check <facts>" >&2; exit 2; }; check "$2"; exit $? ;;
  selftest) selftest ;;
  *)        echo "usage: $0 facts devs|hba|accounts ... | check <facts> | selftest" >&2; exit 2 ;;
esac
