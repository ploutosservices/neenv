# Deploys and supply chain: production changed only by a recorded push, and what it runs pinned and checked

## The problem

Production changes in two ways: someone changes it, or something it depends on changes under it. The first is
easy to let slip: a person who can sign in to a server can fix it by hand, and then nobody can say what production
runs or who changed it. The second is quieter: a container image named by a tag such as `:latest` or `:8.4`, a
download with no checksum, or an install script piped from a web site into a shell runs whatever its publisher
serves on the day of the deploy, which may not be what was tested the day before.

So the pattern is: **production changes only when a commit is pushed to its branch**, and the push is the record:
the code host accepts it only from a named account, only when every new commit names the work it belongs to, and a
carrier (a CI job or a scheduled job) then does the deploy in written steps, the same steps every time. **What a
deploy pulls from outside is fixed by content**: an image by its digest, a downloaded file by its checksum, a CI
action by a full commit. Keeping the operating system's own packages patched is a different job, in
[Patching](../patching/README.md); which branch feeds which environment is [Environments](../environments/README.md);
why a recorded check beats a remembered rule is [Checks, not trust](../checks-not-trust/README.md).

## What runs here

**One door for every change: the push.** Every repository lives on one self-hosted code host, and every agent and
person pushes as their own account ([Agent identity](../agent-identity/README.md)), so the push log names who changed
what. Hooks on the server judge each push before it lands, and a refusal stops the whole push:

- **Every commit names the work it belongs to**: a ticket (`#<n>`, or `#<n>.<m>` for one comment on it), or
  `ticket:`, `record:`, `thing:`, `idea:`, `session:` or `fix:` followed by a word. A commit that changes **code**
  (any path outside the documentation paths: Markdown files, session notes and web pages) must name a ticket number
  (`#<n>`), `ticket:` or `fix:`; a commit touching only documentation may use any of the references. Only commits new to the repository are judged, so
  moving existing work from one branch to another is never refused for history it did not add.
- **No credential-shaped value**: an assignment of a secret-looking literal, a private key block, or a URL with a
  password is refused, and the refusal names the file, the line and the key, never the value.
- **A push that silently empties one machine's or one group's variables file** in the configuration is refused:
  the next converge would otherwise render the defaults onto that machine and delete what it serves.

The hooks live in the configuration repository and are copied to every repository on the server by one install
script, which first checks that each hook parses: a hook with a syntax error once refused every push to every
repository, including the push that would have fixed it.

Measured in the configuration repository on the day this was written (2026-12-09): each of its last 200 commits
carries a reference, and each one that changes code names a ticket number, `ticket:` or `fix:`.

**Production changes when its branch moves.** Development work lands on `main`; a merge into `staging` or
`production` is what deploys there ([Environments](../environments/README.md), rule 3). Nobody deploys by signing in
to a server and copying files. Measured the same day: twelve repositories carry CI workflows (24 files), and each
deploy runs in one of two shapes:

1. **A runner on the environment's machine.** A CI runner installed on the environment's own machine, labelled with that
   environment, picks up the job a push to that branch starts and fetches and hard-resets its working copy to the
   branch tip. The largest application's carrier then installs dependencies from the lock file (`npm ci`, never
   `npm install`), runs the application's gates on a clean clone of that exact commit (types, tests, a check that no
   step names another environment's paths), builds, restarts and proves a listener, and keeps the previous build to
   put back if a later step fails; its production job carries a concurrency group that never cancels a running
   deploy.
2. **A shared runner that starts a scheduled job.** A runner with no access to production starts the deploy's job
   in the scheduler (Windmill) with a token that may run **that one job and nothing else**; before using it, the
   workflow proves each token is refused a different job. The job itself is a playbook in the configuration
   repository, run by the scheduler, whose log keeps every run. Six repositories deploy this way.

The carriers' own guards are written into them, not shared: the application deploy verb refuses a crossed
environment before its reset touches anything, the static sites' play refuses an empty source before a `--delete`
copy, and the carriers print the commit they left on the machine.

