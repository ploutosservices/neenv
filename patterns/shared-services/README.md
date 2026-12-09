# Shared services: the proxy, databases, object store, scheduler, mail and chat, each one layer

## The problem

Every application needs the same half-dozen things: something in front of it that speaks TLS, a database, somewhere
to put files, a way to run a job at three in the morning, a way to send mail, and a place where people and alerts
talk. If each application brings its own, you end up with a dozen TLS configurations, a database per
application on whatever machine it landed on, cron entries nobody remembers placing, and mail credentials scattered
through applications. Each copy is patched, backed up and watched separately, or not at all.

So the pattern is: **each of these is one layer, run once, and every application is a caller of it.** An application
declares what it needs (a name, a login, a bucket, a schedule, a sender), and the layer provides it in the same shape
for everyone. What each layer promises its callers is short, and checkable:

- **the proxy** owns TLS and the headers that say who a caller is, so no caller can type them;
- **the database tier** admits a network login only over TLS, one login per application;
- **the object store** gives each bucket one key;
- **the scheduler** runs every job, and no machine keeps a cron job of its own;
- **the mail door** knows which environment it is in, and outside production no mail goes to anyone outside;
- **chat** signs people in at the door like every other application.

Who may reach each layer at all is [Segmentation](../segmentation/README.md); how names reach the proxy is
[Names](../names/README.md) and [Certificates for private names](../private-names-certs/README.md); how each layer's
data is backed up and how fast it must come back is [Recovery targets](../recovery-targets/README.md); how each one
is watched is [Watching and logs](../watching-and-logs/README.md).

## What runs here

**The proxy: nginx, one declared row per name.** Every name an application answers on is a row in the configuration
(name, backend, port, and a few switches), and one template renders every row the same way: port 80 answers the
certificate challenge and redirects to https, port 443 presents the name's own certificate and proxies. TLS 1.2 and
1.3 only. Measured in the declarations on the day this was written (2026-12-09): 222 rows on 10 machines (8 that
face the networks and 2 cloud machines); every one of the 197 rows that carry a name has a certificate and an https
door (24 of them also keep a plain-http door, below); 176 rows proxy: 84 to an application bound to the loopback on
the same machine and 16 to a Unix socket, so the application cannot be reached without passing the proxy, and the
other 76 to an application on another machine, by name, over the private network. Per row, and only where an
application needs it: a larger request body (34 rows), a longer upstream timeout (18), larger header buffers for a
sign-in door's cookies (55), a client certificate checked at the proxy (58).

**The proxy owns the identity headers.** On every proxied location the template sets the header that names a
verified client certificate (`X-Client-Identity`, empty when there is none) and the tenant header
([Tenants](../tenants/README.md)), overwriting anything the caller sent. This depends on a detail of nginx that is
easy to break: a level that sets any `proxy_set_header` replaces every one it would have inherited, so a location
that adds one header of its own silently stops setting the others. The template therefore sets the full list in every
location, and the drill below reads the configuration with that inheritance rule. Measured on a development machine
the same day: 100 server blocks, 96 proxied locations, every one setting both headers.

**A plain-http door, only where machines call.** 24 rows keep proxying on port 80 as well as 443, for machine callers
that do not yet follow a redirect to https; on that door the identity header is blanked, so an application that needs
a verified caller refuses everything arriving there. Each is declared on its row; a row without the switch
redirects.

