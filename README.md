<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="mark/neenv.svg"><img src="mark/neenv-dark.svg" width="112" alt="neenv's mark: a stepped stone foundation under the ground line, two walls rising from it, open above"></picture></p>

# neenv

*Neenv* (नींव) is a foundation: the ground prepared before any wall goes up. A door, a file store or a mail
service cannot stand on raw ground. Each needs the same things to be true first: machines that answer, names
that resolve, certificates that every machine trusts, a place to keep secrets, someone watching.

**[The technical paper](PAPER.md)** lists every idea the platform rests on, whether each is structural or a
brand choice, what fills it (a maintained project, our own code, or nothing yet), and how to prove a copy works.

This repository is not software. Neenv is not a product to install. It is the list of what must already be
true on a platform before the applications on it can stand, and what each layer carries for them. Most layers
are commodity parts; where no maintained project does the job, the part is our own code, and the table says so.

## What stands on it

| | Project | What it is | What it needs from neenv |
|---|---|---|---|
| <picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/ploutosservices/dvar/main/mark/dvar.svg"><img src="https://raw.githubusercontent.com/ploutosservices/dvar/main/mark/dvar-dark.svg" width="28" alt="dvar's mark"></picture> | [dvar](https://github.com/ploutosservices/dvar) | the front door several applications share: one sign-in | every layer below; it is the first structure on the ground |
| <picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/ploutosservices/chowkidar/HEAD/themes/chowkidar/login/resources/img/chowkidar-v2.svg"><img src="https://raw.githubusercontent.com/ploutosservices/chowkidar/HEAD/themes/chowkidar/login/resources/img/chowkidar-dark-v1.svg" width="28" alt="chowkidar's mark"></picture> | [chowkidar](https://github.com/ploutosservices/chowkidar) | the guard inside dvar's sign-in server | what dvar needs |
| <picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/ploutosservices/bhandara/main/mark/bhandara.svg"><img src="https://raw.githubusercontent.com/ploutosservices/bhandara/main/mark/bhandara-dark.svg" width="28" alt="bhandara's mark"></picture> | [bhandara](https://github.com/ploutosservices/bhandara) | a file store that every application keeps its files in | PostgreSQL, an S3-style store, certificates, names |
| <picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/ploutosservices/dakiya/main/mark/dakiya.svg"><img src="https://raw.githubusercontent.com/ploutosservices/dakiya/main/mark/dakiya-dark.svg" width="28" alt="dakiya's mark"></picture> | [dakiya](https://github.com/ploutosservices/dakiya) | one mail-sending service for every application | PostgreSQL, certificates, names, a secret store |

Anything built later stands on the same ground. Nothing in this table can exist without it.

## The layers

Every feature the platform needs, and what provides it. **Third-party** means a maintained project anyone can run
without us; **ours** means code written here, used only where no such project does the job, and published where
others can use it (the projects above). The right-hand column is what we run; any part that does the same job
will do.

