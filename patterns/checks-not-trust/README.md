# Checks, not trust

## The problem

Most of this estate's changes are made by agents, and an agent does not remember yesterday. A rule it was told
last session is a rule it has never heard; a warning it was shown is gone when the session ends, and the next
session makes the same mistake with the same confidence. Review by a person does not scale to thousands of commits
a month, and a person reading a file finds what they were looking for, not the credential two lines below it. So
a rule that is only written down is kept for as long as somebody happens to remember it.

So the pattern is that work is judged where it lands, by a machine, on every change: the push refuses a commit
that names no reason, carries a credential or quietly empties a declaration; the build refuses a tree whose
derived files no longer match their sources; and a piece of work is done only when the one who consumes it says
so, never the one who built it. A rule that matters becomes a check, and the check, not the agent, is what is
trusted.

## What runs here

**The door: refusals at the push.** The git server runs a chain of pre-receive hooks on every repository, and a
push is refused if any of them exits non-zero. Each one judges only commits new to the repository (`git rev-list
<new> --not --all`), never commits that are only new to the branch, so moving accepted work from one branch to
another is never refused for something that was accepted when it first arrived. In order:

1. **Every commit names what it is for.** A ticket (`ticket:<id>`), a fix (`fix:<word>`), an idea, a session, a
   record. A commit that changes code, anything but documents, must name the build ticket it belongs to or declare
   itself a fix; a session or an idea is enough for a document, because nothing is built by writing one. Measured
   here: 2,358 commits in the last 30 days across 24 repositories, every one with a reference, 409 of them a
   `fix:`.
2. **No added line carries a credential.** What is refused is an assignment of a secret-shaped literal (a key whose
   name means password, token or secret, followed by a value that is not a placeholder), a private-key block, and a
   URL with a password in it; never the word in prose. The refusal names file, line, key and the value's length,
   and never the value, because a refusal that echoes the secret puts it in a terminal and a log. A line that is
   genuinely not a credential carries the marker `pragma: allowlist secret` on the same line, which stays in the
   diff and is greppable: `git grep 'allowlist secret'` is the list of every exception ever taken. Measured here:
   336 such lines across 16 repositories.
3. **No commit quietly empties a declaration.** A commit that removes a load-bearing key from a host's or group's
   variables file (the services it serves, its certificates, its database addresses), or more than half of a
   file's top-level keys, is refused unless its message says `removes: <path>`. This hook exists because a
   two-key rewrite of a 327-line host file passed a door that checked only a reference and a credential, and the
   next converge pruned that host's sites from disk. Measured here: 12 deliberate removals named that way in the
   configuration repository's history.
4. **Agent text keeps its standard.** The documents an agent writes for other agents are checked by the same
   text checker the agents run at home, read from the repository at its latest commit so nothing is installed or
   stale. Seven repositories are gated.
5. **The daily checks run at the push.** Two checks that used to run once a day (document review, and names that
   should be roles rather than machines) run on the commit before the push and on the pushed commit, and the push
   is refused only for a finding the old side did not have.

Two rules govern every hook. **Only a new finding refuses**: a fault already there, or one the clock made, is
printed and passes, so each change fixes what it touches and the count only falls. And **a hook fails open on its
own tooling error**, and says so: a missing interpreter or a crashed checker never blocks a legitimate push. That
second rule has a guard of its own, because a hook that does not parse refuses every push to every repository:
measured once, for the minute until it was fixed nobody could push anything, the fix included. The installer now
parses every hook before it copies any, and refuses the whole install on the first failure.

**After the push: told, never refused.** Two hooks run after a push has landed and never refuse one. One re-reads
every document that cites a line the push changed and, for each citing document now pointing at a moved or
changed line, opens a bug for that document's owner. The other sends the changed agent texts to a reader that
looks for contradictions between them, and posts what it finds where their authors read.

**The build: what does not match is refused.** Each repository's CI runs on every push. The configuration
repository's runs 59 checks, 35 of them drills that prove another check still refuses what it should. They are
mostly comparisons: a derived list against the rulings it is derived from (the public names against the owner's
public-or-private ruling per thing); a directory a service prints about itself against the code that dispatches
it; six templates against the one intention they share; the alert rules against the rule that every alert says
what to do first. The CI checks out the pushed commit and asserts that what it checked is the commit that was
pushed, so a green run means the check ran against that change, not merely that it ran. Unlike the door, a CI check
that cannot see its corpus exits 2, and that breaks the build: a check that cannot see must not report a pass.