**Floods.** The proxy has no request rate limit of its own. The routers forward only three ports from the internet
(the two web ports and the code host's ssh), private names answer
only private sources ([Segmentation](../segmentation/README.md)), and one template, for applications on the cloud
machines, offers a per-source limit that answers 429. A flood on a public name is not otherwise limited here.

**The database tier: one machine, two engines, network logins over TLS.** A database is a network service, never part
of an application, even when both sit on one machine. MariaDB and PostgreSQL run on one database machine, bound to its
cluster address, each presenting a certificate from the organisation's own CA. One role makes both:

- MariaDB refuses every TCP connection without TLS (`require_secure_transport`), and each login is `REQUIRE SSL`,
  password, one database.
- PostgreSQL admits each login by one `hostssl <database> <login> ... scram-sha-256` line and no `host` line, so the
  same login without TLS matches nothing. Above every login line the role writes `reject` lines for the development
  machines' addresses ([Segmentation](../segmentation/README.md)); the drill below does not check that order.
- Each PostgreSQL database is owned by a role that cannot sign in; the application's login holds only the grants it
  is given, so it cannot switch off a trigger its owner could.
- Administration stays on the local socket. Each login's password is created in the password manager before its
  first use and read when the configuration is applied, never written to a file on the host
  ([Secrets and tokens](../secrets-and-tokens/README.md)).

A database moves before its application, so each move changes one thing: first the connection, then the host.

**The object store: one bucket, one key.** Files are kept by a storage service; applications call it, not the
bucket. The store is Garage, one node, every listener on the loopback, reached through the proxy. Each bucket is
declared with the one key that may use it; the key is created in the password manager first and imported, so a
rebuilt store has the same key. Every object is sealed with a key the storage service sends on each request, so the
bucket and every backup of it are unreadable without that key. Measured in the declaration the same day: one bucket,
one key, one alias (the bucket's old name, kept so stored references did not change). The image is pinned by digest.

**The scheduler: every job, and nothing else runs jobs.** Windmill runs every scheduled job; no machine keeps a cron
entry of its own. A job's script and its schedule live in the configuration repository and are pushed to the
scheduler; each schedule is assigned, in the record of what runs where, to the machine it runs for, and a check
refuses a schedule no record claims, or a claim with no schedule. Measured the same day: 185 schedules and 223
scripts in the repository, all 185 claimed, none twice. The only cron files on a machine are its packages' own
(certificate renewal, log rotation and the like), as shipped: measured on a development machine, 11 cron files,
every one owned by a package and unchanged. Machines also run systemd timers, some placed by the configuration
(the account that pulls the configuration, for one); those are not cron jobs, and the drill does not read them.

**Mail: one sending door.** Applications do not hold mail credentials. They call one mail door, naming the tenant,
the From address and the recipients; the door sends through the mail provider's API with a send-only scope. Each
environment runs its own copy of the door, with its own database and its own socket; the deployment gives each copy
its environment's name, there is no default, and a door given none refuses to send. **Production sends as asked.
Anywhere else, no mail goes to anyone outside:** every message goes to the tenant's own test address, copies are
removed, the subject begins
with the environment's name, and the body opens with a line saying who it was addressed to. So the one thing that
must never be wrong is the environment a door believes it is in: a staging door that believed it was production
would send to real people. Two copies are declared on one machine (staging and production), each rendered from its
own declared entry, so a door's environment is judged against its entry, not against its machine; development runs
its own on the development machine.

**Chat: Mattermost, signed in at the door.** People sign in to chat through the door like any application
([The door](../the-door/README.md)). Alerts arrive there and by mail ([A runbook per alert](../alert-runbooks/README.md)).
Measured in its configuration the same day: sign-in through the door is on, and so is chat's own e-mail login.

## The configuration, with example values

One proxy row, in the shape the configuration declares it (keys simplified):

```yaml
services:
  - name: app1.example.org
    domain: app1.example.org
    ssl: true
    backend: 127.0.0.1          # the application listens on the loopback only
    backend_port: 3000
    client_max_body_size: 50m   # only where the application needs it
```

What the template renders for its proxied location (every location sets the whole list):

```nginx
location / {
    proxy_pass http://127.0.0.1:3000;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header X-Client-Identity "";      # or the verified certificate's subject
    proxy_set_header X-Tenant "t1";             # the name's tenant, never the caller's
}
```

One database login, and the lines PostgreSQL gets:

```yaml
db_logins:
  - {name: app1, engine: postgres, database: app1, password_item: "Database tier - app1 login"}
```

```
host    all  all  192.0.2.50/32  reject          # a development machine, refused first
hostssl app1 app1 0.0.0.0/0      scram-sha-256   # app1, over TLS, with its password
```

One bucket and its key, and one mail door per environment:

```yaml
buckets:
  - {bucket: app1-store, key_item: "Object store - app1 key", key_name: app1}
mail_doors:
  - {env: staging,    db_login: mail_staging}
  - {env: production, db_login: mail_production}
# each renders MAIL_ENV=<its env> into its own environment file; there is no default
```

## The drill

[`drill-shared-services.sh`](drill-shared-services.sh) reads a machine's nginx configuration, a PostgreSQL
client-authentication file and the machine's cron files, then checks those lines with the ones you append for the
headers the proxy owns, the buckets' keys and each mail door's environment.

```
./drill-shared-services.sh facts nginx nginx-T.txt > facts.txt   # `nginx -T` output: every included file follows
echo "own X-Client-Identity" >> facts.txt                      # one line per header the proxy owns
echo "own X-Tenant" >> facts.txt
./drill-shared-services.sh facts hba /etc/postgresql/18/main/pg_hba.conf >> facts.txt
./drill-shared-services.sh facts cron >> facts.txt             # as root, so users' crontabs are read too
echo "bucket app1-store key=GK1a2b3c" >> facts.txt              # one line per key a bucket admits
echo "mail staging env=staging" >> facts.txt                   # the door's declared entry, then what it was given
echo "plainok hook.example.org reason=machine-callers" >> facts.txt   # a plain-http door you mean to keep
./drill-shared-services.sh check facts.txt     # the real check: exit 0 when every promise holds
./drill-shared-services.sh selftest            # the collectors, then the check against an example, passing and broken
```

`nginx -T` prints the main file and then every file it included, each after a line `# configuration file <path>:`;
the nginx collector puts each one back at its include line, as nginx reads it. Given site files without those lines,
it stops on any `include`. It follows nginx's own rule for `proxy_set_header` (a level that sets any replaces every
one it would inherit, up to the `http` block) and honours `ssl on`. It reads `proxy_pass` only: a location using
`fastcgi_pass`, `uwsgi_pass`, `scgi_pass` or `grpc_pass` sets its headers by other directives and is judged by no
guard. The cron collector reads `/etc/crontab`, `/etc/anacrontab`, `/etc/cron.d` and the hourly, daily, weekly and
monthly directories, skips the names cron itself skips, asks dpkg which packages own each file, and compares the file
with the checksum its package shipped, so a hand edit inside a package's file is found. Users' crontabs and `at` jobs
need root, and it stops rather than pass without them unless `SPOOL=skip` says you know they were not read. It does
not read systemd timers. The hba collector stops on an `include` it cannot follow.

The check refuses, each on its own line:

1. **a typed identity**: a proxied location that does not set every header an `own` line names, so a caller's copy
   would reach the application;
2. **a plain proxy**: a server that listens without TLS and proxies, with no `plainok` line giving a reason;
3. **a database login without TLS**: a network line in the client-authentication file that is not `reject` and is
   not `hostssl` with a strong method (the environment variable `STRONG`, default `scram-sha-256 cert`); the order
   of the lines is not judged;
4. **a shared bucket**: a bucket more than one key may use;
5. **a job outside the scheduler**: a cron file no package owns, one changed since its package installed it, or one
   with no shipped checksum to compare;
6. **a mail door in the wrong environment**: a mail door given no environment, or one different from the environment
   its declared entry names.

`selftest` first runs each collector on made-up input: the nginx one on made-up `nginx -T` output with a header set
in the `http` block, a site spliced in from an include, a location whose own header replaces the inherited ones and
a server with `ssl on`, then on an unclosed block and on an include outside `nginx -T` output, where it must stop; the
hba one on a mask given as two fields and an include it must stop on; the cron one on a made-up root with a stand-in
for dpkg (a file as shipped, one edited by hand, one shipped by two packages behind a diversion, one no package owns),
then with users' crontabs unreadable, where it must stop, and with `SPOOL=skip`, where it must not. (Run as root, the
unreadable case cannot be made, and the selftest says it skipped it.) Then it runs the check, on
hand-written facts, once on the example, where it must pass, and once on a copy broken for each of the six, where
exactly that refusal must appear. `ARM=<name>` removes one guard (`noheader`, `noplain`, `nohba`, `nobucket`,
`nocron`, `nomail`) and the selftest then reports exactly that one case coming out wrong; `ARM` is refused outside the
selftest. Exit 0 proved, 1 not, 2 could not run, which includes a malformed line, a facts file with nothing judged,
and proxy lines with no `own` line.

