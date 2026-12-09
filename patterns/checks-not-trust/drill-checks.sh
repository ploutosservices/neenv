#!/usr/bin/env bash
# drill-checks.sh: work is judged where it lands, not trusted because of who did it. Six promises: every commit
# names what it is for; a commit that changes code names the build or the fix it belongs to; no added line assigns
# a credential; no commit quietly empties a host's or group's variables file; every derived file matches what its
# source renders; and nobody ticks their own work.
#
#   ./drill-checks.sh facts <repo> <rev-list args...>   # the commits as fact lines (e.g. main --since=30.days)
#   ./drill-checks.sh check <facts>       # exit 0 when the facts keep every promise
#   ./drill-checks.sh selftest            # the check on an example: one passing case, six broken
#   ARM=<noref|nobuild|nosecret|nowipe|nomatch|notick> ./drill-checks.sh selftest
#
# facts writes the commit, secret and vars lines from git. The match and tick lines come from the other two
# places that judge: append one match line per derived file your CI compares, and one tick line per finished ask
# from your ticket system. One fact per line (# starts a comment):
#   commit <sha> ref=<0|1> build=<0|1> code=<0|1> removes=<path,...|->
#   secret <sha> <file>:<line> key=<name> len=<n>      (a credential-shaped added line; the value is never kept)
#   vars <sha> <path> before=<keys> after=<keys> lost_load_bearing=<0|1>
#   match <derived-file> same=<0|1>
#   tick <ask> builder=<name> checker=<name|->
# Tunable through the environment: DOC_RE (paths that are documents, not code), VARS_RE (the variables files),
# LOAD_BEARING (top-level keys a converge renders a host from).
# Exit codes, the same in every neenv drill: 0 the run proved what it set out to; 1 it did not; 2 it could not run.
# With ARM, one guard is removed from the check, and selftest exits 0 only when exactly that guard's case came out
# wrong and every other case came out as it must.
set -u
set -o pipefail
ARM=${ARM:-}
case $ARM in ''|noref|nobuild|nosecret|nowipe|nomatch|notick) ;; *) echo "unknown arm: $ARM" >&2; exit 2 ;; esac
command -v awk >/dev/null || { echo "awk is required" >&2; exit 2; }