**Done is the consumer's word.** A piece of work is finished when the one who consumes it has used it with its own
credential at the door it calls, and says so. The builder never ticks its own work. If the consumer's credential
cannot be presented, the work is recorded as unverifiable, naming who can verify it, and stays open. A ticket that
asks for a build may not name an environment in its definition of done, so building and deploying are never
confused in the record.

## The configuration, with example values

The reference rule, as the hook holds it:

```
PATTERN='#[0-9]+(\.[0-9]+)?|(ticket|record|thing|idea|session|fix):[A-Za-z0-9][A-Za-z0-9._/-]*'
CODE_PATTERN='#[0-9]+(\.[0-9]+)?|(ticket|fix):[A-Za-z0-9][A-Za-z0-9._/-]*'
DOC_PATH='(^|/)[^/]+\.md$|^handoff/|(^|/)pages/'
range="$new --not --all"          # what is new to the repository, not to the branch
```

The hooks, installed into every repository's `hooks/pre-receive.d/` (refuse) or `hooks/post-receive.d/` (tell):

```
pre-receive.d/00-require-reference
pre-receive.d/10-refuse-credentials
pre-receive.d/20-refuse-inventory-wipe
pre-receive.d/30-text-gate
pre-receive.d/40-estate-repo-checks
post-receive.d/50-cited-by
post-receive.d/60-contradiction-check
```

A credential exception and a deliberate removal, as they appear in the work:

```yaml
backup_key_file: /etc/restic/store.pass   # a path, not a value. pragma: allowlist secret
```

```
retire web3: its sites moved to web1 ticket:41

removes: host_vars/web3.yml
```

## The drill

[`drill-checks.sh`](drill-checks.sh) reads a repository's history and refuses every promise a commit broke, then
the comparisons and the ticks you append from your CI and your tickets.

```
./drill-checks.sh facts ./repo main --since=30.days > facts.txt
echo "match public-names.yaml same=1" >> facts.txt        # one line per derived file your CI compares
echo "tick ticket:41 builder=ops checker=web" >> facts.txt # one line per finished ask
./drill-checks.sh check facts.txt     # the real check: exit 0 when every promise holds
./drill-checks.sh selftest            # the check against an example, passing and broken
```

The check refuses, each on its own line:

1. **a commit with no reason**: no reference in its message;
2. **code with no design behind it**: a commit that changes code and names neither a build ticket nor a fix;
3. **a credential**: an added line that assigns a secret-shaped literal, with no placeholder and no marker;
4. **a quiet wipe**: a variables file losing a load-bearing key or more than half its keys, with no `removes:`;
5. **a drifted derivation**: a derived file that no longer matches what its source renders;
6. **a self-tick**: an ask ticked by its own builder, or by nobody.

`selftest` runs the check once on the example, where it must pass, then once on a copy broken for each of the six,
where exactly that refusal must appear. `ARM=<name>` removes one guard from the check (`noref`, `nobuild`,
`nosecret`, `nowipe`, `nomatch`, `notick`), and the selftest then reports exactly that one case coming out wrong.
Exit 0 proved, 1 not, 2 could not run. Run against the last 30 days of five of this estate's repositories (1,281
commits, 103 changes to variables files among them), the check passes.

## What is still open

- **Refusals are not counted.** A refused push leaves nothing in the repository, so how often the door saves the
  estate from itself is not measured; only the commits that passed are.
- **The door sees only what a push adds.** A credential already in history stays there by the owner's ruling; a
  value in a binary file, a key-less blob or a secret split across lines passes.
- **A wipe is counted, not judged.** A variables file rewritten with the same key names and wrong values passes the
  door; only a converge and the checks after it find that.
- **Failing open is a choice with a cost.** A hook that breaks quietly lets everything through until someone reads
  its line in a push's output; nothing yet alerts on a hook that has stopped judging.
