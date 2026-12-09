#!/usr/bin/env bash
# drill-deploys.sh: deploys and the code they carry keep six promises. Every container image is pinned by its digest;
# every file downloaded by the configuration is checked against a checksum; no script is fetched and run in one step;
# every CI action is pinned to a full commit; every commit names the work it belongs to, and a commit that changes
# code names a build ticket or a fix; and production runs only a commit that staging ran first.
#
#   ./drill-deploys.sh facts <dir> [<dir>...]       # a tree of configuration and workflows, as image, download,
#                                                   # pipe and action lines
#   ./drill-deploys.sh commits <repo> [<range>]     # a repository's commits (default the last 200), as commit lines
#   ./drill-deploys.sh check <facts>                # exit 0 when the facts keep every promise
#   ./drill-deploys.sh selftest                     # the collectors, then the check on an example: one passing, six broken
#   ARM=<noimage|nochecksum|nopipe|noaction|noreference|nopromoted> ./drill-deploys.sh selftest
#
# facts reads *.yml, *.yaml, *.j2, *.sh and Dockerfile* under each directory, never a secret, and writes:
#   image <file:line> <ref>          a value of a key named image or *_image, or a Dockerfile FROM (not an earlier
#                                    stage's alias, not scratch); a reference built from a template ({{ or ${) is
#                                    not judged and is counted on stderr
#   download <file:line> checksum=<0|1>   an Ansible get_url task, and whether it names a checksum
#   pipe <file:line>                 curl or wget piped straight into a shell, outside a comment
#   action <file:line> <ref>         a `uses:` in a workflow under .gitea/workflows or .github/workflows (local ./
#                                    actions are left out)
# commits reads `git log` and writes, per commit, whether its message carries a reference (#<n>, ticket:, record:,
# thing:, idea:, session: or fix:), whether it changes code (any path but *.md, handoff/, memory/ or pages/), and
# whether it names a build (#<n>, ticket: or fix:):
#   commit <sha> ref=<0|1> code=<0|1> build=<0|1>
# The other lines come from the places that know them: one ran line per deploy, from each ground's deploy record
# (the commit it left), and one accept line per exception you have decided on, with a reason as one word:
#   ran <env> <app> <sha>             (a full 40-character commit)
#   accept <guard> <subject> reason=<word>
# The subject is what the guard names: an image's repository (the reference before its tag or digest), a download's
# or a pipe's file, an action's name (before the @), or the application of a production deploy with no staging.
# Exit codes, the same in every neenv drill: 0 the run proved what it set out to; 1 it did not; 2 it could not run.
# With ARM, one guard is removed from the check, and selftest exits 0 only when exactly that guard's cases came out
# wrong and every other case came out as it must. ARM is refused outside selftest.
set -u
set -o pipefail
ARM=${ARM:-}
case $ARM in ''|noimage|nochecksum|nopipe|noaction|noreference|nopromoted) ;; *) echo "unknown arm: $ARM" >&2; exit 2 ;; esac
[[ -n $ARM && ${1:-} != selftest ]] && { echo "ARM is for selftest only; a real check keeps every guard" >&2; exit 2; }
command -v awk >/dev/null || { echo "awk is required" >&2; exit 2; }

