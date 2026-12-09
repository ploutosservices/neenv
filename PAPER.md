# neenv: the technical paper

A platform is a set of layers, the way a dish is a set of ingredients and a recipe that combines them. This paper
lists the layers by **idea**: what a layer must do, not which product does it. A product is one way to fill an idea.
Version control is an idea; Git is the product that fills it here, and Perforce would fill it too.

The paper is meant to be complete. It lists every idea the platform rests on, including those we have not built,
the recipe that combines them, and how to prove a copy works. Someone who never saw the original should be able to
build one from it, with no one from the original team to ask.

## 1. How to read it

It is written so that an AI agent can follow it. Every idea is stated so that its holder can check whether it is
filled: a command answers, a drill passes, a declaration exists. A person is asked only for decisions, and for the
values only they hold: the domain, the machines, the sites, who may sign in.

Each idea carries two words.

- **Structural** means the design rests on the idea and its shape: removing it, or filling it differently,
  changes how other layers work. Private names, the certificate authority and the catalogue are structural.
- **Brand** means any product that does the job will do, and the choice changes nothing else. Vaultwarden or
  Bitwarden, Gitea or another code host with push hooks and a runner: the structure does not notice.

And one of three fillings:

- **third-party**: a maintained project anyone can run without us;
- **ours**: code written here, only where no maintained project does the job, and published where others can use it;
- **not yet**: an idea we know the platform needs and have not built. It is listed, never left out.

A row may name two fillings where a maintained project carries a part of ours (an extension, a hook, a check).
A part of ours not yet published says so. **Not yet drilled** means no published drill proves the row: until one
does, the row is a claim, and an agent should treat it as unproven.

## 2. The ideas

