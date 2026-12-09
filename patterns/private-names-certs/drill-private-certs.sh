#!/usr/bin/env bash
# drill-private-certs.sh: certificates for private names keep their six promises. A publicly trusted certificate is
# issued by DNS challenge, never by answering on the name; one certificate covers one site; each name is issued by
# the issuer its zone calls for; a name that resolves to a private address is refused to public callers by the
# server, not hidden by the address; no served certificate is inside three weeks of expiry; and the credential that
# writes the challenge can edit DNS records and nothing more.
#
#   ./drill-private-certs.sh facts <letsencrypt-dir> [public-ca-host]   # certbot's lineages as fact lines
#   ./drill-private-certs.sh check <facts>       # exit 0 when the facts keep every promise
#   ./drill-private-certs.sh selftest            # the collector, then the check on an example: one passing, six broken
#   ARM=<nodns|nosite|noissuer|noguard|noexpiry|noscope> ./drill-private-certs.sh selftest
#
# facts reads <letsencrypt-dir>/renewal/*.conf (the authenticator and the CA's directory URL) and the certificate
# each names (its names and its expiry). A lineage whose server is on [public-ca-host] (default
# acme-v02.api.letsencrypt.org; a renewal file with no server is certbot's default, the public one) is public; any
# other is private. The other lines come from the places that know them: one name line per name a server answers,
# from your zone files; one guard line per name that resolves to a private address, from a request to it from
# outside (or your proxy's configuration); and one token line per DNS credential, from your DNS provider's token
# settings. One fact per line (# starts a comment):
#   lineage <name> issuer=<public|private> auth=<dns|http|webroot|other> other_site=<0|1> days=<n>
#   name <fqdn> zone=<public|private> resolves=<private|public> issuer=<public|private>
#   guard <fqdn> refuses_public=<0|1>
#   token <name> scope=<dns|wide>
# other_site=1 when the certificate carries a name that is neither the lineage's own nor www. in front of it, or a
# wildcard (names compared in lower case; certbot's -0001 suffix on a lineage is ignored; a certificate with no
# alternative names is judged by its common name). auth=other covers certbot's manual plugin even with a DNS hook,
# and a server other than the public one (its staging server included) counts as private: read those by hand.
# Tunable through the environment: WARN_DAYS (default 21; the renewal client renews at 30).
# Exit codes, the same in every neenv drill: 0 the run proved what it set out to; 1 it did not; 2 it could not run.
# With ARM, one guard is removed from the check, and selftest exits 0 only when exactly that guard's case came out
# wrong (the guard line has two) and every other case came out as it must. ARM is refused outside selftest.
set -u
set -o pipefail
ARM=${ARM:-}
case $ARM in ''|nodns|nosite|noissuer|noguard|noexpiry|noscope) ;; *) echo "unknown arm: $ARM" >&2; exit 2 ;; esac
[[ -n $ARM && ${1:-} != selftest ]] && { echo "ARM is for selftest only; a real check keeps every guard" >&2; exit 2; }
command -v awk >/dev/null || { echo "awk is required" >&2; exit 2; }