Run on a development machine on 2026-12-09: `nginx -T` needs root there (it opens the certificates), so its output
was rebuilt from the files it would print, the main file and every file it includes, each under its own
`# configuration file` line; its cron files were read with `SPOOL=skip`. 100 servers and 96 proxied locations, every
one setting both owned headers (7 sites using `fastcgi_pass` were not judged); 11 cron files, every one a package's
and unchanged; the check refuses exactly one line, the plain-http door declared for
machine callers, until its `plainok` line is added, and then passes. The client-authentication file, the buckets and
the mail doors were not read there: the first is readable only by the database's own account, and the others are not
on that machine. The role that writes the database lines writes only `reject` and `hostssl ... scram-sha-256` lines,
which the guard passes. A `bucket` or `mail` line proves nothing until you write it: a facts file with none passes
those guards.

## What is still open

- **No request rate limit on the shared proxy.** Only the cloud machines' template offers one; a flood on a public
  name reaches the application.
- **Chat keeps its own e-mail login beside the door.** A person removed at the door can still sign in to chat with a
  chat password until that login is turned off.
- **The bucket and mail lines are written by hand.** The drill has no collector for the object store's key list or the
  environment a mail door was given; both are read where they live.
- **The scheduler's promise is wider than the check.** systemd timers, which the configuration also places, are not
  read; nor are `at` jobs or users' crontabs without root.
- **The order of the database lines is not checked.** A `reject` line placed below a login line it should shadow
  passes the drill.
- **MariaDB's logins are not read by the drill.** Its TLS requirement is server-wide, and each login is made with
  `REQUIRE SSL`; the hba guard covers PostgreSQL only.
- **The database tier is one machine.** Its recovery is a restore, not a failover
  ([Recovery targets](../recovery-targets/README.md)).