**What production runs is the commit, rebuilt.** The idea "build once and promote the same artefact" is
**declined** ([What comes next](../what-comes-next/README.md)): each environment builds from its own branch on its own machine, so production's build is a second
build of the code staging tested. One application holds the weaker promise by a check: its production deploy refuses
a commit unless staging's checks recorded a commit that is its ancestor, with only data files changed since. The
others rest on the merge alone. Signed builds and a bill of materials are declined ([What comes next](../what-comes-next/README.md)):
pinned inputs and a recorded push give most of the value here.

**What a deploy pulls from outside, measured in the configuration repository and every workflow the same day:**

| Input | Pinned or checked | Not |
|---|---|---|
| Container images (43 read; 29 more built from a template, not judged) | 31 by digest, `name:tag@sha256:...` | 12: seven are images built here from the deployed commit and named by a tag (`app1:production`); five are third-party images named by a tag alone (two PHP bases, the sign-in door twice, the scheduler's base) |
| Files downloaded by the configuration (21) | 9 against a `checksum:` | 12: eight are package-signing keys and repository lists fetched over TLS from their vendor, two are release binaries (the code host and its CI runner), two are our own brand files |
| Scripts piped into a shell | none wanted | 3: a vendor's package-repository setup script (twice) and one tool's installer, on the development machine |
| CI actions (13) | none to a full commit | 13 by a version tag (`actions/checkout@v4`) |

A digest is checked by the container runtime on every pull: a registry that serves different bytes under the same
name and digest is refused. A tag is a name the publisher can move. Upgrades are deliberate: the digest is changed in
the configuration, in a commit with a reference, and converged.

## The configuration, with example values

An image and a download, pinned:

```yaml
app1_image: "example/web:1.2.3@sha256:<64 hex digits>"   # the tag says which, the digest says exactly what
- name: The tool, at the version we tested
  get_url:
    url: https://example.org/tool/1.4.0/tool-linux-amd64
    dest: /usr/local/bin/tool
    checksum: "sha256:<64 hex digits>"                      # a changed file stops the run
    mode: "0755"
```

A production carrier of the first shape (keys simplified):

```yaml
on:
  push:
    branches: [production]
concurrency:
  group: deploy-production
  cancel-in-progress: false            # never cut a running deploy in half
jobs:
  deploy:
    runs-on: production                # the runner on production's own machine
    steps:
      - uses: actions/checkout@<40 hex digits>   # an action by commit, not by tag
      - run: npm ci                    # the lock file, exactly
      - run: npm run check-workflow-env   # no step names another environment
      - run: npm run typecheck && npm test
      - run: npm run build && ./restart-and-prove-listener.sh
      - run: git rev-parse HEAD        # the commit left on the machine
```

The push door's rule for commit messages, as the server reads it:

```
reference:  #<n> | #<n>.<m> | (ticket|record|thing|idea|session|fix):<word>
code needs: #<n> | #<n>.<m> | ticket:<word> | fix:<word>        documentation only: any reference
```

## The drill

[`drill-deploys.sh`](drill-deploys.sh) reads a tree of configuration and workflows, and a repository's commits, then
checks those lines with the ones you append from each environment's deploy record.

```
./drill-deploys.sh facts ./config ./app1/.gitea/workflows > facts.txt &&      # images, downloads, pipes, actions
./drill-deploys.sh commits ./app1 origin/main~200..origin/main >> facts.txt && # each commit's reference
echo "ran staging app1 <40-character commit>" >> facts.txt &&    # one line per deploy, the commit each machine reports
echo "ran production app1 <40-character commit>" >> facts.txt &&
echo "accept image app1 reason=built-here-from-the-deployed-commit" >> facts.txt &&   # an exception, decided
./drill-deploys.sh check facts.txt     # the real check: exit 0 when every promise holds
./drill-deploys.sh selftest            # both collectors, then the check against an example, passing and broken
```

A collector that fails (exit 2) may already have written some lines, so the commands are chained with `&&` and a
facts file from a failed run is thrown away, never checked.

The tree collector reads `*.yml`, `*.yaml`, `*.j2`, `*.sh` and `Dockerfile*`: the value of any key named `image` or
ending in `_image`, a Dockerfile's `FROM` (not an earlier build stage, not `scratch`), each Ansible `get_url` task
and whether it names a checksum, a fetched script run in the same step, and each `uses:` in a workflow. A value
of an `image` key that is a path or a disk file (`.img`, `.qcow2`, `.iso` and the like) is a machine's disk, not a
container, and is left out; any other value of such a key is read as a container image, so a key named `image`
that holds something else must be renamed or accepted. A fetched script is `curl` or `wget` piped into a shell,
into `sudo` or `env` and a shell, or into an interpreter reading its program from the pipe (`python3`, `python3 -`,
`perl`, `ruby`, `node`), and `bash <(curl ...)` and `sh -c "$(curl ...)"`; an interpreter given its program inline
(`python3 -c ...`) is reading data and is not judged, and neither is a script downloaded to a file and run in a
later step. Text after a ` #` on a line is treated as a comment. An image reference built from a template
(`{{ ... }}`, `${...}`) cannot be judged from the file and is counted on stderr, not written. The commit collector
applies the push door's rule to each commit in a range, reading a reference only where it starts a word (so
`hotfix:x` and `C#7` name nothing); set `DOC_PATHS` to your own documentation paths. An action pinned as
`docker://<image>@sha256:<digest>` counts as pinned. A `ran` line names a full 40-character commit. An
`accept` line names a guard and the subject it excuses: an image's repository, a download's or a pipe's file, an
action's name, or an application with no staging.