# facts <dir> [public-ca-host]: one lineage line per renewal file. Reads public certificates only, never a key.
facts() {
  command -v openssl >/dev/null || { echo "openssl is required for facts" >&2; return 2; }
  local dir=$1 pub=${2:-acme-v02.api.letsencrypt.org} conf name auth server cert issuer sans other end days now out="" base
  [[ -d $dir/renewal ]] || { echo "no renewal directory under $dir" >&2; return 2; }
  [[ -r $dir/renewal && -x $dir/renewal ]] || { echo "cannot read $dir/renewal" >&2; return 2; }
  now=$(date +%s)
  shopt -s nullglob
  local confs=("$dir"/renewal/*.conf)
  (( ${#confs[@]} )) || { echo "no renewal file under $dir/renewal" >&2; return 2; }
  for conf in "${confs[@]}"; do
    [[ -r $conf ]] || { echo "cannot read $conf" >&2; return 2; }
    name=$(basename "$conf" .conf)
    auth=$(sed -nE 's/^[[:space:]]*authenticator[[:space:]]*=[[:space:]]*//p' "$conf" | head -n1)
    server=$(sed -nE 's/^[[:space:]]*server[[:space:]]*=[[:space:]]*//p' "$conf" | head -n1)
    cert=$(sed -nE 's/^[[:space:]]*cert[[:space:]]*=[[:space:]]*//p' "$conf" | head -n1)
    [[ -n $cert ]] || cert=$dir/live/$name/cert.pem
    [[ -r $cert ]] || { echo "cannot read the certificate of $name" >&2; return 2; }
    case $auth in dns-*) auth=dns ;; nginx|apache|standalone) auth=http ;; webroot) ;; *) auth=other ;; esac
    if [[ -z $server || $server == *"://$pub/"* ]]; then issuer=public; else issuer=private; fi
    openssl x509 -in "$cert" -noout >/dev/null 2>&1 || { echo "cannot parse the certificate of $name" >&2; return 2; }
    sans=$(openssl x509 -in "$cert" -noout -ext subjectAltName 2>/dev/null | tr ',' '\n' | sed -nE 's/^[[:space:]]*DNS:(.*)$/\1/p')
    [[ -n $sans ]] || sans=$(openssl x509 -in "$cert" -noout -subject -nameopt multiline | sed -nE 's/^[[:space:]]*commonName[[:space:]]*=[[:space:]]*//p')
    base=$(sed -E 's/-[0-9]{4}$//' <<<"${name,,}")
    other=0
    while IFS= read -r s; do s=${s,,}; [[ $s == "$base" || $s == "www.$base" ]] || other=1; done <<<"$sans"
    end=$(openssl x509 -in "$cert" -noout -enddate | sed 's/^notAfter=//')
    end=$(date -d "$end" +%s) || { echo "cannot read the expiry of $name" >&2; return 2; }
    days=$(( (end - now) / 86400 ))
    out+="lineage $name issuer=$issuer auth=$auth other_site=$other days=$days"$'\n'
  done
  printf '%s' "$out"                                 # all or nothing: a failure above prints no partial list
}

