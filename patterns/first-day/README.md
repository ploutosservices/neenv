# The first day: the first secret, the root key and the first administrator's device

## The problem

Every later credential in an estate is kept somewhere that something earlier unlocks. The password manager holds
the database passwords; the certificate authority signs the servers' certificates; the sign-in door admits the
administrator because a device of theirs carries a certificate. On the first day none of that exists yet, and each
thing must be made before the thing that would protect it. That is where the mistakes are made that last for
years: a root key left where the first install put it, a password typed into a configuration file "for now" and
stored later or never, an administrator's device given a key that somebody else made and could have kept.

So the pattern is an order and six rules for it. The order: the one secret no machine can hold comes first and is
carried by a person; then the password manager; then everything else, each born where it is used. The rules:
every credential is stored before its first use; a mint makes a value once and never over one that exists; the
root key is on no machine's disk; every secret the password manager needs to come back has a copy outside the
estate; a person's device makes its own key and enrols with a code that works once; and an admin door's token
reaches its host only as a hash. (Below, *the configuration* is the configuration tool's run, Ansible here, and
*the door* is the sign-in service every application uses.)

## What runs here

**The first secret is the password manager's master password, and a person makes it.** It is the only credential
born outside every machine: the owner chooses it, and every other credential unlocks from it. It cannot be kept in
the password manager, so it is carried, with the two others that are needed before the password manager is running
(the configuration tool's own vault password and the off-site store's administrator credential). Where they are
kept and how a successor reaches them is in [Disaster recovery](../disaster-recovery/README.md); the first day's
part is that they exist outside the estate from the day they are made, not from the day someone remembers.

**The password manager is stood up closed.** Sign-ups are off and invitations are off. Its admin panel is opened by
a token whose **argon2 hash** is the only form that reaches the host: the configuration run reads the hash from the
password manager itself at run time and writes it into the service's environment, and when the item is absent the
panel is not enabled at all, so a host without it has no admin door rather than a broken one. The plain token stays
in the password manager.

**Every later credential is stored before it is used.** Writing a credential into the password manager is a
declared verb, `vault put`, which reads the value from standard input (never the command line), refuses an empty
value, never prints it, and refuses to create an item without a description of what the credential is, who uses it
and what for. A script that mints something calls it before the value is used anywhere. The rule is written for
people and agents alike: a credential goes into the password manager the moment it exists, before first use. Three
mint scripts here read before they write: the root's refuses to run if its item already exists ("the root is minted
once"), the person CA's makes each of its keys only when its item does not exist yet, so a second run mints nothing,
and the service-account script reuses an existing password, because a new one would strand every machine already
configured with the old.

