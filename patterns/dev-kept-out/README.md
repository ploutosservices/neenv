# Development kept out of production: refused by address, not by password

## The problem

A development machine is where code is written and tried, and here it is also where several AI agents work
([The dev box](../dev-box/README.md)). It holds a great deal: every developer's tree, a copy of production's data
for each application, and, now and then, a credential copied by mistake from where it belonged. If a production
password lands on a development machine, through a pasted command, a test fixture, or an agent reading a file it
should not, then whatever that password opens can be opened from there.

The database is the store that matters most. Most databases admit a login by name, password and address, and the
address is usually "anywhere": the service that uses it moves between machines, and nobody wants to edit the
database when it does. So in practice **the only thing keeping a development machine out of a production database
is that it does not hold the password**. That is a promise about people and agents, not about the machines.

The pattern is: **the database refuses the development machines by their address, before it looks at any password.**
A production password on a development machine then opens nothing, and the refusal is a line anyone can read and a
check can prove. Four promises follow:

- **every development machine has an address the servers can refuse**; a machine whose name does not resolve cannot
  be listed, and a list built from names leaves it out without a word;
- **each PostgreSQL server refuses those addresses**, for ordinary connections and for replication, in reject lines
  that come before any line that would admit them (its rules are first-match, so order is the whole point);
- **no MariaDB account's host pattern matches a development machine** (MariaDB has no reject line; an account is
  admitted by its own host pattern, so the pattern itself must be narrow);
- **a connection from each development machine to each such store was tried and refused**, because a line in a
  file is a claim about the server until the server is seen to refuse. The try must start on the development machine,
  since its address is what is being tested, so it is the one connection toward production a development machine
  makes on purpose; here it is the operator's act, not the developers' or their agents' (below).

How production's data still reaches a developer, read-only and logged, is a broker on the database's own machine
([The dev box](../dev-box/README.md)): the data comes down; no development machine connects up.

## What runs here

**The development machines are a group in the catalogue.** The configuration has one group for them; on the day this
was written (2026-12-09) it held two machines, and each name resolves to one address in the private DNS. The
addresses are looked up in DNS, not in the machine's own hosts file, because a machine there often maps its own name
to a loopback address that no server would ever see.

**PostgreSQL: a reject block above every login.** The role that sets up the shared database servers writes, on every
server that is not itself a development machine, one line per development machine's address:

```
host all all <dev-address>/32 reject
```

The block is placed before the role's own login lines, which admit each application's login to its own database from
any address over TLS, by password. `host` matches a TCP connection with or without TLS, so one line refuses both.
The list is read from DNS at the moment the role runs. Measured in the declarations: two production machines carry
the role, and the file it writes on each puts the two reject lines above every login (three logins on one, none on
the other). The proof that the line works was measured once, by the operator, when it was put in (2026-11-10): from the
development machine of that day, a connection with a valid production password was answered "pg_hba.conf rejects
connection for host ...". That machine has since been replaced, and the proof has not been repeated from its
successor (below).

The `host all all` reject does not cover replication: in `pg_hba.conf` the database `all` does not match a
replication connection; only the keyword `replication` does. Here no replication line admits any address but the
loopback, so a replication connection from a development machine matches no line and is refused by default; the drill
judges ordinary and replication connections, with and without TLS, each on its own.

The door's own database is a separate cluster; in its declarations, beyond the package's loopback lines, it
admits only replication from its named members' addresses, one `/32` line each, so it admits no development machine
without needing a reject line. The drill would judge it the same way (what matters is the first line that applies,
not whether a reject line exists), but its file is not in this page's run.

**MariaDB: the host pattern is the only fence, and it is not narrow yet.** MariaDB has no reject line; each account
is `user@host-pattern`, and a connection is admitted by the most specific pattern that matches. The same role writes
every MariaDB login with the host pattern `%`, every address. Measured in the declarations: one such login, used by a
content system's production site. Two captures of every new connection to that server's port, one through a night
and one through the following day (together 24 of the 25 hours from one evening to the next), found exactly one
source, the content system's own machine, so narrowing the account to that address changes nothing for anyone. The role cannot yet say it: it has no per-login host field, and adding one is the next build. Until then,
the drill refuses that account, and only its password keeps a development machine out.