# check <facts>: prints one REFUSED line per broken promise and exits 1 if there is any, 0 if none.
check() {
  [[ -r $1 ]] || { echo "cannot read $1" >&2; return 2; }
  [[ ${WARN_DAYS:-21} =~ ^[0-9]+$ ]] || { echo "WARN_DAYS is not a number of days" >&2; return 2; }
  awk -v arm="$ARM" -v warn="${WARN_DAYS:-21}" '
    function refuse(guard, msg) { if (arm != "no" guard) { printf "REFUSED %-7s %s\n", guard, msg; n++ } }
    function val(s,   i) { i = index(s, "="); return substr(s, i + 1) }
    BEGIN { n = 0 }
    /^[[:space:]]*(#|$)/ { next }
    $1 == "lineage" && NF == 6 && $3 ~ /^issuer=(public|private)$/ && $4 ~ /^auth=/ && $5 ~ /^other_site=[01]$/ && $6 ~ /^days=-?[0-9]+$/ {
      seen++
      if (val($3) == "public" && val($4) != "dns") refuse("dns", "public certificate " $2 " is issued by " val($4) ", not by DNS challenge")
      if (val($5) == "1") refuse("site", "certificate " $2 " carries a name of another site, or a wildcard")
      if (val($6) + 0 < warn) refuse("expiry", "certificate " $2 " expires in " val($6) " days")
      next }
    $1 == "name" && NF == 5 && $3 ~ /^zone=(public|private)$/ && $4 ~ /^resolves=(private|public)$/ && $5 ~ /^issuer=(public|private)$/ {
      if (val($3) != val($5)) refuse("issuer", $2 " is in a " val($3) " zone and carries a " val($5) " certificate")
      if (val($4) == "private") priv[$2] = 1
      next }
    $1 == "guard" && NF == 3 && $3 ~ /^refuses_public=[01]$/ { guarded[$2] = val($3); next }
    $1 == "token" && NF == 3 && $3 ~ /^scope=(dns|wide)$/ {
      if (val($3) != "dns") refuse("scope", "credential " $2 " that writes the challenge can do more than edit DNS records")
      next }
    { printf "malformed line %d: %s\n", NR, $0 > "/dev/stderr"; bad = 1 }
    END {
      for (h in priv) if (guarded[h] != "1")
        refuse("guard", h " resolves to a private address and its server does not refuse public callers (or nobody measured it)")
      if (!seen) { print "no lineage line: nothing was measured" > "/dev/stderr"; bad = 1 }
      if (bad) exit 2; exit n > 0 ? 1 : 0 }' "$1"
}

selftest() {
  command -v openssl >/dev/null || { echo "openssl is required for selftest" >&2; exit 2; }
  local d; d=$(mktemp -d "${TMPDIR:-/tmp}/drill-private-certs.XXXXXX") || exit 2
  trap 'rm -rf "$d"' EXIT
  # The collector, on a made-up certbot directory: one DNS-challenge lineage for a site and its www, one
  # HTTP-challenge lineage that also carries another site's name, and one from a private CA.
  mklineage() {   # <name> <authenticator> <server|-> <days> <names...>
    local n=$1 a=$2 s=$3 days=$4; shift 4
    mkdir -p "$d/le/live/$n" "$d/le/renewal"
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout "$d/le/live/$n/key.pem" \
      -out "$d/le/live/$n/cert.pem" -days "$days" -subj "/CN=$n" \
      -addext "subjectAltName=$(printf 'DNS:%s,' "$@" | sed 's/,$//')" 2>/dev/null || exit 2
    { echo "cert = $d/le/live/$n/cert.pem"; echo "[renewalparams]"; echo "authenticator = $a"
      [[ $s == - ]] || echo "server = $s"; } >"$d/le/renewal/$n.conf"
  }
  mklineage site.example-0001 dns-cloudflare - 90 Site.example www.site.example
  mklineage two.example nginx https://acme-v02.api.letsencrypt.org/directory 90 two.example other.example
  mklineage wiki.home.arpa webroot https://ca.home.arpa/acme/acme-web/directory 365 wiki.home.arpa
  local got want
  got=$(facts "$d/le" | sed -E 's/ days=[0-9]+$//') || { echo "facts could not run" >&2; exit 2; }
  want=$'lineage site.example-0001 issuer=public auth=dns other_site=0\nlineage two.example issuer=public auth=http other_site=1\nlineage wiki.home.arpa issuer=private auth=webroot other_site=0'
  if [[ $(sort <<<"$got") != "$(sort <<<"$want")" ]]; then echo "facts wrote the wrong lines: $got" >&2; exit 2; fi
  echo "ok    collector      reads the challenge, the issuer and another site's name from certbot's own files"
  cat >"$d/facts" <<'EOF'
# one estate's certificates, as served
lineage reports.example.org issuer=public auth=dns other_site=0 days=74
lineage wiki.home.arpa issuer=private auth=webroot other_site=0 days=300
name reports.example.org zone=public resolves=private issuer=public
name shop.example.org zone=public resolves=public issuer=public
name wiki.home.arpa zone=private resolves=private issuer=private
guard reports.example.org refuses_public=1
guard wiki.home.arpa refuses_public=1
token dns-challenge scope=dns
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
  run_case as-published -      ''
  run_case http-01      dns    's/^lineage reports.example.org issuer=public auth=dns/lineage reports.example.org issuer=public auth=http/'
  run_case shared       site   's/^lineage reports.example.org (.*) other_site=0/lineage reports.example.org \1 other_site=1/'
  run_case wrong-issuer issuer 's/^name shop.example.org zone=public resolves=public issuer=public$/name shop.example.org zone=public resolves=public issuer=private/'
  run_case unguarded    guard  's/^guard reports.example.org refuses_public=1$/guard reports.example.org refuses_public=0/'
  run_case unmeasured   guard  '/^guard reports.example.org /d'
  run_case expiring     expiry 's/^(lineage reports.example.org .*) days=74$/\1 days=9/'
  run_case wide-token   scope  's/^token dns-challenge scope=dns$/token dns-challenge scope=wide/'
  if [[ -z $ARM ]]; then
    (( fails == 0 )) && { echo "proved: every guard refuses its own case"; exit 0; }
    echo "NOT proved: $fails case(s) wrong"; exit 1
  fi
  local w others=0
  for w in "${wrong[@]}"; do [[ $w == "${ARM#no}" ]] || others=$((others + 1)); done
  if (( fails >= 1 && others == 0 )); then
    echo "arm $ARM: exactly its own case(s) came out wrong, so that guard is what catches them"; exit 0; fi
  echo "arm $ARM: ${fails} case(s) wrong (${wrong[*]:-none}); the drill cannot tell"; exit 1
}

case ${1:-} in
  facts)    [[ $# == 2 || $# == 3 ]] || { echo "usage: $0 facts <letsencrypt-dir> [public-ca-host]" >&2; exit 2; }; shift; facts "$@"; exit $? ;;
  check)    [[ $# == 2 ]] || { echo "usage: $0 check <facts>" >&2; exit 2; }; check "$2"; exit $? ;;
  selftest) selftest ;;
  *)        echo "usage: $0 facts <letsencrypt-dir> [public-ca-host] | check <facts> | selftest" >&2; exit 2 ;;
esac
