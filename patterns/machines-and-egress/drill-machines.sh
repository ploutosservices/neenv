#!/usr/bin/env bash
# drill-machines.sh: machines and their network keep six promises. Every machine anything names is in the catalogue;
# every mesh member (an anchor, or a client peer the anchors admit) holds exactly one address of its own on the mesh,
# under a name no other member has; a peer that admits more than its own mesh address names a home anchor (that only
# the home admits the rest is the anchors' template's job, and is not checked here); only an internet edge listens
# for the internet; every cloud machine is barred from its provider's metadata service; and no development machine
# runs a production listener.
#
#   ./drill-machines.sh facts inventory <inventory.ini>   # an Ansible INI inventory, as machine lines
#   ./drill-machines.sh facts peers <peers.yml>           # a mesh peer list, as peer lines
#   ./drill-machines.sh check <facts>       # exit 0 when the facts keep every promise
#   ./drill-machines.sh selftest            # the collectors, then the check on an example: one passing, ten broken
#   ARM=<noundeclared|nomesh|nowide|noinward|nometadata|nodevprod> ./drill-machines.sh selftest
#
# `facts inventory` reads an INI inventory and writes one machine line per host, with its kind: devbox if it is in
# the group DEV_GROUP (default devbox), cloud if in CLOUD_GROUP (default cloud), otherwise server. Hosts before the
# first section are hosts with no group; membership through `[group:children]` counts; `[group:vars]` is skipped; a
# host's `:port` is dropped; a host range (web[01:09]) stops the reader (exit 2): expand it first. A comment starts
# with # or ; at the start of a line or after a space. `facts peers` reads a peer list of the shape
#   - name: laptop1
#     public_key: "<key>"            # a peer with an empty key is skipped, as the play that installs peers skips it
#     allowed_address: "10.8.0.10/32"
#     home: site1                    # optional: the one anchor this peer dials
# (any `- key:` line starts the next peer; values may be quoted with ' or ") and writes one peer line per peer. It
# reads no private key. The other lines come from the places that know them: an anchor line per mesh anchor, from its
# own configuration; a seen line per machine some other source names (the cloud provider's list, the routers' leases,
# the placement registry); an edge line per machine the internet reaches (a router forward's target); a listen line
# per declared listener; and a metadata line per cloud machine, from its firewall. One fact per line:
#   machine <name> kind=<server|cloud|devbox>
#   seen <name> source=<word>
#   anchor <name> addr=<ipv4>
#   peer <name> addr=<cidr[,cidr...]> home=<anchor|->
#   edge <machine>
#   listen <machine> <port> env=<environment> reach=<zone[,zone...]|->
#   metadata <machine> blocked=<0|1>
# The mesh is MESH (default 10.8.0.0/24, IPv4). A peer's address may be IPv4 or IPv6 with an optional prefix; any
# other spelling is a malformed line. The internet is the zone named public. Production is the environment named
# production.
# Exit codes, the same in every neenv drill: 0 the run proved what it set out to; 1 it did not; 2 it could not run.
# With ARM, one guard is removed from the check, and selftest exits 0 only when every case that came out wrong
# belongs to that guard, at least one did, and every other case came out as it must. ARM is refused outside selftest.
set -u
set -o pipefail
ARM=${ARM:-}
case $ARM in ''|noundeclared|nomesh|nowide|noinward|nometadata|nodevprod) ;; *) echo "unknown arm: $ARM" >&2; exit 2 ;; esac
[[ -n $ARM && ${1:-} != selftest ]] && { echo "ARM is for selftest only; a real check keeps every guard" >&2; exit 2; }
command -v awk >/dev/null || { echo "awk is required" >&2; exit 2; }