Other MariaDB servers here belong to applications whose accounts are made by the applications, not declared in the
configuration repository, and they were not read for this page.

**What is not read, and why.** Development work here does not read production: not its files, not its databases,
not by a connection attempt. This page was written as development work, so its run judges the files as the role
writes them, not the files on the servers, and it has no probe line for any production store. The live files come
from whoever may read production (the operator, or a job run on the servers); the probes come from the operator,
starting on each development machine, because no job on a server can test a development machine's address.

## The configuration, with example values

The development machines, one group, each resolving to one address:

```ini
[dev_machines]
dev1.example.org
dev2.example.org
```

PostgreSQL's `pg_hba.conf` on a production database server, the reject block first:

```
# TYPE   DATABASE  USER      ADDRESS           METHOD
local    all       all                         peer
host     all       all       127.0.0.1/32      scram-sha-256
# BEGIN development machines refused
host     all       all       10.0.1.21/32      reject
host     all       all       10.0.2.22/32      reject
# END
# BEGIN logins
hostssl  app1      app1      0.0.0.0/0         scram-sha-256
# END
```

The role's task, in outline (Ansible): the addresses from DNS, then a block inserted before the logins:

```yaml
- set_fact:
    refused: >-
      {%- set out = [] -%}
      {%- for h in groups['dev_machines'] -%}
      {%- set a = (lookup('ansible.builtin.pipe', 'dig +short A ' ~ h) | trim).split('\n') | last -%}
      {%- if a is match('^[0-9.]+$') -%}{%- set _ = out.append(a) -%}{%- endif -%}
      {%- endfor -%}
      {{ out }}
  when: inventory_hostname not in groups['dev_machines']   # a development machine's own database admits it
- assert:
    that: refused | length == groups['dev_machines'] | length   # a name with no address is a failure, not a skip
  when: inventory_hostname not in groups['dev_machines']
- blockinfile:
    path: /etc/postgresql/18/main/pg_hba.conf
    marker: "# {mark} development machines refused"
    insertbefore: "^# BEGIN logins"
    block: |
      {% for a in refused %}
      host all all {{ a }}/32 reject
      {% endfor %}
  when: inventory_hostname not in groups['dev_machines']
```

A MariaDB account narrowed to its one consumer, instead of `%`:

```sql
CREATE USER 'app2'@'10.0.3.12' IDENTIFIED BY '...' REQUIRE SSL;
DROP USER 'app2'@'%';
```

## The drill

[`drill-dev-kept-out.sh`](drill-dev-kept-out.sh) collects facts from DNS, from a `pg_hba.conf` and from a MariaDB
account list, then checks them with the store and probe lines you add.

```
./drill-dev-kept-out.sh facts devs dev1.example.org dev2.example.org > facts.txt      # dev <name> <address|none>
echo "store production pg1 postgres" >> facts.txt
./drill-dev-kept-out.sh facts hba pg1 /etc/postgresql/18/main/pg_hba.conf >> facts.txt
echo "store production my1 mariadb" >> facts.txt
mysql -N -B -e "SELECT user, host FROM mysql.user WHERE is_role = 'N'" > users.tsv
./drill-dev-kept-out.sh facts accounts my1 users.tsv >> facts.txt
# one line per development machine and store, from a connection tried from that machine:
echo "probe pg1 from=dev1.example.org result=refused" >> facts.txt
./drill-dev-kept-out.sh check facts.txt     # the real check: exit 0 when every promise holds
./drill-dev-kept-out.sh selftest            # the collectors, then the check against an example, passing and broken
```

The `devs` collector resolves each name's A record with `dig` (after any alias), writes `none` when there is none,
and stops when a name has more than one, since refusing one address would leave the other open. The `hba` collector
writes every TCP line of the file in order and leaves out comments and `local` lines; an address written as address
and mask becomes a prefix. It stops on an `include` directive, a host name or partial address in the address column,
a prefix out of range, a quoted field, and a line it cannot read, because a line it skipped could be the one that
admits. The `accounts` collector reads `user<TAB>host` rows (roles left out by the query), writes an anonymous user
as `(anonymous)` and an empty host as `%`, which is what MariaDB means by it. A collector that stops exits 2 and
prints no line at all, so a facts file it was appending to is not left half-written. A store of environment
`development` is named but not judged: a development machine's own database is meant to admit it.