**The first root was minted the wrong way, and the second the right way.** The certificate authority's first
install ran `step ca init` on the CA's host, which writes the root key to that host's disk. The configuration
reports it once ("the root key is on this host and must be moved into the password manager and removed before this
role is run again") and does not delete it itself, because a task that deletes it would race the person storing it.
From the next run on, the configuration **fails** while the root key is found on either CA host (one checks the
file `step ca init` wrote, the other any file named like a root key). That is
the custody rule as a check: it survives someone who does not know why it matters. The later root, limited to the
estate's own names ([a constrained root](../constrained-root/README.md)), was made in memory by a script: the key
generated, encrypted with the CA key password, base64-encoded onto one line, and handed to `vault put` on standard
input, written to no disk. Swap and temporary copies a library may make were not ruled out. A first day should start
the second way.

**An agent's or a person's account password is born on its own machine.** The administrator invites an address at
the password manager's admin panel; the account's holder registers on their own machine with a password that exists
for the first time there, and stores it themselves. Measured on this instance: an invited address registers with
nothing but the address while sign-ups and invitations are off, so no invite token is handed over and there is no
bootstrap secret in transit. The administrator then grants a collection, which hands the collection's key to the
account's **public** key: the one who grants cannot read what they grant. Every grant is declared, with a reason,
in a file a daily check compares with the grants the password manager actually holds; an undeclared grant turns
it red. Measured on the day this was written: 130 grants declared, 128 with a stated reason and 2 marked as having no
stated owner's reason, which the check names on every run and routes to the holder.

**The first administrator's device makes its own key.** A person's devices are enrolled with the person CA
([The root of trust](../root-of-trust/README.md)) by one of two codes, both used once. A one-time token is bound to
one certificate name (`<person>-<machine>@production`), lives an hour unless asked otherwise (the estate's wrapper
sets that default), is refused the second time, and is
written only into a pipe, never to a screen. A device that enrols by SCEP presents a challenge code; a script
replaces that code after every enrolment and proves each CA answers, so the code inside an installed profile admits
nothing afterwards. In both, the device makes its key and its request, and the key does not leave the device. Once
the first device has its certificate, the door's administrator level needs it
([A second factor for privileged people](../second-factor/README.md)), and the owner's password-manager login has
its own second step.

## The configuration, with example values

The order of the first day, as one list:

```
1. the owner chooses the password manager's master password      carried outside the estate from now on
2. the configuration tool's vault password; the off-site admin    carried, with the first
3. the password manager, sign-ups and invitations off              its admin token stored, its hash placed
4. the root: made in memory, stored, on no disk                    every CA host asserts its absence
5. the intermediates, from the root, on their CA hosts             their key password stored first
6. accounts: invited by address, password born on its own box      grants declared with a reason
7. the first device: a one-time code, a key made on the device     the door's administrator level needs it
```

Storing before use, and minting once (shell):

```bash
item="CA - root key"
err=$(vault get "$item" 2>&1 >/dev/null) || true
case $err in
  *"no item named"*) ;;                                   # absent, and the store answered: go on
  "") echo "REFUSED: $item exists; the root is minted once"; exit 1 ;;
  *)  echo "cannot tell whether $item exists: $err"; exit 2 ;;   # a locked store is not an absent item
esac
# the key password reaches the encryptor on a file descriptor, never on a command line
make_root_key | encrypt_with --passphrase-fd 3 3< <(vault get 'CA - key password') | base64 -w0 |
  vault put "$item" --description "the root key, encrypted; on no disk" --reason "first day"   # --reason is journalled
```

The custody check on a CA host (Ansible):

```yaml
- name: The root key must NOT be on this host
  find:
    paths: ["/var/lib/step-ca"]
    patterns: ["root_ca_key*", "*root*.key"]
    recurse: true
  register: _rootkey
  failed_when: _rootkey.matched > 0
```

The admin token, as it reaches the host:

```
ADMIN_TOKEN=$$argon2id$v=19$m=65540,t=3,p=4$<salt>$<hash>
```

The `$` is doubled because Docker Compose interpolates its env file; a file read without interpolation (a systemd
`EnvironmentFile`) takes single `$`, or the service sees a token that is not a hash.

## The drill

[`drill-first-day.sh`](drill-first-day.sh) scans directories on a machine for root keys and plain admin tokens,
then checks those with the lines you append from your password manager, your mint runs and your CA. It reads
environment files only (`*.env`, `.env`, `env`, the last assignment in each); a token kept in a template, a
compose block or a service's own saved settings is not seen, and a directory it cannot read stops it with exit 2,
not a pass. Collect every host's lines into one file.

```
./drill-first-day.sh facts /var/lib/step-ca /srv/vault > facts.txt   # on each CA and service host
echo "secret root-ca-key stored=2026-01-05T10:00:00Z used=2026-01-05T10:02:00Z" >> facts.txt
echo "mint root-ca-key existed=1 made=0" >> facts.txt       # one line per mint run
echo "carried password-manager-master outside=1" >> facts.txt
echo "enrol owner-laptop@production key=device uses=1" >> facts.txt
./drill-first-day.sh check facts.txt     # the real check: exit 0 when every promise holds
./drill-first-day.sh selftest            # the collector, then the check against an example, passing and broken
```

The check refuses, each on its own line:

1. **used before stored**: a credential whose first use is earlier than its arrival in the password manager, or
   that was used and never stored;
2. **minted twice**: a mint run that made a new value over an item that already existed;
3. **a root key on a disk**: any file named like a root key, on any machine scanned;
4. **not carried**: a secret the password manager needs before it runs, with no copy outside the estate;
5. **a device key made elsewhere**: a device certificate whose key was not made on the device, or whose enrolment
   code was used more than once;
6. **a plain admin token**: an admin token in an environment file that is not its hash.

`selftest` first runs the collector on a made-up CA directory and service directory (an intermediate key and a
hashed token pass; a root key and a plain token are found), then runs the check once on the example, where it must
pass, and once on a copy broken for each of the six, where exactly that refusal must appear. `ARM=<name>` removes
one guard (`noorder`, `noonce`, `nodisk`, `nocarried`, `nodevice`, `noadmin`), and the selftest then reports exactly
that one case coming out wrong. Exit 0 proved, 1 not, 2 could not run, which includes a facts file with no `carried` line. Run over the whole
configuration repository
here, the collector finds no root key and no admin token in it.

## What is still open

- **"Stored before used" is a rule, not a gate.** `vault put` makes storing easy and the mint scripts store first,
  but nothing refuses a credential that was used before it was stored; the drill can only judge the times you give
  it, and the password manager's history and the first use are not joined anywhere yet.
- **The grant check is red, not loud.** It runs daily on a development machine, which the monitoring does not
  scrape, so a red result waits to be read instead of paging anyone.
- **The SCEP code is replaced by a person running a script.** Nothing enforces it after an enrolment; a forgotten
  run leaves the last profile's code working.
- **The first root's key was on a disk once.** It was moved and removed, and the configuration has asserted its
  absence since; whether the disk it sat on was wiped is not recorded.
- **The first secret is one person's memory and one message.** The successor's path to it is in
  [Disaster recovery](../disaster-recovery/README.md), with the gaps that page lists.