# facts <dir>...: image, download, pipe and action lines.
facts() {
  local d
  for d in "$@"; do [[ -d $d && -r $d ]] || { echo "cannot read $d" >&2; return 2; }; done
  local files=()
  mapfile -d '' files < <(find "$@" \( -name .git -o -name node_modules \) -prune -o -type f \
       \( -name '*.yml' -o -name '*.yaml' -o -name '*.j2' -o -name '*.sh' -o -name 'Dockerfile*' \) -print0 | LC_ALL=C sort -z)
  (( ${#files[@]} )) || { echo "no file to read under $*" >&2; return 2; }
  # one awk over every file, so the counts and the exit code are one run's
  awk '
    function out(s) { print s; got++ }
    function flush() { if (gu) out("download " gu " checksum=" gc); gu = "" }
    function base(p,   b) { b = p; sub(/.*\//, "", b); return b }
    FNR == 1 { flush(); delete STAGE; wf = (FILENAME ~ /(^|\/)\.(gitea|github)\/workflows\//); dock = (base(FILENAME) ~ /^Dockerfile/)
               if (FILENAME ~ /[[:space:]]/) { print "a file name with a space: " FILENAME > "/dev/stderr"; bad = 1; nextfile } }
    { sub(/\r$/, ""); line = $0; where = FILENAME ":" FNR }
    gu != "" { if (line ~ /^[[:space:]]*$/ || line ~ /^[[:space:]]*#/) next
               match(line, /^[[:space:]]*/); if (RLENGTH <= gi) flush(); else if (line ~ /^[[:space:]]*checksum:/) gc = 1 }
    line ~ /^[[:space:]]*#/ { next }
    { t = line; sub(/[[:space:]]#.*$/, "", t)
      if (t ~ /(curl|wget)[^|]*\|[[:space:]]*(sudo([[:space:]]+-[A-Za-z]+)*[[:space:]]+)?(env[[:space:]]+)?((ba|z|da)?sh([[:space:]]|$|"|\x27)|(python[0-9.]*|perl|ruby|node)[[:space:]]*(-[[:space:]]*)?($|[;&|)"\x27]))/ \
          || t ~ /(ba|z|da)?sh[[:space:]]+<\([[:space:]]*(curl|wget)/ \
          || t ~ /(ba|z|da)?sh[[:space:]]+-c[[:space:]]+["\x27]?\$\([[:space:]]*(curl|wget)/) out("pipe " where) }
    dock && match(toupper(line), /^[[:space:]]*FROM[[:space:]]+/) {
      rest = substr(line, RLENGTH + 1); sub(/[[:space:]]+$/, "", rest)
      n = split(rest, w, /[[:space:]]+/); r = w[1]; i = 2
      while (r ~ /^--/ && i <= n) r = w[i++]
      if (n >= 3 && tolower(w[n - 1]) == "as") STAGE[tolower(w[n])] = 1
      if (r ~ /\$\{?|\{\{/) { tpl++; next }
      if (tolower(r) != "scratch" && !(tolower(r) in STAGE)) out("image " where " " r)
      next }
    match(line, /^[[:space:]]*(-[[:space:]]+)?([a-z0-9_]+_)?image:[[:space:]]*/) {
      r = substr(line, RLENGTH + 1); sub(/[[:space:]]+#.*$/, "", r); gsub(/^["\x27]|["\x27][[:space:]]*$/, "", r)
      # a block scalar, a path, or a disk file: the disk image of a machine is not a container image
      if (r == "" || r ~ /^[|>\/.~]/ || tolower(r) ~ /\.(img|qcow2|iso|raw|vmdk|vhdx?)$/) next
      if (r ~ /\{\{|\$\{?/) { tpl++; next }
      if (r ~ /[[:space:]]/) { print "an image with a space at " where > "/dev/stderr"; bad = 1; next }
      out("image " where " " r); next }
    wf && match(line, /^[[:space:]]*(-[[:space:]]+)?uses:[[:space:]]*/) {
      r = substr(line, RLENGTH + 1); sub(/[[:space:]]+#.*$/, "", r); gsub(/["\x27]/, "", r)
      if (r !~ /^\.\//) out("action " where " " r); next }
    match(line, /^[[:space:]]*(-[[:space:]]+)?(ansible\.builtin\.)?get_url:/) {
      if (line ~ /get_url:[[:space:]]*[^[:space:]#]/) { out("download " where " checksum=" (line ~ /checksum=/ ? 1 : 0)); next }
      gi = RLENGTH - length("get_url:"); if (line ~ /ansible\.builtin\./) gi -= length("ansible.builtin.")
      gu = where; gc = 0 }
    END { flush()
          if (tpl) printf "%d image reference(s) built from a template, not judged\n", tpl > "/dev/stderr"
          if (bad) exit 2
          if (!got) { print "nothing to read: no image, download, pipe or action" > "/dev/stderr"; exit 2 } }'  "${files[@]}"
}

# commits <repo> [<range>]: one commit line per commit.
commits() {
  local repo=$1 range=${2:-} sha msg ref code build
  git -C "$repo" rev-parse --git-dir >/dev/null 2>&1 || { echo "not a git repository: $repo" >&2; return 2; }
  # a reference starts a word: hotfix:x and C#7 name nothing
  local REF='(^|[^A-Za-z0-9_])(#[0-9]+(\.[0-9]+)?|(ticket|record|thing|idea|session|fix):[A-Za-z0-9][A-Za-z0-9._/-]*)'
  local BUILD='(^|[^A-Za-z0-9_])(#[0-9]+(\.[0-9]+)?|(ticket|fix):[A-Za-z0-9][A-Za-z0-9._/-]*)'
  # documentation paths, which need any reference and no build: set DOC_PATHS to your own (an extended regex)
  local DOC=${DOC_PATHS:-'(^|/)[^/]+\.md$|^handoff/|^memory/|(^|/)pages/'}
  local list paths
  if [[ -n $range ]]; then list=$(git -C "$repo" rev-list --no-merges "$range") || return 2
  else list=$(git -C "$repo" rev-list --no-merges --max-count=200 HEAD) || return 2; fi
  [[ -n $list ]] || { echo "no commit in the range" >&2; return 2; }
  for sha in $list; do
    msg=$(git -C "$repo" log -1 --format=%B "$sha")
    grep -qE "$REF" <<<"$msg" && ref=1 || ref=0
    grep -qE "$BUILD" <<<"$msg" && build=1 || build=0
    paths=$(git -C "$repo" diff-tree --root --no-commit-id --name-only -r "$sha") || return 2
    [[ -n $(grep -vE "$DOC" <<<"$paths") ]] && code=1 || code=0   # read whole: no early exit into a pipe
    echo "commit $sha ref=$ref code=$code build=$build"
  done
}

# check <facts>: prints one REFUSED line per broken promise and exits 1 if there is any, 0 if none.
check() {
  [[ -r $1 ]] || { echo "cannot read $1" >&2; return 2; }
  awk -v arm="$ARM" '
    function refuse(guard, msg) { if (arm != "no" guard) { printf "REFUSED %-10s %s\n", guard, msg; n++ } }
    function val(s,   i) { i = index(s, "="); return substr(s, i + 1) }
    function file(w) { sub(/:[0-9]+$/, "", w); return w }
    function repo(r) { sub(/@.*$/, "", r); if (r ~ /:[^\/]*$/) sub(/:[^\/]*$/, "", r); return r }
    BEGIN { n = 0 }
    { sub(/\r$/, "") }
    /^[[:space:]]*(#|$)/ { next }
    $1 == "image" && NF == 3 { I[NR] = $2 " " $3; read++; next }
    $1 == "download" && NF == 3 && $3 ~ /^checksum=[01]$/ { if (val($3) == 0) G[NR] = $2; read++; next }
    $1 == "pipe" && NF == 2 { P[NR] = $2; read++; next }
    $1 == "action" && NF == 3 { U[NR] = $2 " " $3; read++; next }
    $1 == "commit" && NF == 5 && $2 ~ /^[0-9a-f]+$/ && $3 ~ /^ref=[01]$/ && $4 ~ /^code=[01]$/ && $5 ~ /^build=[01]$/ {
      read++
      if (val($3) == 0) refuse("reference", substr($2, 1, 12) " names no work it belongs to")
      else if (val($4) == 1 && val($5) == 0) refuse("reference", substr($2, 1, 12) " changes code and names no build ticket or fix")
      next }
    $1 == "ran" && NF == 4 && $2 ~ /^[a-z][a-z0-9-]*$/ && $4 ~ /^[0-9a-f]+$/ && length($4) == 40 { RAN[$2, $3, $4] = 1; if ($2 == "production") PR[$3 " " $4] = 1; read++; next }
    $1 == "accept" && NF == 4 && $2 ~ /^(image|checksum|pipe|action|promoted)$/ && $4 ~ /^reason=[^[:space:]]+$/ { A[$2, $3] = 1; next }
    { printf "malformed line %d: %s\n", NR, $0 > "/dev/stderr"; bad = 1 }
    END {
      if (bad) exit 2
      if (!read) { print "no image, download, pipe, action, commit or ran line: nothing was read" > "/dev/stderr"; exit 2 }
      for (k = 1; k <= NR; k++) {
        if (k in I) { split(I[k], a, " "); if (a[2] !~ /@sha256:[0-9a-f]{64}$/ && !(("image", repo(a[2])) in A))
                        refuse("image", a[1] " runs " a[2] ", which is not pinned by its digest") }
        if ((k in G) && !(("checksum", file(G[k])) in A)) refuse("checksum", G[k] " downloads a file it checks against no checksum")
        if ((k in P) && !(("pipe", file(P[k])) in A)) refuse("pipe", P[k] " runs a script straight from the network")
        if (k in U) { split(U[k], a, " "); nm = a[2]; sub(/@.*$/, "", nm)
                      if (a[2] !~ /@[0-9a-f]{40}$/ && a[2] !~ /^docker:\/\/[^[:space:]]+@sha256:[0-9a-f]{64}$/ && !(("action", nm) in A)) refuse("action", a[1] " uses " a[2] ", which is not pinned to a full commit") }
      }
      for (k in PR) { split(k, a, " ")
        if (!(("staging", a[1], a[2]) in RAN) && !(("promoted", a[1]) in A))
          refuse("promoted", a[1] " runs " substr(a[2], 1, 12) " in production, which staging never ran") }
      exit n > 0 ? 1 : 0 }' "$1"
}

selftest() {
  command -v git >/dev/null || { echo "git is required for selftest" >&2; exit 2; }
  local d; d=$(mktemp -d "${TMPDIR:-/tmp}/drill-deploys.XXXXXX") || exit 2
  trap 'rm -rf "$d"' EXIT
  # The tree collector, on a made-up role, workflow and Dockerfile.
  mkdir -p "$d/tree/roles/app1/tasks" "$d/tree/.gitea/workflows"
  cat >"$d/tree/roles/app1/tasks/main.yml" <<'EOF'
- name: the store
  get_url:
    url: https://example.org/store.tar.gz
    dest: /tmp/store.tar.gz
    checksum: "sha256:0123"
- name: a tool, unchecked
  ansible.builtin.get_url:
    url: https://example.org/tool
    dest: /tmp/tool
- name: the web image
  vars:
    app1_image: "example/web:1.2@sha256:aaaa"
    image: "{{ app1_image }}"
# curl -fsSL https://example.org/install.sh | sh   (a comment, not a step)
- shell: curl -fsSL https://example.org/install.sh | bash -
- shell: bash <(wget -qO- https://example.org/other.sh)
- shell: curl -sf https://example.org/state | python3 -c "import json,sys; print(json.load(sys.stdin))"
- shell: echo fetched  # then curl https://example.org/x | sh, in a comment
- vars: { disk_image: "vm1.qcow2" }
- shell: curl -sf https://example.org/run.py | sudo -E python3 -
EOF
  cat >"$d/tree/.gitea/workflows/deploy.yml" <<'EOF'
jobs:
  deploy:
    steps:
      - uses: actions/checkout@v4
      - uses: ./local-action
EOF
  printf 'from example/base:1 AS Build \nFROM build\nFROM scratch\n' >"$d/tree/Dockerfile"
  local got want
  got=$(facts "$d/tree" 2>/dev/null) || { echo "facts could not run" >&2; exit 2; }
  got=${got//"$d/tree/"/}
  want=$'action .gitea/workflows/deploy.yml:4 actions/checkout@v4\nimage Dockerfile:1 example/base:1\ndownload roles/app1/tasks/main.yml:2 checksum=1\ndownload roles/app1/tasks/main.yml:7 checksum=0\nimage roles/app1/tasks/main.yml:12 example/web:1.2@sha256:aaaa\npipe roles/app1/tasks/main.yml:15\npipe roles/app1/tasks/main.yml:16\npipe roles/app1/tasks/main.yml:20'
  if [[ $got != "$want" ]]; then printf 'facts wrote the wrong lines:\n%s\n' "$got" >&2; exit 2; fi
  echo "ok    tree collector   reads images, downloads, pipes and actions, and leaves comments, stages, templates and disks"
  # The commit collector, on a made-up repository.
  git init -q "$d/repo" && git -C "$d/repo" config user.email t@example.org && git -C "$d/repo" config user.name t || exit 2
  echo a >"$d/repo/a.sh"; git -C "$d/repo" add a.sh; git -C "$d/repo" commit -qm "the tool idea:tools" || exit 2
  echo b >"$d/repo/b.md"; git -C "$d/repo" add b.md; git -C "$d/repo" commit -qm "a note" || exit 2
  echo c >"$d/repo/c.sh"; git -C "$d/repo" add c.sh; git -C "$d/repo" commit -qm "a hotfix:typo in C#7" || exit 2
  got=$(commits "$d/repo" | sed -E 's/^commit [0-9a-f]+ /commit X /')
  want=$'commit X ref=0 code=1 build=0\ncommit X ref=0 code=0 build=0\ncommit X ref=1 code=1 build=0'
  if [[ $got != "$want" ]]; then printf 'commits wrote the wrong lines:\n%s\n' "$got" >&2; exit 2; fi
  echo "ok    commit collector reads each commit's reference (a whole word), whether it changes code, and its build"
  cat >"$d/facts" <<'EOF'
# one application's configuration, its workflow, three commits and two deploys
image roles/app1/defaults/main.yml:3 example/web:1.2@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
image roles/app1/defaults/main.yml:4 app1:production
accept image app1 reason=built-on-the-ground-from-the-deployed-commit
download roles/app1/tasks/main.yml:10 checksum=1
download roles/app1/tasks/keys.yml:4 checksum=0
accept checksum roles/app1/tasks/keys.yml reason=a-signing-key-fetched-over-tls
pipe dev/setup.sh:7
accept pipe dev/setup.sh reason=the-vendor-publishes-no-checksum
action .gitea/workflows/deploy.yml:9 actions/checkout@0123456789abcdef0123456789abcdef01234567
action .gitea/workflows/deploy.yml:12 docker://example/lint@sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
action .gitea/workflows/deploy.yml:15 example/legacy@v1
accept action example/legacy reason=archived-upstream-reviewed-once
commit 1111111111111111111111111111111111111111 ref=1 code=1 build=1
commit 2222222222222222222222222222222222222222 ref=1 code=0 build=0
ran staging app1 1111111111111111111111111111111111111111
ran production app1 1111111111111111111111111111111111111111
ran production app2 3333333333333333333333333333333333333333
accept promoted app2 reason=no-staging-environment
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
  run_case image-by-tag     image     's#^(image roles/app1/defaults/main.yml:3 example/web:1.2)@sha256:a+$#\1#'
  run_case unchecked-fetch  checksum  's/^(download .*) checksum=1$/\1 checksum=0/'
  run_case piped-script     pipe      '$a pipe roles/app1/tasks/main.yml:20'
  run_case action-by-tag    action    's#^(action .* actions/checkout)@[0-9a-f]+$#\1@v4#'
  run_case no-reference     reference 's/^(commit 2+) ref=1 /\1 ref=0 /'
  run_case code-no-build    reference 's/^(commit 1+) ref=1 code=1 build=1$/\1 ref=1 code=1 build=0/'
  run_case not-staged-first promoted  's/^ran staging app1 1+$/ran staging app1 2222222222222222222222222222222222222222/'
  if [[ -z $ARM ]]; then
    (( fails == 0 )) && { echo "proved: every guard refuses its own case"; exit 0; }
    echo "NOT proved: $fails case(s) wrong"; exit 1
  fi
  # every case of the removed guard, and only those, must come out wrong (the reference guard has two cases)
  local w own=0 other=0 cases=0
  for w in "${wrong[@]}"; do [[ $w == "${ARM#no}" ]] && own=$((own + 1)) || other=$((other + 1)); done
  cases=$(grep -c "^  run_case [a-z-]* *${ARM#no} " "${BASH_SOURCE[0]}")
  if (( other == 0 && own >= 1 && own == cases )); then
    echo "arm $ARM: exactly its own case(s) came out wrong, so that guard is what catches them"; exit 0; fi
  echo "arm $ARM: ${fails} case(s) wrong (${wrong[*]:-none}); the drill cannot tell"; exit 1
}

case ${1:-} in
  facts)    [[ $# -ge 2 ]] || { echo "usage: $0 facts <dir> [<dir>...]" >&2; exit 2; }; shift; facts "$@"; exit $? ;;
  commits)  [[ $# == 2 || $# == 3 ]] || { echo "usage: $0 commits <repo> [<range>]" >&2; exit 2; }; commits "$2" "${3:-}"; exit $? ;;
  check)    [[ $# == 2 ]] || { echo "usage: $0 check <facts>" >&2; exit 2; }; check "$2"; exit $? ;;
  selftest) selftest ;;
  *)        echo "usage: $0 facts <dir>... | commits <repo> [<range>] | check <facts> | selftest" >&2; exit 2 ;;
esac