The check refuses, each on its own line:

1. **an image by tag**: a container image not pinned by `@sha256:` and no `accept` for its repository;
2. **an unchecked download**: a `get_url` with no checksum;
3. **a piped script**: a script fetched from the network and run in the same step;
4. **an action by tag**: a CI action not pinned to a full 40-character commit;
5. **a commit with no reference**: a commit naming no work, or changing code without a ticket number, `ticket:` or
   `fix:`;
6. **production ahead of staging**: a commit that runs in production and that staging never ran.

`selftest` first runs the tree collector on a made-up role, workflow and Dockerfile and checks the lines it writes
(it must read a lower-case `from`, a `bash <(wget ...)` and a `sudo -E python3 -`, and leave out a comment, a build
stage, `scratch`, a templated image, a disk image, `python3 -c` and a local action), and the commit collector on a
made-up repository of three commits (one naming `hotfix:` and `C#7`, which are not references); then it runs the
check, on hand-written facts that include an accepted download, pipe, action and production deploy and an action
pinned by image digest, once on the example, where it must pass, and once on a copy broken in seven ways (the
commit guard has two: no reference, and code with no ticket), where exactly that refusal must appear.
`ARM=<name>` removes one guard (`noimage`, `nochecksum`, `nopipe`, `noaction`, `noreference`, `nopromoted`) and the
selftest then reports exactly that guard's cases coming out wrong; `ARM` is refused outside the selftest. Exit 0 proved, 1
not, 2 could not run, which includes a malformed line, a file name with a space, and a facts file with nothing to
judge.

Run here on the configuration repository's playbooks, roles and scheduler image, every repository's workflows and the
configuration repository's last 200 commits, with no `accept` line: the check refuses the 12 images, 12 downloads, 3
piped scripts and 13 actions in the table above, and no commit. The `promoted` guard was not run: it needs each
environment's deploy record, which this page's measurement did not read. It asks for more than this practice holds: the
same commit in both environments, where the one application that checks this accepts data-only changes past the
commit staging passed.

## What is still open

- **Build once and promote is declined.** Production builds again from its branch; the only promotion held by a
  check is one application's, and it compares content, not an artefact.
- **CI actions are pinned by tag.** A tag on the action's repository can be moved to other code; pinning each to a
  commit is a small change not yet made.
- **Five third-party images and two release binaries are pinned by version, not content**, and three scripts are
  still piped into a shell; each is a refusal in the drill until it is pinned or accepted with a reason.
- **Package-signing keys are trusted on first fetch.** They come over TLS from the vendor, with no checksum; a key
  replaced at the vendor would be taken.
- **Images built here are named by a mutable tag.** They are rebuilt from the deployed commit, so the commit is the
  record; the image itself carries no digest anyone checks later.
- **Application dependencies are pinned by each lock file but not scanned.** Scanning them for known
  vulnerabilities is open in [Patching](../patching/README.md).