The check refuses, each on its own line:

1. **a machine with no address** (`unresolved`): a development machine whose name has no address cannot be refused by
   address, and a list built from DNS leaves it out silently;
2. **an address admitted and refused nowhere** (`admits`): for some kind of connection (ordinary or replication,
   with or without TLS), the first `pg_hba` line that applies to a development machine's address admits it, and no
   reject line for that kind exists;
3. **a refusal that comes too late** (`order`): a reject line for that kind exists, but a line admitting it comes
   first, and first-match means the reject is never reached;
4. **a wide account** (`wide`): a MariaDB account's host pattern (`%` and `_` wildcards, `\` before a literal one, or
   an address with a netmask; MySQL also takes an address with a prefix, read the same way) matches a development
   machine's address or the name its dev line gives;
5. **an unproven store** (`unproven`): a store with no refused connection from some development machine, or one that
   answered.

A reject line decides a kind of connection only when it names every user and, for ordinary connections, the
database `all`, or, for replication, the keyword `replication`; one narrowed to a database or a user is passed over,
since it leaves the others open. A `hostssl` reject decides only connections over TLS, a `hostnossl` one only those
without; GSS-encrypted connections are not judged. `samehost` and `samenet` cannot be judged from the file alone and
stop the check (exit 2): write the address. IPv6 lines are read and never cover a development machine's IPv4 address.
MariaDB matches a name pattern against the client's reverse-DNS name (unless it skips name resolution); the check
matches the name the dev line gives, so write the name the server would see.

`selftest` runs the collectors on a made-up `pg_hba.conf` in each form they read and a made-up account list, and
checks that they stop, printing nothing, on a host name, an include, a partial address, a prefix out of range and a
quoted field; then it runs the check on hand-written facts, once as given,
where it must pass, and on ten broken copies, each made for one of the five refusals (a refusal that covers TLS only,
a replication line left open and a netmask account among them), where exactly that refusal must appear.
`ARM=<name>` removes one guard (`noadmits`, `noorder`, `nowide`, `nounresolved`, `nounproven`) and the selftest then
reports exactly that guard's cases coming out wrong; `ARM` is refused outside the selftest. Exit 0 proved, 1 not, 2
could not run, which includes a malformed line, a second line for the same machine, store or probe, no dev or no store
line, a production store with no `hba` or `account` line read, and an `hba`, `account` or `probe` line naming a store
or machine no other line names.

Run here on the two development machines resolved from DNS, the two production `pg_hba.conf` files as the role writes
them and the one MariaDB login it declares, the check refuses four things: the `%` account, and each of the three
stores as unproven, because this page tried no connection to production. The PostgreSQL files pass `admits` and
`order` for both machines, for every kind of connection.

## What is still open

- **MariaDB is fenced by passwords only.** The role writes every login with `%`; the per-login host field that would
  narrow the one declared login to its one measured consumer is not built.
- **The application-owned MariaDB servers were not read.** Their accounts are made by the applications themselves;
  whether any pattern there matches a development machine is not measured on this page.
- **The probe has not been repeated.** The refusal was seen once, from a machine since replaced. A job that tries each
  production store from each development machine, and expects the refusal, is not built; it would be the one thing
  on a development machine that connects toward production, and so it is the operator's, not development's.
- **The list is as fresh as the last run of the role.** The addresses are read from DNS when the role runs; a
  development machine added since is not refused until every database server is converged again, and whether that has
  happened since the newest machine joined was not read here.
- **Only databases.** The object store, the secret store and other services are kept apart by their own credentials
  and by the network ([Segmentation](../segmentation/README.md)), not by an address refusal written for development
  machines.
- **IPv4 only.** A development machine reaching a server over IPv6 is not covered by these lines or this check.
