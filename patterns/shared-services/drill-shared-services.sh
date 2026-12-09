#!/usr/bin/env bash
# drill-shared-services.sh: the shared layers every application uses keep their six promises. Every proxied location
# sets the headers the proxy owns, so a caller cannot type them; a name that proxies over plain http is one declared
# with a reason; every network login to a database is TLS with a strong method, or refused; each bucket is reached by
# one key; every cron job on a machine is a package's own, unchanged, because jobs belong to the scheduler; and each
# mail door runs in the environment its declared entry names.
#
#   ./drill-shared-services.sh facts nginx <nginx -T output>   # or a site file that has no include
#   ./drill-shared-services.sh facts hba <pg_hba.conf>         # a PostgreSQL client-authentication file
#   ./drill-shared-services.sh facts cron [root]               # the machine's cron files, each with its package
#   ./drill-shared-services.sh check <facts>                   # exit 0 when the facts keep every promise
#   ./drill-shared-services.sh selftest                        # the collectors, then the check on an example
#   ARM=<noheader|noplain|nohba|nobucket|nocron|nomail> ./drill-shared-services.sh selftest
#
# The collectors read configuration, never a secret.
# `facts nginx` reads `nginx -T` output: nginx prints the main file and then every file it included, each after a
# line `# configuration file <path>:`, and the collector puts each included file back at its include line, the way
# nginx reads it (a pattern's files in the order nginx printed them; a relative path from the main file's directory).
# Input without those lines is read as one file, and any include in it stops the collector (exit 2), as does an
# include whose file is not in the output. It writes one server line per server block, one proxy line per location
# that has proxy_pass (with the headers it sets, by nginx's own rule: a level that sets any proxy_set_header replaces
# everything it would inherit, up to the http block), and one plain line per server that listens without TLS
# (a listen without `ssl`, or no listen at all, unless the server says `ssl on`) and proxies. fastcgi_pass,
# uwsgi_pass, scgi_pass and grpc_pass are not read: their headers are set by other directives.
# `facts hba` writes one hba line per line of the file, in order, and stops on an include it cannot follow.
# `facts cron` reads /etc/crontab, /etc/anacrontab, /etc/cron.d and /etc/cron.{hourly,daily,weekly,monthly} under
# <root> (default /), skipping the names cron and run-parts skip; asks dpkg which package owns each file; and compares
# the file's MD5 with the one the package shipped (its conffile list, else its md5sums file under DPKG_INFO, default
# /var/lib/dpkg/info): changed=1 when they differ, changed=? when the package lists no sum for it. It stops if users'
# crontabs or at jobs exist and cannot be read, unless SPOOL=skip says you know they were not read. systemd timers
# are not read. The other lines come from the places that know them. One fact per line:
#   server <name> tls=<0|1>
#   proxy <name> <location> sets=<header[,header...]|->
#   plain <name>
#   own <header>                                   # a header the proxy owns: set on every proxied request
#   plainok <name> reason=<word>                   # a name that may proxy over plain http, and why
#   hba <type> <database> <user> <address|-> <method>
#   bucket <bucket> key=<key-id>                   # one line per key that may use the bucket
#   cron <file> package=<package[+package...]|-> changed=<0|1|?>
#   mail <environment its declared entry names> env=<the value the door was given|->
# Headers are compared without case. An hba line of type local is judged by no guard; a network line (host, hostssl,
# hostnossl, hostgssenc, hostnogssenc) passes only as `reject`, or as hostssl with a method in STRONG (an environment
# variable, default "scram-sha-256 cert"). The order of hba lines is not judged.
# Exit codes, the same in every neenv drill: 0 the run proved what it set out to; 1 it did not; 2 it could not run.
# With ARM, one guard is removed from the check, and selftest exits 0 only when exactly that guard's case came out
# wrong and every other case came out as it must. ARM is refused outside selftest.
set -u
set -o pipefail
ARM=${ARM:-}
case $ARM in ''|noheader|noplain|nohba|nobucket|nocron|nomail) ;; *) echo "unknown arm: $ARM" >&2; exit 2 ;; esac
[[ -n $ARM && ${1:-} != selftest ]] && { echo "ARM is for selftest only; a real check keeps every guard" >&2; exit 2; }
command -v awk >/dev/null || { echo "awk is required" >&2; exit 2; }

