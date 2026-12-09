#!/usr/bin/env bash
# drill-few-readers.sh: records sealed for few readers keep their six promises. Every value in a sealed column is
# ciphertext; no private key sits in a schema file; each owner (a household) has a key of its own; a private key the
# service stores is locked by a passphrase the service never holds; an object store's sealing key is not kept on the
# object server; and every sealed bucket is proven sealed by a read without the key that the server refuses.
#
#   ./drill-few-readers.sh facts <store> <schema-dir>   # SQL schema files, as sealed and keyblock lines
#   ./drill-few-readers.sh check <facts>                # exit 0 when the facts keep every promise
#   ./drill-few-readers.sh selftest                     # the collector, then the check on an example: one passing, six broken
#   ARM=<noclear|noinrepo|noshared|noreadable|nobeside|nounproven> ./drill-few-readers.sh selftest
#
# facts reads every *.sql file in <schema-dir> (migrations, or a schema dump) and writes one sealed line per column
# whose name says it holds ciphertext (SEALED_RE, default ^(enc|.*_enc)$), from CREATE TABLE bodies and from ALTER
# TABLE ... ADD COLUMN, and one keyblock line per file that carries a private key. It reads no value and no key. The
# other lines come from the places that know them: one values line per sealed column, counted where the data is (how
# many values, and how many of them are ciphertext); one key line per owner's key pair, written where the pair is read
# (its fingerprint, and whether the stored private half is locked by a passphrase, absent, or in the clear); one
# backend line per object-store backend (whether it seals with a customer key, and every place that key is held); and
# one proof line per sealed backend, from the last read made without the key. One fact per line:
#   sealed <store> <table>.<column>
#   keyblock <file>
#   values <store> <table>.<column> total=<n> sealed=<n>
#   key <store> <owner> fpr=<hex> private=<locked|none|clear>
#   backend <env> <name> sse=<0|1> key_at=<place[,place...]>      (a place is a word; object-server is the one refused)
#   proof <env> <name> keyless=<refused|answered>
# Exit codes, the same in every neenv drill: 0 the run proved what it set out to; 1 it did not; 2 it could not run.
# With ARM, one guard is removed from the check, and selftest exits 0 only when exactly that guard's case came out
# wrong and every other case came out as it must. ARM is refused outside selftest.
set -u
set -o pipefail
ARM=${ARM:-}
case $ARM in ''|noclear|noinrepo|noshared|noreadable|nobeside|nounproven) ;; *) echo "unknown arm: $ARM" >&2; exit 2 ;; esac
[[ -n $ARM && ${1:-} != selftest ]] && { echo "ARM is for selftest only; a real check keeps every guard" >&2; exit 2; }
command -v awk >/dev/null || { echo "awk is required" >&2; exit 2; }