| Layer | What it carries | Third-party or ours | What we run |
|---|---|---|---|
| **Machines and power** | Servers that stay up, and a UPS under each one that shuts it down cleanly when the battery runs low. | Third-party | [Debian](https://www.debian.org/) on bare metal, no virtual machines; [NUT](https://networkupstools.org/) watches each UPS  |
| **The network** | A private network joining every site and every device, so a phone away from home reaches a service as if it were at home. | Third-party | [WireGuard](https://www.wireguard.com/), a full mesh between the sites; [Tailscale](https://tailscale.com/) as a second road where no port can be opened inward  |
| **DNS** | A name for every service. A name is how a person finds a service, and how the door knows where to send them back. | Third-party | [Bind9](https://www.isc.org/bind/) on several servers for private names; [Cloudflare](https://www.cloudflare.com/) for public ones; [OctoDNS](https://github.com/octodns/octodns) writes both from files in git  |
| **A catalogue** | One list of every machine, service, name and address, which the other layers read instead of keeping their own copies. | Third-party, loaded by ours | [NetBox](https://netbox.dev/), loaded from files in git; [Ansible](https://www.ansible.com/) reads its machines from it  |
| **Declarations into the catalogue** | Each application declares, in its own repository, what it needs: names, ports, secrets, jobs. One loader reads every declaration into the catalogue and refuses one that is missing or collides; every configuration is then generated from the catalogue. | Ours | `netbox-load.py` and the manifest format |
| **A certificate authority** | One root that every machine trusts. A browser trusts the door, the door trusts a service's back channel, and the proxy trusts a service's certificate, all because of that root. | Third-party | [step-ca](https://smallstep.com/docs/step-ca/), with ACME for servers and SCEP for phones; the root is limited to our own names (pattern below)  |
| **A reverse proxy** | Holds TLS for every name. It verifies a calling service's certificate and tells the service behind it who is calling. | Third-party | [nginx](https://nginx.org/)  |
| **PostgreSQL** | Holds the state of the door and of the services that serve other services. | Third-party | [PostgreSQL](https://www.postgresql.org/); [MariaDB](https://mariadb.org/) for the older applications  |
| **An object store** | Files kept as objects, encrypted with a key the store never sees. | Third-party | [Garage](https://garagehq.deuxfleurs.fr/) (S3-compatible), with customer-supplied keys  |
| **A file store for applications** | One place every application keeps its files, each file held by the applications that use it and removed only when none does, with one identity per application and environment. | Ours | [bhandara](https://github.com/ploutosservices/bhandara), on the object store and PostgreSQL |
| **A public domain** | The door's address: the one place a stranger is sent to sign in. | Third-party | [Keycloak](https://www.keycloak.org/) behind the door's public name  |
| **Sign-in for people** | One sign-in for every application: a person comes in through a provider they already have, or a passkey, and their own device's certificate raises them to the higher level an administrator needs. | Third-party, with an extension of ours | Keycloak, with [chowkidar](https://github.com/ploutosservices/chowkidar) inside it; [dvar](https://github.com/ploutosservices/dvar) is the door they make together |
| **A scheduler** | Every recurring job (backups, checks, renewals) runs in one place, where its last run can be seen. | Third-party | [Windmill](https://www.windmill.dev/); its jobs live in git  |
| **Backups** | Every store copied each night to a second place and a third, off site, and a restore proved on a schedule rather than assumed. | Third-party | [restic](https://restic.net/) to a [REST server](https://github.com/restic/rest-server) at home and an append-only twin abroad; a nightly job restores and checks  |
| **Monitoring** | Every layer and every service is checked, and a failure reaches a person. | Third-party, with two exporters of ours | [Prometheus](https://prometheus.io/), [Alertmanager](https://prometheus.io/docs/alerting/latest/alertmanager/) and [Grafana](https://grafana.com/), with the [blackbox](https://github.com/prometheus/blackbox_exporter) and [node exporters](https://github.com/prometheus/node_exporter); alerts land in [Mattermost](https://mattermost.com/) and by email  |
| **Logs** | Every server's journal copied, as it is written, to one store the sender can add to and never change. | Third-party | [systemd-journal-upload](https://www.freedesktop.org/software/systemd/man/latest/systemd-journal-upload.service.html) and [systemd-journal-remote](https://www.freedesktop.org/software/systemd/man/latest/systemd-journal-remote.service.html) ([pattern](patterns/central-logs/README.md)) |
| **Time** | Every machine keeps the same clock from several agreeing sources. | Third-party | [chrony](https://chrony-project.org/) ([pattern](patterns/time/README.md)) |
| **Patching** | Security fixes go in every night; the full upgrade and reboot once a month, one machine at a time. | Third-party | Debian's [unattended-upgrades](https://wiki.debian.org/UnattendedUpgrades) ([pattern](patterns/patching/README.md)) |
| **Mail** | Mail in for a named list of addresses, kept where a machine reads it; mail out signed so it is not taken for spam. | Third-party | [Postfix](https://www.postfix.org/) at the edge accepting only the listed addresses, with [OpenDKIM](http://www.opendkim.org/); [Dovecot](https://www.dovecot.org/) stores what arrives (LMTP into Maildir, read by machines, no IMAP served); outgoing mail through [Google Workspace](https://workspace.google.com/)  |
| **Mail sent by applications** | One service that sends mail for every application, so none holds its own mail credentials; outside production every message goes to the tenant's own address, never the addressee. | Ours | [dakiya](https://github.com/ploutosservices/dakiya), sending through the edge above |
| **Chat** | Where people and agents write to each other, and where alerts and job results are posted. | Third-party | Mattermost, signed in through the door  |
| **A secret store** | Passwords and keys live in one store, never in a file beside the service that uses them. | Third-party | [OpenBao](https://openbao.org/) for machines (each reads with its own certificate); [Vaultwarden](https://github.com/dani-garcia/vaultwarden) for people  |
| **Configuration and code** | Every machine is built from text, so a lost one is rebuilt rather than repaired. | Third-party, with push checks of ours | Ansible from [Gitea](https://about.gitea.com/); [Gitea Actions](https://docs.gitea.com/usage/actions/overview) runs the checks and the deploys  |
| **Policy checks** | The platform's rules written as checks that run on every push, and drills that prove each check can fail. A push the rules refuse never lands. | Ours, run by third-party | our checks and drills, run by Gitea Actions and Gitea's push hooks |
| **Documentation** | Every document in every repository built into one searchable site, with an index of documents and of which document cites which. | Third-party | [MkDocs](https://www.mkdocs.org/), rebuilt every 15 minutes by the scheduler |
| **A knowledge base and local models** | The same documents loaded where a person or an agent can ask questions of them, answered by a model that runs on our own hardware. | Third-party | [Open WebUI](https://openwebui.com/) and [Ollama](https://ollama.com/) on a GPU machine |
| **A work board** | Every piece of work, who owns it, what done means, and the record of what happened. | Ours today; third-party next | our board service today; [Gitea Issues](https://docs.gitea.com/usage/issue-pull-request-templates) once its migration has been proved twice |
| **Agents at work** | AI agents build and run the platform beside people, each its own user and identity, held to written rules that their tools enforce. | Third-party, with hooks of ours | [Claude Code](https://www.anthropic.com/claude-code), its hooks ours ([the practice](patterns/the-practice/README.md), [the dev box](patterns/dev-box/README.md)) |

### Built here, then replaced

Some ideas we first built ourselves and replaced once a maintained project did the same job. What each was, and
what took its place, is in [the technical paper](PAPER.md#6-built-here-then-replaced).

## Before building on it

Check that each of these is true first:

- [ ] machines with power protection, and a network joining them;
- [ ] a private network every device can join;
- [ ] DNS for every name the services answer to;
- [ ] a certificate authority whose root every machine trusts;
- [ ] a reverse proxy holding TLS for those names;
- [ ] PostgreSQL and an object store;
- [ ] a public domain for the door;
- [ ] a scheduler, backups that are restored on a schedule, monitoring and a secret store.

For a trial, [dvar's demo](https://github.com/ploutosservices/dvar#2-try-it) prepares a small neenv for you: a
throwaway certificate authority, nginx, PostgreSQL, an S3 store and a mail sink, in one compose file you can
read in one sitting.

## Patterns

How one layer is built well, with drills you can run yourself:

- [A root certificate limited to your own names](patterns/constrained-root/README.md). The certificate
  authority's root vouches only for your private names, so a stolen key cannot forge anyone else's website. It
  covers moving an existing root to it without re-issuing a key.
- [The root of trust](patterns/root-of-trust/README.md). Who signs what, where each key is kept, how the root
  is replaced, and how a certificate is taken back.
- [Names, public and private](patterns/names/README.md). Every name in git, resolvable anywhere, answered only to
  the private network when it is private.
- [Tenants](patterns/tenants/README.md). One declaration of each tenant's names, an edge that tells applications
  which tenant a request is for, and each application deciding who enters.
- [Many tenants' sites from one content system](patterns/cms-tenant/README.md). One installation for every
  tenant, with the edge and the sign-in keeping them apart.
- [Environments](patterns/environments/README.md). Development, staging and production from one declaration, and
  a check that fails on anything two of them share by accident.
- [The dev box](patterns/dev-box/README.md). One person and several AI agents on one machine, each its own user
  and identity, the auditor walled off.
- [Patching](patterns/patching/README.md). Security fixes go in by themselves every night; the full upgrade and
  the reboot once a month, one machine at a time; an alert when either one is stuck.
- [Central logs](patterns/central-logs/README.md). Every server's journal copied, as it is written, to one store
  the sender can add to and never change, through a door that admits only log senders.
- [Segmentation without host firewalls](patterns/segmentation/README.md). One door per site, bind addresses
  declared per socket, the proxy's fence and the mesh's keys, and a daily check that the machines match; why a
  default-deny firewall on the servers at home was declined.
- [Disaster recovery, with succession](patterns/disaster-recovery/README.md). Two copies a night, one abroad and
  append-only; a restore proved every day; the three secrets that must be carried, who takes over, and the order an
  estate comes back in.
- [A second factor for privileged people](patterns/second-factor/README.md). An administrator's own machine is
  the second factor at the door; where a second factor is not yet checked, said plainly.
- [Time](patterns/time/README.md). Every machine keeps the same clock from several agreeing sources, one
  authenticated, and an alert when one cannot.
- [Capacity](patterns/capacity/README.md). A week's notice of a full disk, and each drive's own verdict on its
  health and wear.
- [A runbook per alert](patterns/alert-runbooks/README.md). Every alert says what a person does first, and a
  check refuses one that does not.
- [Incidents](patterns/incidents/README.md). One page: notice, contain, record, restore, review, and the verb for
  each kind of compromise: a lost device, a leaked token, an agent, the root of trust.
- [What agents read](patterns/untrusted-input/README.md). A message is believed only after its sender is proved;
  a refused body is never shown; a shown body sits inside a fence it cannot close; and nothing an agent reads can
  authorise work.
- [A standby for the CA](patterns/ca-standby/README.md). Yesterday's copy of the certificate authority in the other
  site, stopped and without its key password; one command fences the old one, unlocks the copy and proves it.
- [Recovery targets](patterns/recovery-targets/README.md). Each store's recovery point and recovery time written
  beside its schedule, and a check that refuses a store with none, a point the schedule cannot meet, a stale copy
  and a slow restore.
- [Moving a store of record](patterns/moving-a-store/README.md). An application's books moved to another engine
  with no replica: one recorded state, writes closed at the one connection point, every row compared, a boot guard
  in every service, and the cheap way back closed at the first write.
- [Watching and logs](patterns/watching-and-logs/README.md). Every check in one shape and judged stale when it
  stops, every alert with an owner and a first step, a dead-man alert, silences with reasons, and an audit of who
  reached the secrets.
- [Checks, not trust](patterns/checks-not-trust/README.md). Work judged where it lands: the push refuses a commit
  with no reason, a credential or a quiet wipe; the build refuses what no longer matches its source; and work is
  done only when its consumer says so.
- [The first day](patterns/first-day/README.md). The first secret, the root key and the first administrator's
  device, in the order they must exist: each credential stored before it is used, the root key on no disk, and a
  device that makes its own key.
- [Certificates for private names](patterns/private-names-certs/README.md). A private site with a publicly trusted
  certificate, issued by DNS challenge; the server, not the address, keeps the internet out; and the cost: every
  name is in public Certificate Transparency logs.
- [Agent identity](patterns/agent-identity/README.md). Each agent its own account, key and day-long certificate
  at every door, what it may read derived from its code, and how one agent is cut off without touching another.
- [Secrets and tokens](patterns/secrets-and-tokens/README.md). Machine secrets in one store per environment, one
  path per reader, read with the reader's own certificate for an hour-long token, every request audited, and how
  secrets are rotated and broken glass is kept.
- [The door](patterns/the-door/README.md). Two sign-in doors with production apart, a client per application and
  environment with exact return addresses, and the roles one person gives another declared by each application
  and made at the door.
- [Shared services](patterns/shared-services/README.md). The layers every application uses, each owning one
  promise: the proxy owns TLS and the caller's identity headers, databases take network logins only over TLS,
  each bucket has one key, the scheduler runs every job, the mail door knows its environment, chat signs in at the door.
- [Encryption for few readers](patterns/few-readers/README.md). Records the store cannot read: a household's
  values sealed to its public key with the private half opened only in a person's browser, and object-store files
  sealed with a key the object server never keeps.
- [Deploys and supply chain](patterns/deploys/README.md). Production changed only by a recorded push that names
  its work, deployed by the same written steps every time, and what a deploy pulls from outside fixed by content:
  an image by digest, a download by checksum, a CI action by commit.
- [Machines, network and egress](patterns/machines-and-egress/README.md). Every machine a row in one catalogue and
  built from it, one private mesh with an address of its own for each member, the internet reaching only named
  edges, what leaves stated plainly, and a machine of its own for a service only for a reason that can be named.
- [Development kept out of production](patterns/dev-kept-out/README.md). A development machine refused by a
  production database by its address, before any password is looked at, so a production password copied there opens
  nothing; and a check that refuses a wide account or a refusal that comes too late.
- [What it costs](patterns/costs/README.md). One total a year for each kind of cost, written from the statements,
  with every machine, domain and paid service named under a kind and checked against the catalogue; no amount kept
  for one item.
- [Restoring one tenant](patterns/restore-one-tenant/README.md). One tenant put back from last week's backup
  out of a database the tenants share, with proof before anyone applies it that no other tenant's row changed.
- [Retention and a tenant's departure](patterns/retention/README.md). Three periods decided beforehand: the
  tenant's export by day 30, its live data deleted by day 60, and how long backup copies outlive it.
- [Walk-through](patterns/walk-through/README.md). One new tenant, from a domain name to a signed-in page.
- [The practice](patterns/the-practice/README.md). The written rules that let agents build and run it.
- [What comes next, and what is left out](patterns/what-comes-next/README.md). Every idea considered and not yet
  written up, with where it stands, and each one declined with its reason.

### What a drill's exit code means

Every drill answers the same way, so a script can run them all:

| Exit | Run without `ARM` | Run with `ARM=<name>` (one fix removed on purpose) |
|---|---|---|
| 0 | every check passed | exactly the checks that arm should break failed, and no others |
| 1 | a check failed | the arm did not break what it should, or broke something else: the drill cannot tell |
| 2 | it could not run: a missing tool, an unknown arm, a setup step that failed | the same |

An arm run that exits 0 is the proof that each check can fail. A check that never fails proves nothing. Some drills
carry their arms inside one command instead: `drill-environments.sh selftest`, the practice's
`drill-done.sh selftest`, the `rules` mode of the patching, central-logs and time drills, `drill-capacity.sh`, and
`drill-untrusted-input.sh gate`, `drill-ca-standby.sh` and `drill-tenant-restore.sh` run one passing case and several broken ones, and exit 0 only when each comes out
as it must.

## Licence

Apache-2.0. Copyright 2026 Ploutos Services LLC.