| Idea | What it does for the platform | Kind | Filled by | What we run | Proven by |
|---|---|---|---|---|---|
| Machines from text | Every server is built from declarations, so a lost one is rebuilt, not repaired | structural | third-party | Debian on bare metal; Ansible | [disaster recovery](patterns/disaster-recovery/README.md) |
| The site edge | Each site's router: the one door inward, address translation, the mesh's anchor | brand | third-party | a router per site forwarding three ports | not yet drilled; its restore is not yet written (section 3) |
| Power protection | A server shuts down cleanly before its battery runs out | brand | third-party | NUT and a UPS per machine | not yet drilled |
| A private network | Every site and device joined, so a phone away reaches a service as if at home | structural | third-party | WireGuard full mesh; Tailscale where no port opens inward | [segmentation](patterns/segmentation/README.md) |
| Private names | Every service has a name; a private name answers only on the private network | structural | third-party | Bind9 on several servers | [names](patterns/names/README.md) |
| Public names | The names strangers reach, held by a provider that survives the estate going dark | brand | third-party | Cloudflare | [names](patterns/names/README.md) |
| Names from files | Both kinds of name written from files under version control, never typed into a console | structural | third-party | OctoDNS | [names](patterns/names/README.md) |
| A catalogue | One list of machines, services, names and addresses that every other layer reads | structural | third-party | NetBox | not yet drilled |
| Declarations into the catalogue | Each application declares what it needs in its own repository; one loader reads them all and refuses a gap or a collision | structural | ours (not yet published) | the loader and the manifest format | [environments](patterns/environments/README.md) |
| Tenants | One declaration per tenant of its key and every name it answers to; the edge says which tenant a request is for | structural | ours (a file and a check) | the tenant declaration | [tenants](patterns/tenants/README.md) |
| Environments | Development, staging and production from one declaration, and a check that fails on anything two of them share by accident | structural | ours (a check) | the environment declaration | [environments](patterns/environments/README.md) |
| A certificate authority | One root that every machine trusts, limited to our own names | structural | third-party | step-ca (ACME for servers, SCEP for phones) | [constrained root](patterns/constrained-root/README.md), [root of trust](patterns/root-of-trust/README.md) |
| A standby for the CA | A copy of the authority in the other site, stopped, brought up by one command | structural | ours (a script) | the standby script | [CA standby](patterns/ca-standby/README.md) |
| Identity by certificate | A service proves who it is by a certificate named for its application and environment, not a shared password; the older database accounts still use passwords ([segmentation](patterns/segmentation/README.md)) | structural | third-party | step-ca certificates; nginx verifying them | [root of trust](patterns/root-of-trust/README.md) |
| Public certificates | Names strangers reach carry a certificate every browser trusts | brand | third-party | Let's Encrypt through certbot | not yet drilled ([names](patterns/names/README.md) says the pattern is not written) |
| Administrative access by certificate | People and agents reach servers by SSH with certificates, not by copied keys; SSH has its own CA keys beside the X.509 root | structural | third-party | step-ca's SSH certificates | [root of trust](patterns/root-of-trust/README.md) |
| A reverse proxy | Holds TLS for every name, verifies a caller's certificate and tells the service behind it who called | brand | third-party | nginx | [segmentation](patterns/segmentation/README.md) |
| Containers | Services that ship as images run from pinned images | brand | third-party | Docker | not yet drilled |
| A relational database | Holds the state of the door and of the services other services use | brand | third-party | PostgreSQL; MariaDB for older applications | [restore one tenant](patterns/restore-one-tenant/README.md) |
| An object store | Files kept as objects, encrypted with a key the store never sees | brand | third-party | Garage (S3-compatible), customer-supplied keys | not yet drilled |
| A file store for applications | One place every application keeps its files, each held by the applications using it and removed when none does | structural | ours | [bhandara](https://github.com/ploutosservices/bhandara) | its own tests |
| Sign-in for people | One sign-in for every application, through a provider a person already has or a passkey | structural | third-party | Keycloak | [walk-through](patterns/walk-through/README.md) |
| A second factor for administrators | The administrator's own device certificate raises them to the level an administrator needs | structural | ours (an extension) | [chowkidar](https://github.com/ploutosservices/chowkidar) inside Keycloak | [second factor](patterns/second-factor/README.md) |
| A secret store for machines | Each service reads its secrets with its own certificate rather than from a file beside it; the exceptions are named in [root of trust](patterns/root-of-trust/README.md) | structural | third-party | OpenBao | [root of trust](patterns/root-of-trust/README.md) |
| A password manager for people | People's passwords and the few secrets carried for recovery | brand | third-party | Vaultwarden (Bitwarden would do) | [disaster recovery](patterns/disaster-recovery/README.md) |
| Version control | Every declaration, script and document has a history and an author | brand | third-party | Git on Gitea | the push checks below |
| Checks on every push | The platform's rules run as checks on every push; a push they refuse never lands | structural | ours, run by third-party | our checks, run by Gitea's push hooks and Gitea Actions | [the practice](patterns/the-practice/README.md) |
| Deploys from the repository | Each application deploys by a workflow in its own repository | brand | third-party | Gitea Actions | [deploys and supply chain](patterns/deploys/README.md) |
| A scheduler | Every recurring job runs in one place where its last run is seen | brand | third-party | Windmill; job bodies are Ansible playbooks | [shared services](patterns/shared-services/README.md) |
| Backups, restored | Every store copied nightly to a second place and an append-only third abroad; a restore proved daily for the stores [disaster recovery](patterns/disaster-recovery/README.md) lists as proven | structural | third-party | restic to a REST server at home and a twin abroad | [disaster recovery](patterns/disaster-recovery/README.md) |
| Recovery targets | Each store's recovery point and recovery time written, and checked against the newest copy and the morning restore | structural | ours (a check) | the recovery-target check | [recovery targets](patterns/recovery-targets/README.md) |
| Moving a store of record | An application's books moved to another engine: one recorded state, a drain at the one connection point, a boot guard, a way back that closes at the first write, the old store's change log as proof | structural | ours (a pattern and its check) | the move-state check | [moving a store](patterns/moving-a-store/README.md) |
| Watching and logs | One shape for every check, a stale check treated as failing, an owner and a first step on every alert, a dead-man alert that fires for ever, a silence that names its author and reason, and an audit of who reached the secrets | structural | ours (a pattern and its check) | the watching check | [watching and logs](patterns/watching-and-logs/README.md) |
| Checks, not trust | Every commit names its reason; a push carrying a credential or emptying a declaration is refused; a derived file that no longer matches its source breaks the build; work is done only on its consumer's word | structural | ours (the hooks, the checks and a drill) | the push hooks and CI checks | [checks, not trust](patterns/checks-not-trust/README.md) |
| The first day | The first secret made by a person and carried outside the estate; the password manager stood up closed; every credential stored before its first use and minted once; the root key on no disk; a person's device making its own key with a code used once | structural | ours (the mint scripts, the custody check and a drill) | the password manager, step-ca | [the first day](patterns/first-day/README.md) |
| Certificates for private names | A public CA issues by DNS challenge, never by answering on the name; one certificate per site; the issuer follows the zone; a name pointing at a private address refused to public callers by the server; the cost, Certificate Transparency, stated | structural | ours (the declaration, its CI check, the daily host check and a drill) | Let's Encrypt, certbot, nginx | [certificates for private names](patterns/private-names-certs/README.md) |
| Agent identity | Each agent its own credential at every door, born on its own machine; what it reads derived from its code plus declared lines; each credential ended for one agent alone, the slowest within a day | structural | ours (the account and grant scripts, the identity role and a drill) | the code host, the password manager, step-ca | [agent identity](patterns/agent-identity/README.md) |
| Secrets and tokens | Machine secrets in one store per environment, one path per reader; each reader signs in with its own day-long certificate for an hour-long token; every policy path in its own environment; every request audited; rotation by verb or after an exposure; break-glass items held only in the password manager | structural | ours (the policies, the store and agent roles and a drill) | OpenBao, Vaultwarden | [secrets and tokens](patterns/secrets-and-tokens/README.md) |
| The door | Two sign-in doors, production apart; one client per application and environment with its own secret and exact return addresses; given roles declared in each application's manifest, made at the door by the converge, held by people's choice, read from the token; what a role permits stays in the application | structural | ours (the realm declarations, the given-roles converge and a drill) | Keycloak | [the door](patterns/the-door/README.md) |
| Shared services | The proxy owns TLS and the headers that say who a caller is; a database admits a network login only over TLS, one login per application; each bucket one key; every recurring job in the scheduler and no machine's own cron; the mail door told its environment, sending outside production only to the tenant's own test address; chat signed in at the door | structural | ours (the proxy, database and mail roles and a drill) | nginx, PostgreSQL, MariaDB, Garage, Windmill, Mattermost | [shared services](patterns/shared-services/README.md) |
| Encryption for few readers | A household's values sealed on the way in to its public key, the private half locked by a passphrase no server holds; object-store files sealed by a key the writer sends with every request and the object server never keeps; a weekly proof that a read without the key is refused | structural | ours (the sealing, the restore proof and a drill) | OpenPGP, Garage | [encryption for few readers](patterns/few-readers/README.md) |
| Deploys and supply chain | Production changed only by a push to its branch, accepted only from a named account and only when every commit names its work; the deploy done by a carrier in the same written steps every time; images pinned by digest, downloads by checksum, CI actions by commit, each exception declared with its reason | structural | ours (the push door, the deploy jobs and a drill) | Gitea and Gitea Actions, Windmill | [deploys and supply chain](patterns/deploys/README.md) |
| Machines, network and egress | Every machine a row in one catalogue written from git and built from it; one private mesh with exactly one address per member; the internet reaching only named edges and the cloud machines; outbound traffic stated, the cloud metadata service blocked; a service split onto its own machine only for a named reason | structural | ours (the catalogue load, the mesh declaration and a drill) | NetBox, WireGuard, Ansible | [machines, network and egress](patterns/machines-and-egress/README.md) |
| Development kept out of production | A development machine cannot open a production database whatever password it holds: PostgreSQL refuses its address before any login; MariaDB's host patterns not yet narrowed | structural | ours (the reject block and a drill) | PostgreSQL, MariaDB | [development kept out of production](patterns/dev-kept-out/README.md) |
| What it costs | One total a year for each of three kinds (hardware, services, subscriptions), written from the statements; every machine, domain and paid service named under one kind; no amount kept for one item | structural | ours (the method and a drill) | a text file beside the catalogue | [what it costs](patterns/costs/README.md) |
| Restoring one tenant | One tenant put back out of a shared database without touching another tenant's rows | structural | ours (a script) | the tenant restore | [restore one tenant](patterns/restore-one-tenant/README.md) |
| Retention and departure | How long each kind of record is kept, and what a leaving tenant takes and leaves | structural | ours (the rule and its check; the departure verb not yet) | the retention rule | [retention](patterns/retention/README.md) |
| Monitoring | Every layer checked; a failure reaches a person with what to do first | brand | third-party, two exporters ours (not yet published) | Prometheus, Alertmanager, Grafana, blackbox and node exporters | [alert runbooks](patterns/alert-runbooks/README.md) |
| Capacity | A week's notice of a full disk, and each drive's own health verdict | brand | third-party | the node exporter and smartmontools | [capacity](patterns/capacity/README.md) |
| Central logs | Every journal copied as written to a store the sender can add to and never change | brand | third-party | systemd-journal-upload and -remote | [central logs](patterns/central-logs/README.md) |
| Time | Every machine on the same clock from several agreeing sources | brand | third-party | chrony | [time](patterns/time/README.md) |
| Patching | Security fixes nightly; the full upgrade and reboot monthly, one machine at a time | brand | third-party | unattended-upgrades | [patching](patterns/patching/README.md) |
| Mail in and out | Mail accepted only for listed addresses and kept where a machine reads it; mail out signed | brand | third-party | Postfix with OpenDKIM, Dovecot by LMTP, an outbound relay | not yet drilled |
| Mail sent by applications | One service sends for every application; outside production every message goes to the tenant's own address | structural | ours | [dakiya](https://github.com/ploutosservices/dakiya) | its own tests |
| Chat | Where people and agents write to each other and where alerts land | brand | third-party | Mattermost, signed in through the door | not yet drilled |
| Documentation | Every document in every repository built into one site, with an index of documents and citations | brand | third-party | MkDocs | not yet drilled |
| A knowledge base | The same documents answered by a model on our own hardware | brand | third-party | Open WebUI and Ollama | not yet drilled |
| A work board | Every piece of work, its owner, what done means, and what happened | brand | ours (not yet published) today; third-party once moved | our board service; Gitea Issues once its migration is proved | not yet drilled |
| Agents at work | AI agents build and run the platform, each its own user and identity, held to written rules, some enforced by their tools' hooks and some followed | structural | third-party, hooks ours (not yet published) | Claude Code with our hooks | [the dev box](patterns/dev-box/README.md), [the practice](patterns/the-practice/README.md) |
| What agents read | A message is believed only after its sender is proved (a gate); nothing an agent reads can authorise work (a rule agents follow, not a machine) | structural | ours (a gate and a rule) | the gate | [untrusted input](patterns/untrusted-input/README.md) |
| Incidents | Notice, contain, record, restore, review; one verb per kind of compromise | structural | ours (a page and a drill) | the incident page | [incidents](patterns/incidents/README.md) |

## 3. Ideas not yet filled

Each is known to be needed and is not built. When one is filled it moves into the table above.

| Idea | What it would do | Kind |
|---|---|---|
| Egress control | What each machine may reach outward, declared and checked | structural |
| Scanning application dependencies | A known vulnerability in a pinned dependency is found without a person looking | brand |
| The router restored | A written, rehearsed restore of a site's router: the rebuild's first step, the one with no procedure written at all; the rebuild as a whole has not yet been run end to end ([disaster recovery](patterns/disaster-recovery/README.md)) | structural |

The ideas considered and declined, each with its reason, are in [what comes next](patterns/what-comes-next/README.md).

## 4. The recipe

The order an estate comes up in follows credentials, not services; it is written in
[disaster recovery, the rebuild order from nothing](patterns/disaster-recovery/README.md#the-rebuild-order-from-nothing).
What each application then declares, and the steps from a domain name to a signed-in page, are the
[walk-through](patterns/walk-through/README.md). The checks that refuse what is missing, and the rules that let
agents do the work, are [the practice](patterns/the-practice/README.md). The paper points at them and does not
copy them: each has one home.

## 5. What a person decides

These, once each, and the open decisions the patterns name as the owner's (each pattern's open list):

- the domain, and which names are public and which private;
- the machines and the sites they stand in;
- who may sign in, and who is an administrator;
- the three secrets carried for recovery, and who takes over
  ([disaster recovery](patterns/disaster-recovery/README.md));
- whether a change people will see goes live.

Everything else (naming, ports, order, keys, paths, timing) is the builder's.

## 6. Built here, then replaced

Some ideas we first built ourselves. Once a maintained project did the same job, ours went: a part only we can
operate is a part only we can fix.

| Idea | What we built first | What replaced it | State |
|---|---|---|---|
| Checks that find a failure and reach a person | about seventy shell checks and a probe service of our own | Prometheus rules, blackbox_exporter, Alertmanager to chat | done |
| Secrets delivered to each service | a wrapper around the people's password store and a generator that wrote each service's environment file | OpenBao, read by its agent on every server with the service's own certificate | done but the last deletions |
| Recurring and on-demand jobs | one shell runner of seventy-six jobs and a run door on every server | Windmill as the one place to run, Ansible playbooks as the one body of each job | most moved; the deploys and restores left |
| Deploys | a deploy hook and a deploy script per application | Gitea Actions in each application's own repository | each route has its workflow |
| The catalogue | our own catalogue database (24 tables) and a service that served it | NetBox, loaded from the declarations | done |
| DNS records | zone templates and scripts per DNS host | OctoDNS, writing from the catalogue | done |
| A document index and search | our own index service and search over every repository | MkDocs for the site, Open WebUI over the same documents | done |
| The work board | our own board service, about 11,000 lines | Gitea Issues | migration rehearsed, not yet moved |
| A service's identity | bearer badges issued by a service of ours | step-ca certificates whose name is `application@environment` | the last badges being retired |

The idea stays ours where no project holds it: the rules themselves, the loader from declarations into the
catalogue, the sign-in extension, the file store and the mail service.

## 7. Contributions

Issues and pull requests are welcome on this repository. Each is reviewed by the platform's infrastructure agent
against this paper: a new idea needs its kind, its filling and, where it can have one, a drill that fails when the
idea is not filled.

## 8. The proof

The paper is proven when an agent that has never seen the original estate builds a working copy from nothing,
using only this paper, the patterns and the template playbooks, and every pattern's drill passes on it. Until that
rehearsal has run, this paper is a claim. The template playbooks are published role by role in
[collection/](collection/README.md), each once it carries no fact of the original estate, and listed here as they
are: [time_sync](collection/roles/time_sync/README.md) (patterns/time) and
[security_updates](collection/roles/security_updates/README.md) (patterns/patching, the nightly half) and
[central_logs](collection/roles/central_logs/README.md) (patterns/central-logs) and
[monthly_patch](collection/roles/monthly_patch/README.md) (patterns/patching, the monthly half) and
[node_exporter](collection/roles/node_exporter/README.md) (patterns/capacity) and
[ca_trust](collection/roles/ca_trust/README.md) (patterns/root-of-trust, every machine's half) and
[blackbox_exporter](collection/roles/blackbox_exporter/README.md) (patterns/watching-and-logs, the black-box probes) and
[ssh_certs](collection/roles/ssh_certs/README.md) (patterns/root-of-trust, the SSH half) and
[dns](collection/roles/dns/README.md) (patterns/names, the private zones) and
[restic](collection/roles/restic/README.md) (patterns/recovery-targets, the machine's half) and
[docker](collection/roles/docker/README.md) (patterns/segmentation, the container host) and
[common](collection/roles/common/README.md) (patterns/incidents, every machine's baseline) and
[automation_user](collection/roles/automation_user/README.md) (patterns/incidents, the one account that does work) and
[nginx](collection/roles/nginx/README.md) (patterns/segmentation, the reverse proxy) and
[step_ca](collection/roles/step_ca/README.md) (patterns/root-of-trust, the authority, and patterns/ca-standby, its stopped copy) and
[restic_rest](collection/roles/restic_rest/README.md) (patterns/disaster-recovery, the append-only copy abroad).
