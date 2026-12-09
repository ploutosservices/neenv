# What comes next, and what is left out

Every idea neenv has considered and not yet written up is listed here, with where it stands. When one is written,
it moves to its own page and leaves this list. When one is declined, it stays here with the reason.

**The order of work, as the owner decided it:** first patching ([written](../patching/README.md); scanning
application dependencies is open there), central logs ([written](../central-logs/README.md)), host firewalls ([written](../segmentation/README.md): segmentation without them, and why a
default-deny firewall on the servers at home was declined), disaster recovery
with succession ([written](../disaster-recovery/README.md)), and a second factor for privileged people
([written](../second-factor/README.md)); then the rest. The guide counts as proven when someone
who wrote none of it rebuilds a working copy from it alone.

## Patterns still to write

None: every pattern this list named is written.

## Enterprise ideas, each with a verdict

A reviewer with no knowledge of this estate read neenv and listed what an enterprise platform has that neenv does
not yet cover. The verdict weighs each against an estate of one decider. *Adopt* means it will be written up as a
pattern with a drill; *consider* means it is open; *declined* means it is not done here, for the reason given.

| Area | Idea | Verdict |
|---|---|---|
| Security | The development machine blocked from production by the machines, not only by credentials | adopt: written, [Development kept out of production](../dev-kept-out/README.md); PostgreSQL refuses the development machines by address, MariaDB's host patterns are still open there |
| Delivery | Build once and promote the same artefact (a version or digest) | declined from neenv: measured on 2026-12-09, none of the 16 deploy workflows in 10 repositories passes an artefact or a digest from one environment to the next; each environment deploys from its own branch and builds on its own machine, and the one framework application among them reads each environment's settings at build time, so one build cannot serve two environments until the application reads them at start. That change is in how an application builds, which is each application owner's practice (as with its schema changes, below), not the foundation's; what the foundation gives instead is in [Deploys and supply chain](../deploys/README.md): a recorded push that names its work, pinned inputs, and a check that production's commit is one staging passed |
| Information | Retention, deletion and a tenant's departure | adopt: written, [Retention and a tenant's departure](../retention/README.md) |
| Security | Per-agent sandboxes beyond the production block | declined: each agent is already its own operating-system user with its own work tree and identity ([The dev box](../dev-box/README.md)) |
| Security | Secret rotation on a schedule (OpenBao leases, dynamic database credentials) | declined: the owner rotates after a leak, all at once on one day, not on a calendar; scheduled rotation broke more than it protected here. Where secrets live and who reads them is in [The root of trust](../root-of-trust/README.md) |
| Security | A hardware token for the CA keys | declined by the owner's ruling: no offline root and no separate custody to remember; the root key is an item in the password manager, written back only to mint an intermediate and removed again ([Disaster recovery](../disaster-recovery/README.md)) |
| Operations | Service objectives (SLOs) | declined: one decider, no contracts that promise an availability figure; the alerts say what is broken and what to do |
| Delivery | Rollback without losing data; expand-then-contract migrations | declined from neenv: how an application changes its own schema is each application owner's practice, not the foundation's |
| Information | Masking data copied to staging | declined by the owner's ruling: developers work against current production data, the outside tenants' included. The cost is stated, not hidden: a development machine holds real tenant data. That is one reason development machines are not log senders, and why keeping them out of production's stores by the machines themselves, not only by credentials, is an adopted idea |
| Capacity | Spares and a replacement plan for the hardware | declined: the hardware is a prototype the owner replaces when funded, and may not replace like for like; what it cannot do meanwhile is listed, and any server is rebuilt from declarations onto whatever machine is next ([Disaster recovery](../disaster-recovery/README.md)) |
| Security | A default-deny host firewall (nftables) on the servers behind the routers | declined: the routers forward three ports, and bind addresses declared per socket and checked daily do the separating without a second list of ports ([why](../segmentation/README.md)); the machines with public addresses keep theirs |
| Security | A cluster of hardware security modules | declined with the hardware token above: no token at all, so no cluster of them (the owner, 2026-12-09) |
| Reliability | Full high availability for every service | declined: a standby for the few single points covers it |
| Delivery | Signed builds and a bill of materials (cosign, SLSA) | declined: pinned inputs and a recorded push give most of the value ([Deploys and supply chain](../deploys/README.md)) |
| Information | Formal frameworks (SOC 2, ISO 27001) | declined until a client asks for one |
| Capacity | Cost tracking | declined per item: the costs are few and fixed, so no amount is kept for one item; one yearly total by kind is kept, checked against the catalogue ([What it costs](../costs/README.md)) |

## Left out of neenv

- **Migrations across tenants.** This estate has none to show; it is written when one happens.
- **What a tenant is promised about its data** (the law that applies, where it is held). That is a promise the firm
  makes to its clients, not a pattern.