# facts inventory <ini>: one machine line per host.
facts_inventory() {
  [[ -r $1 ]] || { echo "cannot read $1" >&2; return 2; }
  awk -v dev="${DEV_GROUP:-devbox}" -v cloud="${CLOUD_GROUP:-cloud}" '
    function member(h, grp,   k, c, kids, j, r) {
      if ((h, grp) in IN) return 1
      for (k in PARENT) { c = split(PARENT[k], kids, " "); for (j = 1; j <= c; j++) if (kids[j] == grp && depth < 50) {
        depth++; r = member(h, k); depth--; if (r) return 1 } }
      return 0 }
    BEGIN { mode = "hosts"; g = "ungrouped" }
    { sub(/\r$/, ""); line = $0; sub(/(^|[[:space:]])[#;].*$/, "", line) }
    line ~ /^[[:space:]]*$/ { next }
    line ~ /^[[:space:]]*\[/ {
      s = line; gsub(/^[[:space:]]*\[|\][[:space:]]*$/, "", s); mode = "hosts"; g = s
      if (s ~ /:children$/) { mode = "children"; sub(/:children$/, "", g) }
      else if (s ~ /:vars$/) mode = "vars"
      else if (s ~ /:/) { printf "a section the reader does not know: [%s]\n", s > "/dev/stderr"; bad = 1 }
      next }
    { split(line, w, /[[:space:]]+/); first = (w[1] == "" ? w[2] : w[1]) }
    mode == "vars" { next }
    mode == "children" { PARENT[first] = PARENT[first] " " g; next }
    first ~ /\[/ { printf "a host range the reader does not expand: %s\n", first > "/dev/stderr"; bad = 1; next }
    { sub(/:[0-9]+$/, "", first)
      if (!(first in SEEN)) { SEEN[first] = 1; ORDER[++n] = first }; IN[first, g] = 1 }
    END {
      if (bad) exit 2
      if (!n) { print "no host in the inventory" > "/dev/stderr"; exit 2 }
      for (i = 1; i <= n; i++) { h = ORDER[i]; depth = 0
        kind = member(h, dev) ? "devbox" : (member(h, cloud) ? "cloud" : "server")
        print "machine " h " kind=" kind } }' "$1"
}

# facts peers <yml>: one peer line per peer with a key.
facts_peers() {
  [[ -r $1 ]] || { echo "cannot read $1" >&2; return 2; }
  awk '
    function value(s,   q, c) { sub(/^[^:]*:[[:space:]]*/, "", s); c = substr(s, 1, 1)
      if (c == "\"" || c == "\047") { s = substr(s, 2); q = index(s, c); return q ? substr(s, 1, q - 1) : "" }
      sub(/(^|[[:space:]]+)#.*$/, "", s); sub(/[[:space:]]+$/, "", s); return s }
    function flush() {
      if (!open) return
      open = 0
      if (key == "") { name = ""; addr = ""; home = ""; return }
      if (name == "" || name ~ /[[:space:]]/) { print "a peer with a key and no name, or one with a space" > "/dev/stderr"; bad = 1 }
      if (addr == "") { printf "peer %s has no address\n", name > "/dev/stderr"; bad = 1 }
      if (home ~ /[[:space:]]/) { printf "peer %s has a home with a space\n", name > "/dev/stderr"; bad = 1 }
      print "peer " name " addr=" addr " home=" (home == "" ? "-" : home); n++
      name = ""; key = ""; addr = ""; home = "" }
    function field(s,   k) { k = s; sub(/^[[:space:]]*(-[[:space:]]+)?/, "", k); sub(/:.*$/, "", k)
      if (k == "name") name = value(s)
      else if (k == "public_key") key = value(s)
      else if (k == "allowed_address") { addr = value(s); gsub(/[[:space:]]/, "", addr) }
      else if (k == "home") home = value(s) }
    { sub(/\r$/, "") }
    /^[[:space:]]*-[[:space:]]+[A-Za-z_][A-Za-z0-9_]*:/ { flush(); open = 1; s = $0; sub(/-[[:space:]]+/, "", s); field(s); next }
    open && /^[[:space:]]+[A-Za-z_][A-Za-z0-9_]*:/ { field($0); next }
    END { flush(); if (bad) exit 2; if (!n) { print "no peer with a key in the list" > "/dev/stderr"; exit 2 } }' "$1"
}

# check <facts>: prints one REFUSED line per broken promise and exits 1 if there is any, 0 if none.
check() {
  [[ -r $1 ]] || { echo "cannot read $1" >&2; return 2; }
  awk -v arm="$ARM" -v mesh="${MESH:-10.8.0.0/24}" '
    function refuse(guard, msg) { if (arm != "no" guard) { printf "REFUSED %-10s %s\n", guard, msg; n++ } }
    function val(s,   i) { i = index(s, "="); return substr(s, i + 1) }
    function ip4(s,   p, c, k, v) { c = split(s, p, "."); if (c != 4) return -1; v = 0
      for (k = 1; k <= 4; k++) { if (p[k] !~ /^[0-9]+$/ || p[k] + 0 > 255) return -1; v = v * 256 + p[k] } return v }
    function goodaddr(a,   x, pre, i) { x = a; pre = ""; i = index(a, "/")
      if (i) { x = substr(a, 1, i - 1); pre = substr(a, i + 1); if (pre !~ /^[0-9]+$/) return 0 }
      if (ip4(x) >= 0) return pre == "" || pre + 0 <= 32
      if (x ~ /^[0-9a-fA-F:]+$/ && x ~ /:/) return pre == "" || pre + 0 <= 128
      return 0 }
    function goodlist(l,   p, c, k) { c = split(l, p, ","); for (k = 1; k <= c; k++) if (!goodaddr(p[k])) return 0; return c > 0 }
    function inmesh(a) { return a >= 0 && int(a / span) == int(mbase / span) }
    function name(who) { if (who in NAMED) refuse("mesh", who " is the name of two mesh members"); NAMED[who] = 1 }
    BEGIN { n = 0; split(mesh, M, "/"); mbase = ip4(M[1]); mbits = M[2] + 0
      if (mbase < 0 || M[2] !~ /^[0-9]+$/ || mbits < 8 || mbits > 30) { print "MESH is not an IPv4 network: " mesh > "/dev/stderr"; exit 2 }
      span = 2 ^ (32 - mbits) }
    { sub(/\r$/, "") }
    /^[[:space:]]*(#|$)/ { next }
    $1 == "machine" && NF == 3 && $3 ~ /^kind=(server|cloud|devbox)$/ { MACH[$2] = val($3); machines++; next }
    $1 == "seen" && NF == 3 && $3 ~ /^source=[^[:space:]]+$/ { SEENL[NR] = $2 " " val($3); next }
    $1 == "anchor" && NF == 3 && $3 ~ /^addr=/ && ip4(val($3)) >= 0 { ANCH[$2] = 1; MEMBER[NR] = "anchor " $2 " " val($3); next }
    $1 == "peer" && NF == 4 && $3 ~ /^addr=/ && goodlist(val($3)) && $4 ~ /^home=./ { MEMBER[NR] = "peer " $2 " " val($3); HOME[NR] = val($4); next }
    $1 == "edge" && NF == 2 { EDGE[$2] = 1; next }
    $1 == "listen" && NF == 5 && $3 ~ /^[0-9]+$/ && $4 ~ /^env=./ && $5 ~ /^reach=./ { LIST[NR] = $2 " " $3 " " val($4) " " val($5); next }
    $1 == "metadata" && NF == 3 && $3 ~ /^blocked=[01]$/ { META[$2] = val($3); next }
    { printf "malformed line %d: %s\n", NR, $0 > "/dev/stderr"; bad = 1 }
    END {
      if (!machines) { print "no machine line: no catalogue was read" > "/dev/stderr"; bad = 1 }
      if (bad) exit 2
      for (k = 1; k <= NR; k++) {
        if (k in SEENL) { split(SEENL[k], a, " ")
          if (!(a[1] in MACH)) refuse("undeclared", a[1] " is named by " a[2] " and is not in the catalogue") }
        if (k in LIST) { split(LIST[k], a, " "); m = a[1]; port = a[2]; env = a[3]; reach = a[4]
          if (!(m in MACH)) { refuse("undeclared", m " listens on " port " and is not in the catalogue"); continue }
          if ((("," reach ",") ~ /,public,/) && MACH[m] != "cloud" && !(m in EDGE))
            refuse("inward", m " listens on " port " for the internet and is no edge: no forward reaches it")
          if (env == "production" && MACH[m] == "devbox")
            refuse("devprod", m " is a development machine and runs a production listener on " port) }
        if (k in MEMBER) { split(MEMBER[k], a, " "); kind = a[1]; who = a[2]; name(who); c = split(a[3], ad, ","); own = 0; beyond = 0
          for (j = 1; j <= c; j++) { x = ad[j]; pre = 32; if (index(x, "/")) { pre = substr(x, index(x, "/") + 1); x = substr(x, 1, index(x, "/") - 1) }
            v = ip4(x)
            if (v >= 0 && inmesh(v) && pre + 0 == 32) { own++; if (v in USED && USED[v] != who) refuse("mesh", who " holds " x ", which " USED[v] " holds too"); else USED[v] = who }
            else beyond++ }
          if (own != 1) refuse("mesh", kind " " who " holds " own " addresses of its own on the mesh " mesh ", not one")
          if (kind == "peer" && beyond > 0 && !(HOME[k] in ANCH))
            refuse("wide", "peer " who " admits " a[3] ", more than its own mesh address, and names no anchor as its home") } }
      for (m in EDGE) if (!(m in MACH)) refuse("undeclared", m " is an edge and is not in the catalogue")
      for (m in META) if (!(m in MACH)) refuse("undeclared", m " has a metadata line and is not in the catalogue")
      for (m in MACH) if (MACH[m] == "cloud" && META[m] != "1")
        refuse("metadata", m " is a cloud machine whose provider metadata service is not blocked")
      exit n > 0 ? 1 : 0 }' "$1"
}

selftest() {
  local d; d=$(mktemp -d "${TMPDIR:-/tmp}/drill-machines.XXXXXX") || exit 2
  trap 'rm -rf "$d"' EXIT
  # The collectors, on a made-up inventory and peer list.
  cat >"$d/inventory.ini" <<'EOF'
# a host with no group, two servers, a cloud machine through a child group, a development machine
mon1
[servers]
web1 ansible_host=10.0.1.11 # a comment after a space
db1:2222  ansible_host=10.0.1.12 note=a#b
[cloud_web]
edge1 ansible_host=edge1.example.org
[cloud:children]
cloud_web
[cloud:vars]
ansible_user=automation
[devbox]
dev1
[frontends]
web1
EOF
  cat >"$d/peers.yml" <<'EOF'
peers:
  - name: laptop1
    public_key: "AAAA"
    allowed_address: "10.8.0.10/32"
    comment: "a laptop"
  - public_key: 'BBBB'
    name: pi1
    allowed_address: "10.8.0.30/32,0.0.0.0/0"   # it leaves by its own site
    home: site1    # it dials site1 only
  - name: notyet
    public_key: ""
    allowed_address: "10.8.0.40/32"
EOF
  local got want
  got=$(DEV_GROUP=devbox CLOUD_GROUP=cloud facts_inventory "$d/inventory.ini") || { echo "facts inventory could not run" >&2; exit 2; }
  want=$'machine mon1 kind=server\nmachine web1 kind=server\nmachine db1 kind=server\nmachine edge1 kind=cloud\nmachine dev1 kind=devbox'
  if [[ $got != "$want" ]]; then echo "facts inventory wrote the wrong lines: $got" >&2; exit 2; fi
  printf '[servers]\nweb[01:02]\n' >"$d/range.ini"
  if facts_inventory "$d/range.ini" >/dev/null 2>&1; then echo "facts inventory read a host range instead of stopping" >&2; exit 2; fi
  got=$(facts_peers "$d/peers.yml") || { echo "facts peers could not run" >&2; exit 2; }
  want=$'peer laptop1 addr=10.8.0.10/32 home=-\npeer pi1 addr=10.8.0.30/32,0.0.0.0/0 home=site1'
  if [[ $got != "$want" ]]; then echo "facts peers wrote the wrong lines: $got" >&2; exit 2; fi
  echo "ok    collectors       read hosts with their kind and keyed peers with their addresses, skip the rest, stop on a range"
  cat >"$d/facts" <<'EOF'
# two sites and a cloud machine, one laptop, one homed machine
machine web1 kind=server
machine db1 kind=server
machine edge1 kind=cloud
machine dev1 kind=devbox
seen web1 source=placement
seen dev1 source=leases
anchor site1 addr=10.8.0.1
anchor site2 addr=10.8.0.2
anchor edge1 addr=10.8.0.3
peer laptop1 addr=10.8.0.10/32 home=-
peer pi1 addr=10.8.0.30/32,0.0.0.0/0 home=site1
edge web1
listen web1 443 env=production reach=public,cluster
listen db1 5432 env=production reach=cluster
listen edge1 443 env=production reach=public
listen dev1 3000 env=dev reach=-
metadata edge1 blocked=1
EOF
  printf 'machine web1 kind=server\nanchor site1 addr=10.8.0.1\npeer pi1 addr=10.8.0.300/32,0.0.0.0/0 home=site1\n' >"$d/badaddr.facts"
  check "$d/badaddr.facts" >/dev/null 2>&1; [[ $? == 2 ]] || { echo "the check read a malformed address instead of stopping" >&2; exit 2; }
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
    if [[ $got == "$want" ]]; then printf 'ok    %-17s %s\n' "$name" "$got, as it must"
    else printf 'WRONG %-17s %s, not %s\n' "$name" "$got" "$want"; fails=$((fails + 1)); wrong+=("$guard"); fi
  }
  run_case as-published      -          ''
  run_case unknown-machine   undeclared 's/^seen dev1 source=leases$/seen box9 source=leases/'
  run_case unknown-listener  undeclared 's/^listen db1 5432 env=production reach=cluster$/listen db9 5432 env=production reach=cluster/'
  run_case unknown-edge      undeclared 's/^edge web1$/edge web1\nedge box8/'
  run_case shared-address    mesh       's#^peer laptop1 addr=10.8.0.10/32#peer laptop1 addr=10.8.0.30/32#'
  run_case anchor-off-mesh   mesh       's/^anchor site2 addr=10.8.0.2$/anchor site2 addr=10.9.0.2/'
  run_case two-addresses     mesh       's#^peer pi1 addr=10.8.0.30/32,#peer pi1 addr=10.8.0.30/32,10.8.0.31/32,#'
  run_case one-name-twice    mesh       's/^peer laptop1 /peer site2 /'
  run_case default-route     wide       's#^peer laptop1 addr=10.8.0.10/32 home=-$#peer laptop1 addr=10.8.0.10/32,0.0.0.0/0 home=-#'
  run_case open-inside       inward     's/^listen db1 5432 env=production reach=cluster$/listen db1 5432 env=production reach=public/'
  run_case metadata-open     metadata   's/^metadata edge1 blocked=1$/metadata edge1 blocked=0/'
  run_case metadata-unsaid   metadata   '/^metadata edge1 blocked=1$/d'
  run_case prod-on-devbox    devprod    's/^listen dev1 3000 env=dev reach=-$/listen dev1 3000 env=production reach=-/'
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
    [[ $# == 3 ]] || { echo "usage: $0 facts inventory <inventory.ini> | facts peers <peers.yml>" >&2; exit 2; }
    case $2 in
      inventory) facts_inventory "$3"; exit $? ;;
      peers)     facts_peers "$3"; exit $? ;;
      *) echo "usage: $0 facts inventory <inventory.ini> | facts peers <peers.yml>" >&2; exit 2 ;;
    esac ;;
  check)    [[ $# == 2 ]] || { echo "usage: $0 check <facts>" >&2; exit 2; }; check "$2"; exit $? ;;
  selftest) selftest ;;
  *)        echo "usage: $0 facts inventory|peers <file> | check <facts> | selftest" >&2; exit 2 ;;
esac