# facts <repo> <rev-list args...>: every commit in the range, judged by the rules a push door applies.
facts() {
  command -v python3 >/dev/null || { echo "python3 is required for facts" >&2; return 2; }
  command -v git >/dev/null || { echo "git is required for facts" >&2; return 2; }
  python3 -I - "$@" <<'EOF'
import os, re, subprocess, sys
repo, revs = sys.argv[1], sys.argv[2:]
REF = re.compile(r'#[0-9]+(\.[0-9]+)?|\b(ticket|record|thing|idea|session|fix):[A-Za-z0-9][A-Za-z0-9._/-]*')
BUILD = re.compile(r'#[0-9]+(\.[0-9]+)?|\b(ticket|fix):[A-Za-z0-9][A-Za-z0-9._/-]*')
DOC = re.compile(os.environ.get("DOC_RE", r'\.md$|(^|/)(docs|handoff)/'))
VARS = re.compile(os.environ.get("VARS_RE", r'(^|/)(host_vars|group_vars)/[^/]+\.ya?ml$'))
LOAD = re.compile("^(" + os.environ.get("LOAD_BEARING", "services|certs|db_hosts") + ")$")
KEYWORDS = {"passwd", "password", "passphrase", "secret", "token", "credential", "credentials", "apikey",
            "accesskey", "privatekey", "pwd"}

def git(*a):
    r = subprocess.run(["git", "-C", repo, *a], capture_output=True, text=True)
    if r.returncode:
        sys.exit(f"git {' '.join(a)}: {r.stderr.strip()}")
    return r.stdout

def credential(line):
    """The key's name and the value's length when an added line assigns a secret-shaped literal, else None."""
    if re.search(r'pragma[^A-Za-z]*allowlist\s+secret', line):
        return None                                   # the reviewed exception, greppable estate-wide
    if re.search(r'-----BEGIN [A-Z ]*PRIVATE KEY-----', line):
        return ("PEM_private_key", 0)
    m = re.search(r'[a-zA-Z][a-zA-Z0-9+.-]*://[^/:@\s]+:([^/@\s]+)@', line)
    if m:
        v = m.group(1)
        return None if re.fullmatch(r'\$\{\w+\}|\{\{ ?[\w.]+ ?\}\}', v) else ("URL_password", len(v))
    m = re.search(r'([A-Za-z_][A-Za-z0-9_.\-]*)\s*[:=]', line)
    if not m:
        return None
    key = m.group(1).lower()
    if not (set(re.split(r'[_.\-]', key)) & KEYWORDS or re.fullmatch(r'(api|access|private|secret|auth)[_.\-]?key', key)):
        return None
    if re.search(r'\.(py|sh|js|ts|md|json|ya?ml|toml|ini|conf|sql|txt|html)$', key):
        return None                                   # a file name that happens to contain the word
    v = line[m.end():].strip().strip(";,").strip("\"'")
    placeholder = (len(v) < 8 or re.match(r'\$\{|\{\{|\$[A-Za-z_(]|`|<|!vault', v) or v.endswith(">")
                   or "ANSIBLE_VAULT" in v or re.search(r'CHANGEME|REPLACE_?ME|YOUR_|EXAMPLE|PLACEHOLDER|REDACTED|DUMMY', v.upper())
                   or re.fullmatch(r'X+|\*+|\.+|true|false|null|none|yes|no', v, re.I)
                   or re.match(r'(await\s+|new\s+)?[A-Za-z_$][\w$.]*\(', v) or re.search(r'\s\S+\s\S+\s', v)
                   or re.fullmatch(r'[a-z]+(\s+[a-z]+)+', v) or v.startswith("vault:"))   # prose, or a reference
    return None if placeholder else (m.group(1), len(v))

def top_keys(sha, path):
    r = subprocess.run(["git", "-C", repo, "show", f"{sha}:{path}"], capture_output=True, text=True)
    return set(re.findall(r'^([A-Za-z_][A-Za-z0-9_]*):', r.stdout, re.M)) if r.returncode == 0 else set()

for sha in git("rev-list", "--no-merges", *revs).split():
    msg = git("log", "-1", "--format=%B", sha)
    paths = [p for p in git("diff-tree", "--no-commit-id", "--name-only", "-r", "--root", sha).splitlines() if p]
    code = int(any(not DOC.search(p) for p in paths))
    removes = ",".join(re.findall(r'^removes:\s*(\S+)', msg, re.M)) or "-"
    print(f"commit {sha[:12]} ref={int(bool(REF.search(msg)))} build={int(bool(BUILD.search(msg)))} "
          f"code={code} removes={removes}")
    f, ln = "?", 0
    for d in git("show", "--no-color", "--unified=0", "--diff-filter=AM", "--format=", sha).splitlines():
        if d.startswith("+++ b/"):
            f = d[6:].replace(" ", "_")
        elif d.startswith("@@"):
            ln = int(re.search(r'\+(\d+)', d).group(1))
        elif d.startswith("+"):
            hit = credential(d[1:])
            if hit:
                print(f"secret {sha[:12]} {f}:{ln} key={hit[0]} len={hit[1]}")
            ln += 1
    parent = subprocess.run(["git", "-C", repo, "rev-parse", "-q", "--verify", sha + "^"], capture_output=True, text=True)
    if parent.returncode:
        continue                                      # a root commit removes nothing
    for p in git("diff-tree", "--no-commit-id", "--name-only", "-r", "--diff-filter=M", sha).splitlines():
        if VARS.search(p):
            old, new = top_keys(parent.stdout.strip(), p), top_keys(sha, p)
            lost = int(any(LOAD.match(k) for k in old - new))
            print(f"vars {sha[:12]} {p} before={len(old)} after={len(new & old)} lost_load_bearing={lost}")
EOF
}