# facts <store> <schema-dir>: sealed lines for ciphertext columns, keyblock lines for files carrying a private key.
# Each file is read as statements split at ";" after "--" comments are removed. A column is read from a CREATE TABLE
# body (every item at the body's own depth, the first on the CREATE line included), from ALTER TABLE ... ADD [COLUMN]
# (several actions in one statement included) and from ALTER TABLE ... RENAME [COLUMN] <old> TO <new> (the new name).
# Not read: a ";" inside a quoted string or a function body, and block comments; such a file can hide a column.
facts() {
  local store=$1 dir=$2 f n=0
  [[ $store =~ ^[a-z][a-z0-9_-]*$ ]] || { echo "not a store name: $store" >&2; return 2; }
  [[ -d $dir && -r $dir ]] || { echo "cannot read $dir" >&2; return 2; }
  for f in "$dir"/*.sql; do
    [[ -e $f ]] || continue
    [[ ${f##*/} =~ ^[^[:space:]]+$ ]] || { echo "a schema file name with a space: ${f##*/}" >&2; return 2; }
    n=$((n + 1))
    if grep -Eq -- '-----BEGIN ([A-Z]+ )?PRIVATE KEY( BLOCK)?-----' "$f"; then echo "keyblock ${f##*/}"; fi
    sed 's/--.*$//' "$f" | awk -v store="$store" -v re="${SEALED_RE:-^(enc|.*_enc)\$}" '
      BEGIN { RS = ";"; KW = "^(constraint|primary|unique|foreign|check|exclude|like)$" }
      function bare(s) { gsub(/["`(),]/, "", s); sub(/^.*\./, "", s); return tolower(s) }
      function trim(s) { sub(/^ +/, "", s); sub(/ +$/, "", s); return s }
      function emit(t, c) { c = bare(c); if (c != "" && c !~ KW && c ~ re) print "sealed " store " " t "." c }
      # split s at commas outside parentheses into P[1..k]; returns k
      function parts(s,   i, ch, d, k, cur) { k = 0; d = 0; cur = ""
        for (i = 1; i <= length(s); i++) { ch = substr(s, i, 1)
          if (ch == "(") d++; else if (ch == ")") d--
          if (ch == "," && d == 0) { P[++k] = cur; cur = "" } else cur = cur ch }
        P[++k] = cur; return k }
      { s = $0; gsub(/[\r\n\t]/, " ", s); gsub(/ +/, " ", s); s = trim(s); u = toupper(s) }
      match(u, /(^| )CREATE( [A-Z]+)? TABLE (IF NOT EXISTS )?/) {
        rest = substr(s, RSTART + RLENGTH); o = index(rest, "(")
        if (!o) next
        t = bare(trim(substr(rest, 1, o - 1))); body = ""; d = 1
        for (i = o + 1; i <= length(rest); i++) { ch = substr(rest, i, 1)
          if (ch == "(") d++; else if (ch == ")") { d--; if (d == 0) break }
          body = body ch }
        k = parts(body)
        for (j = 1; j <= k; j++) { split(trim(P[j]), w, " "); emit(t, w[1]) }
        next }
      match(u, /(^| )ALTER TABLE (IF EXISTS )?(ONLY )?/) {
        rest = substr(s, RSTART + RLENGTH); split(rest, w, " "); t = bare(w[1])
        k = parts(substr(rest, length(w[1]) + 2))
        for (j = 1; j <= k; j++) { a = trim(P[j]); ua = toupper(a)
          if (ua ~ /^ADD /) { a = substr(a, 5); ua = substr(ua, 5)
            if (ua ~ /^COLUMN /) { a = substr(a, 8); ua = substr(ua, 8) }
            if (ua ~ /^IF NOT EXISTS /) a = substr(a, 15)
            split(a, w, " "); emit(t, w[1]) }
          else if (ua ~ /^RENAME / && ua !~ /^RENAME TO /) {
            n2 = split(a, w, " "); for (m = 2; m < n2; m++) if (toupper(w[m]) == "TO") emit(t, w[m + 1]) } } }' || return 2
  done
  (( n > 0 )) || { echo "no .sql file in $dir" >&2; return 2; }
}

# check <facts>: prints one REFUSED line per broken promise and exits 1 if there is any, 0 if none.
check() {
  [[ -r $1 ]] || { echo "cannot read $1" >&2; return 2; }
  awk -v arm="$ARM" '
    function refuse(guard, msg) { if (arm != "no" guard) { printf "REFUSED %-10s %s\n", guard, msg; n++ } }
    function val(s,   i) { i = index(s, "="); return substr(s, i + 1) }
    function malformed(why) { printf "malformed line %d%s: %s\n", NR, why, $0 > "/dev/stderr"; bad = 1 }
    BEGIN { n = 0 }
    { sub(/\r$/, "") }
    /^[[:space:]]*(#|$)/ { next }
    $1 == "sealed" && NF == 3 && $3 ~ /^[^.]+\.[^.]+$/ { SEALED[$2 " " $3] = 1; STORE[$2] = 1; things++; next }
    $1 == "keyblock" && NF == 2 { KB[++kb] = $2; next }
    $1 == "values" && NF == 5 && $4 ~ /^total=[0-9]+$/ && $5 ~ /^sealed=[0-9]+$/ {
      v = $2 " " $3
      if (v in TOT) { malformed(" (a second values line for " $3 ")"); next }
      if (val($5) + 0 > val($4) + 0) { malformed(" (more sealed than total)"); next }
      VL[v] = NR; TOT[v] = val($4) + 0; SEA[v] = val($5) + 0; next }
    $1 == "key" && NF == 5 && $4 ~ /^fpr=[0-9A-Fa-f]+$/ && $5 ~ /^private=(locked|none|clear)$/ {
      if (length(val($4)) != 40) { malformed(" (a fingerprint is 40 hex digits)"); next }
      if (($2, $3) in OWN) { malformed(" (a second key line for " $3 ")"); next }
      OWN[$2, $3] = 1; HASKEY[$2] = 1; K[++nk] = $2 SUBSEP $3 SUBSEP toupper(val($4)) SUBSEP val($5); next }
    $1 == "backend" && NF == 5 && $4 ~ /^sse=[01]$/ && $5 ~ /^key_at=[^,=]+(,[^,=]+)*$/ {
      b = $2 " " $3
      if (b in BACK) { malformed(" (a second backend line for " $3 ")"); next }
      if (val($4) == "1" && ("," val($5) ",") ~ /,none,/) { malformed(" (a sealed backend with no key place)"); next }
      if (val($4) == "0" && val($5) != "none") { malformed(" (an unsealed backend holds no key: key_at=none)"); next }
      BACK[b] = val($4) + 0; AT[b] = val($5); things++; next }
    $1 == "proof" && NF == 4 && $4 ~ /^keyless=(refused|answered)$/ {
      if (($2 " " $3) in P) { malformed(" (a second proof line)"); next }
      P[$2 " " $3] = val($4); PL[$2 " " $3] = NR; next }
    { malformed("") }
    END {
      if (!things) { print "no sealed or backend line: nothing was read" > "/dev/stderr"; bad = 1 }
      for (s in STORE) if (!(s in HASKEY)) { print "store " s " has sealed columns but no key line: no key was measured" > "/dev/stderr"; bad = 1 }
      for (c in SEALED) if (!(c in TOT)) { print "sealed column " c " has no values line: its values were not counted" > "/dev/stderr"; bad = 1 }
      for (v in VL) if (!(v in SEALED)) { print "line " VL[v] ": values for " v ", which no sealed line names" > "/dev/stderr"; bad = 1 }
      for (b in P) if (!(b in BACK)) { print "line " PL[b] ": a proof for " b ", which no backend line names" > "/dev/stderr"; bad = 1 }
      if (bad) exit 2
      for (i = 1; i <= kb; i++) refuse("inrepo", KB[i] " carries a private key: a schema file is copied everywhere and kept for ever")
      for (v in VL) if (SEA[v] < TOT[v]) { split(v, a, " ")
        refuse("clear", a[2] " in " a[1] " holds " TOT[v] - SEA[v] " of " TOT[v] " values that are not ciphertext") }
      for (i = 1; i <= nk; i++) { split(K[i], a, SUBSEP)
        if ((a[3], a[1]) in FPR) refuse("shared", a[2] " and " FPR[a[3], a[1]] " in " a[1] " hold the same key: either can read the other\x27s records")
        else FPR[a[3], a[1]] = a[2]
        if (a[4] == "clear") refuse("readable", "the private key of " a[2] " in " a[1] " is stored without a passphrase: the service that writes can read back") }
      for (b in BACK) { if (!BACK[b]) continue
        split(b, a, " ")
        if (("," AT[b] ",") ~ /,object-server,/) refuse("beside", a[2] " in " a[1] " keeps its sealing key on the object server: a copy of that machine reads every object")
        if (!(b in P)) refuse("unproven", a[2] " in " a[1] " seals with a customer key, but no read without the key was measured")
        else if (P[b] != "refused") refuse("unproven", a[2] " in " a[1] " answered a read without the key: an object is stored in the clear") }
      exit n > 0 ? 1 : 0 }' "$1"
}

selftest() {
  local d; d=$(mktemp -d "${TMPDIR:-/tmp}/drill-few-readers.XXXXXX") || exit 2
  trap 'rm -rf "$d"' EXIT
  # The collector, on two made-up migrations written in every form it reads: a column on the CREATE line, a table
  # closed mid-line after a nested parenthesis, ADD with and without COLUMN, an ALTER split over lines, two actions in
  # one statement, a RENAME to a sealed name; clear columns and constraints left out; a key pasted into a file found.
  mkdir "$d/schema"
  cat >"$d/schema/0001_store.sql" <<'EOF'
CREATE TABLE IF NOT EXISTS document_field (id SERIAL PRIMARY KEY, enc TEXT NOT NULL,
    label     TEXT CHECK (length(label) > 0),   -- clear: what the box is called
    CONSTRAINT one_label UNIQUE (id, label));
CREATE TABLE statement (
    id        SERIAL,
    pdf_enc   TEXT NOT NULL,
    PRIMARY KEY (id)
);
EOF
  cat >"$d/schema/0002_notes.sql" <<'EOF'
ALTER TABLE document ADD COLUMN IF NOT EXISTS page_accounting TEXT, ADD COLUMN IF NOT EXISTS notes_enc TEXT;
ALTER TABLE document
    ADD calc_enc TEXT;
ALTER TABLE entry RENAME COLUMN amount TO amount_enc;
-- a key pasted by mistake:
-- -----BEGIN PGP PRIVATE KEY BLOCK-----
EOF
  local got want
  got=$(facts app1 "$d/schema") || { echo "facts could not run" >&2; exit 2; }
  want=$'sealed app1 document_field.enc\nsealed app1 statement.pdf_enc\nkeyblock 0002_notes.sql\nsealed app1 document.notes_enc\nsealed app1 document.calc_enc\nsealed app1 entry.amount_enc'
  if [[ $got != "$want" ]]; then echo "NOT proved: facts wrote the wrong lines: $got"; exit 1; fi
  got=$(SEALED_RE='.*' facts app1 "$d/schema" | grep -v '^keyblock' | LC_ALL=C sort | tr '\n' ' ') || { echo "facts could not run" >&2; exit 2; }
  want='sealed app1 document.calc_enc sealed app1 document.notes_enc sealed app1 document.page_accounting sealed app1 document_field.enc sealed app1 document_field.id sealed app1 document_field.label sealed app1 entry.amount_enc sealed app1 statement.id sealed app1 statement.pdf_enc '
  if [[ $got != "$want" ]]; then echo "NOT proved: with every name sealed, facts read a constraint or missed a column: $got"; exit 1; fi
  echo "ok    collector        reads sealed columns in every form and keys in files, and leaves clear columns and constraints"
  cat >"$d/facts" <<'EOF'
# one application with two households, one object store backend in production and a plain one in development
sealed app1 document_field.enc
sealed app1 statement.pdf_enc
values app1 document_field.enc total=120 sealed=120
values app1 statement.pdf_enc total=8 sealed=8
key app1 h1 fpr=AAAA1111BBBB2222CCCC3333DDDD4444EEEE5555 private=locked
key app1 h2 fpr=FFFF6666AAAA7777BBBB8888CCCC9999DDDD0000 private=none
backend production default sse=1 key_at=password-manager,secret-store,service,verifier
backend dev default sse=0 key_at=none
proof production default keyless=refused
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
  run_case as-published     -         ''
  run_case value-in-clear   clear     's/^values app1 statement.pdf_enc total=8 sealed=8$/values app1 statement.pdf_enc total=8 sealed=7/'
  run_case key-in-schema    inrepo    '$a keyblock 0003_household.sql'
  run_case one-key-two      shared    's/^key app1 h2 fpr=[0-9A-F]+/key app1 h2 fpr=aaaa1111bbbb2222cccc3333dddd4444eeee5555/'
  run_case unlocked-key     readable  's/^(key app1 h1 fpr=[0-9A-F]+) private=locked$/\1 private=clear/'
  run_case key-beside-data  beside    's/key_at=password-manager,secret-store,service,verifier$/key_at=password-manager,object-server/'
  run_case never-proven     unproven  '/^proof production default/d'
  if [[ -z $ARM ]]; then
    (( fails == 0 )) && { echo "proved: every guard refuses its own case"; exit 0; }
    echo "NOT proved: $fails case(s) wrong"; exit 1
  fi
  if (( fails == 1 )) && [[ ${wrong[0]} == "${ARM#no}" ]]; then
    echo "arm $ARM: exactly its own case came out wrong, so that guard is what catches it"; exit 0; fi
  echo "arm $ARM: ${fails} case(s) wrong (${wrong[*]:-none}); the drill cannot tell"; exit 1
}

case ${1:-} in
  facts)    [[ $# == 3 ]] || { echo "usage: $0 facts <store> <schema-dir>" >&2; exit 2; }; facts "$2" "$3"; exit $? ;;
  check)    [[ $# == 2 ]] || { echo "usage: $0 check <facts>" >&2; exit 2; }; check "$2"; exit $? ;;
  selftest) selftest ;;
  *)        echo "usage: $0 facts <store> <schema-dir> | check <facts> | selftest" >&2; exit 2 ;;
esac
