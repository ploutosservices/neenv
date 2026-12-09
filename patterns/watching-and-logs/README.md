# Watching and logs

## The problem

An estate run by one decider and a few agents has nobody watching a screen. It learns that something is wrong only
from an alert, so the alerting carries the whole weight, and it fails in quiet ways. A check that stops running
looks exactly like a healthy estate. The machine that sends the alerts dies, and the silence that follows reads as
good news. An alert arrives that says what is wrong but not what to do, or arrives with nobody's name on it, and
everyone assumes someone else has it. And an alert that was silenced once for a good reason stays silenced, and
nobody can say afterwards who did it or why.

So the pattern is one shape for every check, a stale check treated as a failing one, an owner and a first step on
every alert, a dead-man alert that fires for ever, a silence that must carry its author and its reason, and an audit
log of who reached the secrets from where.

## What runs here

**One shape for every check.** Anything that is not a standard exporter or a black-box probe reports in four series
written into node_exporter's textfile directory by the timer that runs it: whether each thing checked is healthy, the
reason in words when it is not, when the check last completed, and how often it is meant to run. Two alert rules are
the only judges of it: one fires on a failing thing, and its description is the check's own reason; the other fires
when a check has missed three of its intervals, so a check that stopped is never a quiet estate. Measured here: 60
checks judging 81 things, beside 189 probes.

**Every alert says what to do first.** Each alert carries an `action` annotation, the first command or place to
look, and a check in CI refuses a rule without one ([A runbook per alert](../alert-runbooks/README.md)). Measured
here: 50 alert rules, every one with an action.

**Every alert reaches an owner.** An alert's `owner` label names whoever's fix turns it green, and Alertmanager
routes by it, one receiver per owner, every post headed with its owner. A check writes the owner into its own
series, so a check's alert carries it without the rule naming it. A rule with no owner falls to the route's default
receiver and says so in its header, so nothing is posted to nobody. A standing alert is repeated once a day; any
change to it, an alert joining, leaving or resolving, is posted within five minutes.

**The alerting watches itself.** One rule fires for ever. Prometheus sends it every minute to both Alertmanagers, one
at each site; a member that has not heard it for four minutes resolves it, and that resolution is the post
"Prometheus has gone silent". It also goes by e-mail through a route that does not depend on the site that might be
down. A second rule fires when the two Alertmanagers answer but stop hearing each other.

**A notice is not an alert, and a drill is posted nowhere.** Something that happened and went right goes to a
household channel with no resolve; a drill's alert goes to a receiver with no configuration, so Alertmanager's API
still shows it was taken while nobody is paged.

**A silence carries its author and its reason.** An alert that is understood and cannot be fixed yet is silenced, not
ignored, and the silence names who set it and what they measured. Each agent's session also lists the firing alerts
it owns that nobody has silenced, once per session, and asks for a fix or a silence with a reason. Measured here: 13
active silences, every one with an author and a comment.

**An audit log of who reached the secrets.** The password vault logs each sign-in with the account and the address
on one line. A check reads that log and raises two alarms: a known account signing in from an address it has never
used (the set of seen pairs grows only when someone says so, so a first sighting is a finding, not a fact), and a
full download of the vault by an account that is neither an agent, nor the owner, nor a named service account.

**What the logs keep, and for how long.** Every production and staging server's journal goes to one central store
([Central logs](../central-logs/README.md)), kept by size, about three months at this estate's rate. Metrics are kept
15 days. What a tenant's own records are kept for, and what happens when the tenant leaves, is
[Retention and a tenant's departure](../retention/README.md); the logs are not a store of tenant records, and an
application that writes a tenant's data into its log is a defect to fix in the application.

## The configuration, with example values

The four series a check writes, one file per check, renamed into place so the exporter never reads half of it:

```
estate_check_ok{check="backups",key="mail",owner="ops"}                 1
estate_check_reason{check="backups",key="mail",owner="ops",reason=""}   1
estate_check_last_run_timestamp_seconds{check="backups",owner="ops"}    1765270000
estate_check_interval_seconds{check="backups",owner="ops"}              3600
```

The two judges:

```yaml
- alert: CheckFailing
  expr: estate_check_ok == 0
  annotations:
    action: "The description holds the check's own reason; open that check's page and fix what it names."
- alert: CheckStale
  expr: time() - estate_check_last_run_timestamp_seconds > 3 * estate_check_interval_seconds
  annotations:
    action: "Find why the check stopped running (its schedule, its machine) and run it once by hand."
```

The dead-man, and the head of the route:

```yaml
- alert: Watchdog
  expr: vector(1)
  labels: {owner: ops, page: offsite}
  annotations:
    action: "Nothing while it fires. When it stops, the Prometheus that sends it is down."

route:
  receiver: ops                  # the default: an alert with no owner still reaches someone
  group_by: [alertname, check, instance]
  group_interval: 5m
  repeat_interval: 24h
  routes:
    - matchers: ['alertname="Watchdog"']
      receiver: deadman
      repeat_interval: 8760h
    - matchers: ['owner="ops"']
      receiver: ops
```

A silence, always with both fields:

```
amtool silence add --author=ops --comment='disk swap booked for Friday; measured 91% and flat' \
  --duration=72h alertname=DiskSpaceLow instance=store1
```

## The drill

[`drill-watching.sh`](drill-watching.sh) reads the live rules and silences and refuses every promise they break.

```
curl -s http://prometheus:9090/api/v1/rules > rules.json
amtool silence query -o json > silences.json
./drill-watching.sh facts rules.json silences.json ops > facts.txt   # ops: the route's default receiver
./drill-watching.sh check facts.txt     # the real check: exit 0 when every promise holds
./drill-watching.sh selftest            # the check against an example, passing and broken
```

The check refuses, each on its own line:

1. **an alert with no first step**: a rule without an `action` annotation;
2. **an alert that reaches nobody**: a rule with no owner while the route has no default receiver;
3. **blind alerting**: no rule that fires for ever;
4. **a check that can stop unnoticed**: checks are judged but no rule fires on a check that stopped running;
5. **a silence with no reason**: an active silence without an author or a comment.

`selftest` runs the check once on the example, where it must pass, then once on a copy broken for each of the
five, where exactly that refusal must appear. `ARM=<name>` removes one guard from the check (`noaction`,
`noowner`, `nodeadman`, `nostale`, `noreason`), and the selftest then reports exactly that one case coming out
wrong. Exit 0 proved, 1 not, 2 could not run. Run against this estate's live rules and silences, the check passes.

## What is still open

- **Per-tenant limits.** The proxy has no rate or connection limit per tenant, so one tenant's flood is every
  tenant's outage. A limit per tenant at the proxy, and an alert when a tenant meets it, is the next part of this
  pattern.
- **The sign-in door's own audit.** The identity server keeps its sign-in events in its own database, but no check
  reads them the way the vault's log is read; a new device or a new address for a privileged person raises nothing
  yet.
- **Logs are not scrubbed.** Nothing checks that an application keeps tenant data out of its log lines; the rule
  above is a rule, not a check.
- **A silence has no ceiling.** Every silence names its reason, but nothing refuses one set for a month; the
  longest here runs 31 days.