# check <facts>: prints one REFUSED line per broken promise and exits 1 if there is any, 0 if none.
check() {
  [[ -r $1 ]] || { echo "cannot read $1" >&2; return 2; }
  awk -v arm="$ARM" '
    function refuse(guard, msg) { if (arm != "no" guard) { printf "REFUSED %-7s %s\n", guard, msg; n++ } }
    function val(s,   i) { i = index(s, "="); return substr(s, i + 1) }
    BEGIN { n = 0 }
    /^[[:space:]]*(#|$)/ { next }
    $1 == "commit" && NF == 6 {
      removes[$2] = "," val($6) ","
      if (val($3) != "1") refuse("ref", "commit " $2 " names nothing it is for")
      else if (val($5) == "1" && val($4) != "1") refuse("build", "commit " $2 " changes code and names no build or fix")
      next }
    $1 == "secret" && NF == 5 { refuse("secret", "commit " $2 " adds a credential at " $3 " (" $4 ", " $5 ")"); next }
    $1 == "vars" && NF == 6 {
      b = val($4) + 0; a = val($5) + 0
      if ((val($6) == "1" || (b >= 4 && (b - a) * 2 > b)) && index(removes[$2], "," $3 ",") == 0)
        refuse("wipe", "commit " $2 " empties " $3 " (" b " keys, " a " kept) and does not say removes: " $3)
      next }
    $1 == "match" && NF == 3 { if (val($3) != "1") refuse("match", $2 " does not match what its source renders"); next }
    $1 == "tick" && NF == 4 {
      if (val($4) == "-" || val($4) == val($3)) refuse("tick", "ask " $2 " was ticked by its own builder, not its consumer")
      next }
    { printf "malformed line %d: %s\n", NR, $0 > "/dev/stderr"; bad = 1 }
    END { if (bad) exit 2; exit n > 0 ? 1 : 0 }' "$1"
}

selftest() {
  local d; d=$(mktemp -d "${TMPDIR:-/tmp}/drill-checks.XXXXXX") || exit 2
  trap 'rm -rf "$d"' EXIT
  cat >"$d/facts" <<'EOF'
# a day's work, as it lands
commit a1b2c3d4e5f6 ref=1 build=1 code=1 removes=-
commit b2c3d4e5f6a1 ref=1 build=0 code=0 removes=-
commit c3d4e5f6a1b2 ref=1 build=1 code=1 removes=host_vars/old.yml
vars a1b2c3d4e5f6 host_vars/web1.yml before=9 after=9 lost_load_bearing=0
vars c3d4e5f6a1b2 host_vars/old.yml before=9 after=1 lost_load_bearing=1
match public-names.yaml same=1
tick ticket:41 builder=ops checker=web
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
  run_case as-published -      ''
  run_case no-reason    ref    's/^commit b2c3d4e5f6a1 ref=1/commit b2c3d4e5f6a1 ref=0/'
  run_case no-design    build  's/^commit a1b2c3d4e5f6 ref=1 build=1/commit a1b2c3d4e5f6 ref=1 build=0/'
  run_case leaked       secret '$a secret a1b2c3d4e5f6 app/settings.py:12 key=DB_PASSWORD len=24'
  run_case wiped        wipe   's/^vars a1b2c3d4e5f6 host_vars\/web1.yml before=9 after=9 lost_load_bearing=0$/vars a1b2c3d4e5f6 host_vars\/web1.yml before=9 after=2 lost_load_bearing=1/'
  run_case drifted      match  's/^match public-names.yaml same=1$/match public-names.yaml same=0/'
  run_case self-ticked  tick   's/checker=web$/checker=ops/'
  if [[ -z $ARM ]]; then
    (( fails == 0 )) && { echo "proved: every guard refuses its own case"; exit 0; }
    echo "NOT proved: $fails case(s) wrong"; exit 1
  fi
  if (( fails == 1 )) && [[ ${wrong[0]} == "${ARM#no}" ]]; then
    echo "arm $ARM: exactly its own case came out wrong, so that guard is what catches it"; exit 0; fi
  echo "arm $ARM: ${fails} case(s) wrong (${wrong[*]:-none}); the drill cannot tell"; exit 1
}

case ${1:-} in
  facts)    [[ $# -ge 3 ]] || { echo "usage: $0 facts <repo> <rev-list args...>" >&2; exit 2; }; shift; facts "$@"; exit $? ;;
  check)    [[ $# == 2 ]] || { echo "usage: $0 check <facts>" >&2; exit 2; }; check "$2"; exit $? ;;
  selftest) selftest ;;
  *)        echo "usage: $0 facts <repo> <rev-list args...> | check <facts> | selftest" >&2; exit 2 ;;
esac