# facts nginx <file>: server, proxy and plain lines.
facts_nginx() {
  [[ -r $1 ]] || { echo "cannot read $1" >&2; return 2; }
  awk '
    function uncomment(s,   i, c, q, out) { q = ""; out = ""
      for (i = 1; i <= length(s); i++) { c = substr(s, i, 1)
        if (q == "" && c == "#") break
        if (q == "" && (c == "\"" || c == "\x27")) q = c; else if (q != "" && c == q) q = ""
        out = out c }
      return out }
    function die(msg) { print msg > "/dev/stderr"; bad = 1; exit 2 }
    function globre(p,   r, i, c) { r = ""
      for (i = 1; i <= length(p); i++) { c = substr(p, i, 1)
        if (c == "*") r = r "[^/]*"; else if (c == "?") r = r "[^/]"
        else if (c ~ /[.+^$(){}|\\]/) r = r "\\" c; else r = r c }
      return "^" r "$" }
    # put section s into OUT, splicing every include in place
    function expand(s, depth,   i, u, pat, re, k, found) {
      if (depth > 20) die("includes nested more than 20 deep")
      for (i = START[s]; i <= STOP[s]; i++) {
        u = uncomment(L[i])
        if (u ~ /(^|[;{}[:space:]])include[[:space:]]/) {
          if (u !~ /^[[:space:]]*include[[:space:]]+[^[:space:];]+[[:space:]]*;[[:space:]]*$/) die("an include sharing its line with another directive: " L[i])
          if (!marked) die("an include in input that is not `nginx -T` output: " L[i])
          pat = u; sub(/^[[:space:]]*include[[:space:]]+/, "", pat); sub(/[[:space:]]*;.*$/, "", pat); gsub(/["\x27]/, "", pat)
          if (pat !~ /^\//) pat = PREFIX "/" pat
          re = globre(pat); found = 0
          for (k = 1; k <= ns; k++) if (PATH[k] ~ re) { found++; expand(k, depth + 1) }
          if (!found && pat !~ /[*?]/) die("included file not in the output: " pat)
          continue }
        OUT[++no] = L[i] } }
    { L[NR] = $0
      if ($0 ~ /^# configuration file .*:$/) { p = $0; sub(/^# configuration file /, "", p); sub(/:$/, "", p)
        if (ns) STOP[ns] = NR - 1; PATH[++ns] = p; START[ns] = NR + 1; marked = 1 } }
    END {
      if (bad) exit 2
      if (!marked) { ns = 1; START[1] = 1; PATH[1] = "" }
      STOP[ns] = NR
      PREFIX = PATH[1]; sub(/\/[^\/]*$/, "", PREFIX)
      no = 0; expand(1, 0)
      sp = 0; ST[0] = 0; nodes = 0; KIND[0] = "main"; SRV_OF[0] = 0
      for (li = 1; li <= no; li++) {
        line = uncomment(OUT[li]); n = length(line); tok = ""; q = ""
        for (i = 1; i <= n; i++) { c = substr(line, i, 1)
          if (q != "") { tok = tok c; if (c == q) q = ""; continue }
          if (c == "\"" || c == "\x27") { q = c; tok = tok c; continue }
          if (c ~ /[ \t\r]/) { word(tok); tok = ""; continue }
          if (c == ";" || c == "{" || c == "}") { word(tok); tok = ""; emit(c); continue }
          tok = tok c }
        word(tok) }
      if (sp != 0) die("unclosed block at the end of the configuration")
      for (id = 1; id <= nodes; id++) {
        if (!SERVER[id]) continue
        name = NAMES[id] == "" ? "_" : NAMES[id]; split(name, NM, ","); name = NM[1]
        if (!LISTENS[id]) PLAINL[id] = 1            # no listen: nginx listens on 80, without TLS
        if (SSLON[id]) { PLAINL[id] = 0; TLSL[id] = 1 }
        print "server " name " tls=" (TLSL[id] ? 1 : 0)
        proxies = 0
        for (k = 1; k <= nodes; k++) {
          if (SRV_OF[k] != id || !PASS[k]) continue
          proxies++
          for (u = k; u != 0 && !HAS[u]; u = PARENT[u]) ;
          s = (u == 0) ? "-" : SETS[u]
          where = (k == id) ? "(server)" : LOC[k]
          if (KIND[k] != "location" && k != id) { for (v = k; v != id && KIND[v] != "location"; v = PARENT[v]) ; where = (v == id ? "(server)" : LOC[v]) "(" KIND[k] ")" }
          gsub(/[[:space:]]+/, "_", where)
          print "proxy " name " " where " sets=" s }
        if (proxies && PLAINL[id]) print "plain " name
      } }
    function word(w) { if (w != "") { W[++nw] = w } }
    function emit(term,   name, i, h, id, ssl) {
      if (term == "}") {
        if (sp == 0) die("unbalanced } in the configuration")
        sp--; nw = 0; return }
      if (nw == 0) return
      name = W[1]
      if (term == "{") {
        id = ++nodes; PARENT[id] = ST[sp]; KIND[id] = name; ST[++sp] = id
        if (name == "server" && (sp == 1 || KIND[ST[sp - 1]] == "http")) { SERVER[id] = 1; SRV_OF[id] = id }
        else SRV_OF[id] = SRV_OF[PARENT[id]]
        if (name == "location") { LOC[id] = W[2]; for (i = 3; i <= nw; i++) LOC[id] = LOC[id] " " W[i] }
        nw = 0; return }
      id = ST[sp]
      if (name == "server_name" && SERVER[id]) { for (i = 2; i <= nw; i++) NAMES[id] = NAMES[id] (NAMES[id] == "" ? "" : ",") W[i] }
      else if (name == "listen" && SERVER[id]) { LISTENS[id]++; ssl = 0
        for (i = 3; i <= nw; i++) if (W[i] == "ssl") ssl = 1
        if (!ssl) PLAINL[id] = 1; else TLSL[id] = 1 }
      else if (name == "ssl" && W[2] == "on" && SERVER[id]) { SSLON[id] = 1 }
      else if (name == "proxy_set_header") { HAS[id] = 1; h = tolower(W[2]); gsub(/"/, "", h); SETS[id] = SETS[id] (SETS[id] == "" ? "" : ",") h }
      else if (name == "proxy_pass") { PASS[id] = 1 }
      nw = 0 }' "$1"
}

# facts hba <file>: one hba line per authentication line.
facts_hba() {
  [[ -r $1 ]] || { echo "cannot read $1" >&2; return 2; }
  awk '
    { sub(/\r$/, ""); sub(/#.*/, "") }
    NF == 0 { next }
    $1 ~ /^include/ { print "an include in " FILENAME " (line " NR "): this collector does not follow it" > "/dev/stderr"; bad = 1; exit }
    /"/ { print "a quoted field in " FILENAME " (line " NR "): this collector does not read it" > "/dev/stderr"; bad = 1; exit }
    $1 == "local" { if (NF < 4) { bad = 1; print "short line " NR > "/dev/stderr"; exit } print "hba local " $2 " " $3 " - " $4; next }
    $1 ~ /^host(ssl|nossl|gssenc|nogssenc)?$/ {
      if (NF < 5) { bad = 1; print "short line " NR > "/dev/stderr"; exit }
      addr = $4; m = 5
      if ($5 ~ /^[0-9.]+$/ || $5 ~ /^[0-9a-fA-F:]+$/ && $5 ~ /:/) { addr = $4 "/" $5; m = 6 }   # address and mask as two fields
      if (NF < m) { bad = 1; print "short line " NR > "/dev/stderr"; exit }
      print "hba " $1 " " $2 " " $3 " " addr " " $m; next }
    { print "unknown connection type on line " NR ": " $1 > "/dev/stderr"; bad = 1; exit }
    END { exit bad ? 2 : 0 }' "$1"
}

# owners <path>: the packages owning a path, joined by +, or nothing. dpkg-query -S also prints diversion lines and
# "a, b: /path" for a path two packages ship.
owners() {
  "$DQ" -S "$1" 2>/dev/null | awk -v p="$1" '
    /^diversion by / { next }
    { i = index($0, ": "); if (i == 0 || substr($0, i + 2) != p) next
      n = split(substr($0, 1, i - 1), a, /, */); for (k = 1; k <= n; k++) { sub(/:.*/, "", a[k]); if (a[k] != "" && !(a[k] in s)) { s[a[k]] = 1; out = out (out == "" ? "" : "+") a[k] } } }
    END { print out }'
}

# shipped_sum <package> <path>: the MD5 the package shipped for path, from its conffiles, else its md5sums file.
shipped_sum() {
  local pkg=$1 path=$2 sum f
  sum=$("$DQ" -W -f='${Conffiles}\n' "$pkg" 2>/dev/null | awk -v p="$path" '$1 == p && $3 != "obsolete" { print $2; exit }')
  if [[ -z $sum ]]; then
    for f in "$DPKG_INFO/$pkg.md5sums" "$DPKG_INFO/$pkg":*.md5sums; do
      [[ -r $f ]] || continue
      sum=$(awk -v p="${path#/}" '$2 == p { print $1; exit }' "$f"); [[ -n $sum ]] && break
    done
  fi
  echo "$sum"
}

# facts cron [root]: one cron line per cron file, with the packages that own it and whether it was changed.
facts_cron() {
  local root=${1:-/} f rel pkgs p sum have changed sp
  DQ=${DPKG_QUERY:-dpkg-query}; DPKG_INFO=${DPKG_INFO:-/var/lib/dpkg/info}
  root=${root%/}
  command -v "$DQ" >/dev/null || { echo "$DQ is required for facts cron" >&2; return 2; }
  command -v md5sum >/dev/null || { echo "md5sum is required for facts cron" >&2; return 2; }
  for sp in /var/spool/cron/crontabs /var/spool/cron/atjobs; do
    [[ -d $root$sp && ${SPOOL:-} != skip ]] || continue
    if [[ -r $root$sp && -x $root$sp ]]; then
      for f in "$root$sp"/*; do [[ -f $f && ${f##*/} != .SEQ ]] && echo "cron $sp/${f##*/} package=- changed=?"; done
    else
      echo "$sp exists and cannot be read here; run as root, or set SPOOL=skip to say it was not read" >&2; return 2
    fi
  done
  for f in "$root"/etc/crontab "$root"/etc/anacrontab "$root"/etc/cron.d/* "$root"/etc/cron.hourly/* \
           "$root"/etc/cron.daily/* "$root"/etc/cron.weekly/* "$root"/etc/cron.monthly/*; do
    [[ -f $f ]] || continue
    [[ ${f##*/} =~ ^[A-Za-z0-9_-]+$ ]] || continue          # the names cron and run-parts skip
    rel=${f#"$root"}
    pkgs=$(owners "$rel")
    changed=?
    if [[ -n $pkgs ]]; then
      have=$(md5sum <"$f" | cut -d' ' -f1)
      for p in ${pkgs//+/ }; do
        sum=$(shipped_sum "$p" "$rel")
        [[ -n $sum ]] && { [[ $sum == "$have" ]] && changed=0 || changed=1; break; }
      done
    fi
    echo "cron $rel package=${pkgs:--} changed=$changed"
  done
}

# check <facts>: prints one REFUSED line per broken promise and exits 1 if there is any, 0 if none.
check() {
  [[ -r $1 ]] || { echo "cannot read $1" >&2; return 2; }
  awk -v arm="$ARM" -v strong="${STRONG:-scram-sha-256 cert}" '
    function refuse(guard, msg) { if (arm != "no" guard) { printf "REFUSED %-7s %s\n", guard, msg; n++ } }
    function val(s,   i) { i = index(s, "="); return substr(s, i + 1) }
    BEGIN { n = 0; split(strong, SA, " "); for (k in SA) STRONGM[SA[k]] = 1 }
    { sub(/\r$/, "") }
    /^[[:space:]]*(#|$)/ { next }
    $1 == "server" && NF == 3 && $3 ~ /^tls=[01]$/ { judged++; next }
    $1 == "proxy" && NF == 4 && $4 ~ /^sets=/ { P[++np] = $2 " " $3; PS[np] = "," tolower(val($4)) ","; judged++; next }
    $1 == "plain" && NF == 2 { PL[++npl] = $2; judged++; next }
    $1 == "own" && NF == 2 { OWN[tolower($2)] = 1; nown++; next }
    $1 == "plainok" && NF == 3 && $3 ~ /^reason=[^[:space:]]+$/ { OK[$2] = val($3); next }
    $1 == "hba" && NF == 6 && $2 ~ /^(local|host(ssl|nossl|gssenc|nogssenc)?)$/ {
      judged++
      if ($2 == "local" || $6 == "reject") next
      if ($2 != "hostssl") refuse("hba", $3 "/" $4 " from " $5 " may sign in by " $6 " over a " $2 " line, which does not require TLS")
      else if (!($6 in STRONGM)) refuse("hba", $3 "/" $4 " from " $5 " may sign in by " $6 ", not a strong method")
      next }
    $1 == "bucket" && NF == 3 && $3 ~ /^key=[^[:space:]]+$/ {
      judged++; k = val($3)
      if (!(($2, k) in BK)) { BK[$2, k] = 1; NK[$2]++; KEYS[$2] = KEYS[$2] (KEYS[$2] == "" ? "" : ", ") k }
      next }
    $1 == "cron" && NF == 4 && $3 ~ /^package=[^[:space:]]+$/ && $4 ~ /^changed=[01?]$/ {
      judged++
      if (val($3) == "-") refuse("cron", $2 " is a cron job no package owns: put there by hand, outside the scheduler")
      else if (val($4) == "1") refuse("cron", $2 " is " val($3) "\x27s, changed by hand since it was installed")
      else if (val($4) == "?") refuse("cron", $2 " is " val($3) "\x27s, and no shipped sum says it is unchanged")
      next }
    $1 == "mail" && NF == 3 && $3 ~ /^env=[^[:space:]]+$/ {
      judged++; e = val($3)
      if (e == "-") refuse("mail", "the mail door declared for " $2 " was given no environment")
      else if (e != $2) refuse("mail", "the mail door declared for " $2 " believes it is in " e)
      next }
    { printf "malformed line %d: %s\n", NR, $0 > "/dev/stderr"; bad = 1 }
    END {
      if (!judged) { print "no server, proxy, hba, bucket, cron or mail line: nothing was read" > "/dev/stderr"; bad = 1 }
      if (np && !nown) { print "proxy lines but no own line: name the headers the proxy owns" > "/dev/stderr"; bad = 1 }
      if (bad) exit 2
      for (i = 1; i <= np; i++) { miss = ""
        for (h in OWN) if (index(PS[i], "," h ",") == 0) miss = miss (miss == "" ? "" : ",") h
        if (miss != "") { split(P[i], a, " "); refuse("header", a[1] " " a[2] " proxies without setting " miss ", so a caller can type it") } }
      for (i = 1; i <= npl; i++) if (!(PL[i] in OK)) refuse("plain", PL[i] " proxies over plain http, and no plainok line says why")
      for (b in NK) if (NK[b] > 1) refuse("bucket", b " may be used by " NK[b] " keys: " KEYS[b])
      exit n > 0 ? 1 : 0 }' "$1"
}

selftest() {
  local d; d=$(mktemp -d "${TMPDIR:-/tmp}/drill-shared.XXXXXX") || exit 2
  trap 'rm -rf "$d"' EXIT
  local got want
  # The nginx collector, on made-up `nginx -T` output: an http-level header, a site spliced in from an include, a
  # location whose own header replaces the inherited ones, a plain proxy, a redirect, and `ssl on`.
  cat >"$d/nginx-T.txt" <<'EOF'
# configuration file /etc/nginx/nginx.conf:
http {
    proxy_set_header X-Client-Identity "";   # inherited by any level that sets none
    include sites/*;
}

# configuration file /etc/nginx/sites/app1:
server {                                   # the redirect: listens without TLS, proxies nothing
    listen 80;
    server_name app1.example.org;
    location / { return 301 https://app1.example.org$request_uri; }
}
server {
    listen 443 ssl;
    server_name app1.example.org www.app1.example.org;
    location / { proxy_pass http://127.0.0.1:3000; }
    location /api/ {
        proxy_set_header X-Tenant "t1";
        proxy_pass http://127.0.0.1:3001;
    }
}

# configuration file /etc/nginx/sites/hook:
server {
    listen 80;
    server_name hook.example.org;
    location / { proxy_set_header X-Tenant ""; proxy_pass http://127.0.0.1:3002; }
}
server {
    listen 8443;
    ssl on;
    server_name old.example.org;
    location / { proxy_pass http://127.0.0.1:3003; }
}
EOF
  got=$(facts_nginx "$d/nginx-T.txt") || { echo "facts nginx could not run" >&2; exit 2; }
  want=$'server app1.example.org tls=0\nserver app1.example.org tls=1\nproxy app1.example.org / sets=x-client-identity\nproxy app1.example.org /api/ sets=x-tenant\nserver hook.example.org tls=0\nproxy hook.example.org / sets=x-tenant\nplain hook.example.org\nserver old.example.org tls=1\nproxy old.example.org / sets=x-client-identity'
  if [[ $got != "$want" ]]; then echo "facts nginx wrote the wrong lines: $got" >&2; exit 2; fi
  echo "ok    nginx collector  splices includes, inherits from http, replaces on a level that sets its own, reads ssl on"
  printf 'server { location / { proxy_pass http://x;\n' >"$d/broken.conf"
  if facts_nginx "$d/broken.conf" >/dev/null 2>&1; then echo "facts nginx read an unclosed block" >&2; exit 2; fi
  printf 'server {\n    include extra.conf;\n}\n' >"$d/inc.conf"
  if facts_nginx "$d/inc.conf" >/dev/null 2>&1; then echo "facts nginx passed an include it could not follow" >&2; exit 2; fi
  echo "ok    nginx collector  stops on an unclosed block, and on an include outside nginx -T output"
  # The hba collector: local, a mask in two fields, and an include it must stop on.
  printf '%s\n' 'local all postgres peer' 'hostssl app1 app1 10.0.0.0 255.0.0.0 scram-sha-256  # a mask' \
    'host all all 192.0.2.7/32 reject' >"$d/pg_hba.conf"
  got=$(facts_hba "$d/pg_hba.conf") || { echo "facts hba could not run" >&2; exit 2; }
  want=$'hba local all postgres - peer\nhba hostssl app1 app1 10.0.0.0/255.0.0.0 scram-sha-256\nhba host all all 192.0.2.7/32 reject'
  if [[ $got != "$want" ]]; then echo "facts hba wrote the wrong lines: $got" >&2; exit 2; fi
  echo 'include_dir conf.d' >>"$d/pg_hba.conf"
  if facts_hba "$d/pg_hba.conf" >/dev/null 2>&1; then echo "facts hba followed past an include" >&2; exit 2; fi
  echo "ok    hba collector    reads local and network lines, joins a mask, stops on an include"
  # The cron collector, on a made-up root, with a stand-in for dpkg: one package file as shipped, one changed by hand,
  # one shipped by two packages behind a diversion line, one no package owns, and a name cron skips.
  mkdir -p "$d/root/etc/cron.d" "$d/root/etc/cron.daily" "$d/info"
  echo 'as shipped' >"$d/root/etc/cron.d/pkgjob"; echo 'edited' >"$d/root/etc/cron.d/editedjob"
  echo 'two' >"$d/root/etc/cron.daily/shared"; : >"$d/root/etc/cron.daily/handmade"; : >"$d/root/etc/cron.d/skipped.dpkg-old"
  local s1 s2 s3; s1=$(echo 'as shipped' | md5sum | cut -d' ' -f1); s2=$(echo 'original' | md5sum | cut -d' ' -f1)
  s3=$(echo 'two' | md5sum | cut -d' ' -f1)
  echo "$s3  etc/cron.daily/shared" >"$d/info/pkgb.md5sums"
  cat >"$d/dq" <<EOF
#!/bin/sh
case "\$1 \$2" in
  "-S /etc/cron.d/pkgjob")      echo "pkga: /etc/cron.d/pkgjob" ;;
  "-S /etc/cron.d/editedjob")   echo "pkga: /etc/cron.d/editedjob" ;;
  "-S /etc/cron.daily/shared")  echo "diversion by pkgc from: /etc/cron.daily/shared"; echo "pkga, pkgb:amd64: /etc/cron.daily/shared" ;;
  -W*) echo " /etc/cron.d/pkgjob $s1"; echo " /etc/cron.d/editedjob $s2" ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$d/dq"
  got=$(DPKG_QUERY="$d/dq" DPKG_INFO="$d/info" facts_cron "$d/root") || { echo "facts cron could not run" >&2; exit 2; }
  want=$'cron /etc/cron.d/editedjob package=pkga changed=1\ncron /etc/cron.d/pkgjob package=pkga changed=0\ncron /etc/cron.daily/handmade package=- changed=?\ncron /etc/cron.daily/shared package=pkga+pkgb changed=0'
  if [[ $got != "$want" ]]; then echo "facts cron wrote the wrong lines: $got" >&2; exit 2; fi
  mkdir -p "$d/root/var/spool/cron/crontabs"; chmod 300 "$d/root/var/spool/cron/crontabs"
  if [[ -r $d/root/var/spool/cron/crontabs ]]; then
    echo "skip  cron collector   the unreadable-crontabs stop (this account reads any directory, so it cannot be shown)"
  else
    if DPKG_QUERY="$d/dq" DPKG_INFO="$d/info" facts_cron "$d/root" >/dev/null 2>&1; then echo "facts cron passed without reading users' crontabs" >&2; exit 2; fi
    got=$(SPOOL=skip DPKG_QUERY="$d/dq" DPKG_INFO="$d/info" facts_cron "$d/root") || { echo "facts cron with SPOOL=skip could not run" >&2; exit 2; }
    [[ $got == "$want" ]] || { echo "facts cron with SPOOL=skip wrote the wrong lines: $got" >&2; exit 2; }
  fi
  chmod 700 "$d/root/var/spool/cron/crontabs"
  echo "ok    cron collector   names each file's packages, finds a hand edit, stops on unread crontabs unless SPOOL=skip"
  cat >"$d/facts" <<'EOF'
# one proxy, one database, one bucket, one machine's cron, two mail doors
own X-Client-Identity
own X-Tenant
server app1.example.org tls=1
proxy app1.example.org / sets=host,x-client-identity,x-tenant
server hook.example.org tls=0
proxy hook.example.org / sets=x-client-identity,x-tenant
plain hook.example.org
plainok hook.example.org reason=machine-callers-not-yet-on-https
hba local all postgres - peer
hba host all all 192.0.2.7/32 reject
hba hostssl app1 app1 0.0.0.0/0 scram-sha-256
bucket app1-store key=GK1
bucket app2-store key=GK2
cron /etc/cron.d/certbot package=certbot changed=0
mail production env=production
mail staging env=staging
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
    if [[ $got == "$want" ]]; then printf 'ok    %-16s %s\n' "$name" "$got, as it must"
    else printf 'WRONG %-16s %s, not %s\n' "$name" "$got" "$want"; fails=$((fails + 1)); wrong+=("$guard"); fi
  }
  run_case as-published    -       ''
  run_case typed-identity  header  's/^proxy app1.example.org \/ sets=host,x-client-identity,x-tenant$/proxy app1.example.org \/ sets=host,x-tenant/'
  run_case plain-proxy     plain   '/^plainok /d'
  run_case database-no-tls hba     's/^hba hostssl app1 app1 0.0.0.0\/0 scram-sha-256$/hba host app1 app1 0.0.0.0\/0 scram-sha-256/'
  run_case shared-bucket   bucket  's/^bucket app2-store key=GK2$/bucket app1-store key=GK2/'
  run_case hand-cron       cron    's/^cron \/etc\/cron.d\/certbot package=certbot changed=0$/cron \/etc\/cron.d\/certbot package=certbot changed=1/'
  run_case mail-wrong-env  mail    's/^mail staging env=staging$/mail staging env=production/'
  if [[ -z $ARM ]]; then
    (( fails == 0 )) && { echo "proved: every guard refuses its own case"; exit 0; }
    echo "NOT proved: $fails case(s) wrong"; exit 1
  fi
  if (( fails == 1 )) && [[ ${wrong[0]} == "${ARM#no}" ]]; then
    echo "arm $ARM: exactly its own case came out wrong, so that guard is what catches it"; exit 0; fi
  echo "arm $ARM: ${fails} case(s) wrong (${wrong[*]:-none}); the drill cannot tell"; exit 1
}

case ${1:-} in
  facts)
    case ${2:-} in
      nginx) [[ $# == 3 ]] || { echo "usage: $0 facts nginx <nginx -T output>" >&2; exit 2; }; facts_nginx "$3"; exit $? ;;
      hba)   [[ $# == 3 ]] || { echo "usage: $0 facts hba <pg_hba.conf>" >&2; exit 2; }; facts_hba "$3"; exit $? ;;
      cron)  [[ $# -le 3 ]] || { echo "usage: $0 facts cron [root]" >&2; exit 2; }; facts_cron "${3:-/}"; exit $? ;;
      *)     echo "usage: $0 facts nginx <file> | facts hba <pg_hba.conf> | facts cron [root]" >&2; exit 2 ;;
    esac ;;
  check)    [[ $# == 2 ]] || { echo "usage: $0 check <facts>" >&2; exit 2; }; check "$2"; exit $? ;;
  selftest) selftest ;;
  *)        echo "usage: $0 facts nginx|hba|cron ... | check <facts> | selftest" >&2; exit 2 ;;
esac
