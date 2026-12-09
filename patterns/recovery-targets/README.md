# Recovery targets

## The problem

When a store breaks, two questions decide what happens next: how much of it may be lost, and how long it may be
away. Asked for the first time during the outage, they get whatever answer the moment allows. Written beforehand,
per store, they become two numbers a machine can check every day: the **recovery point** (the newest copy may be
no older than this) and the **recovery time** (bringing that copy back may take no longer than this).

A target nobody checks is a wish. A target tighter than the schedule that feeds it can never be met, and nobody
notices until the day it matters. So the pattern is the two numbers, written per store, and a check that refuses a
store with no target, a target the schedule cannot meet, a copy older than its point, and a restore slower than its
time.

These are not service objectives. There is one decider and no contract that promises an availability figure
([declined](../what-comes-next/README.md)). A recovery target is a promise the platform makes to itself about one
store, and the check is what keeps it honest.

## What runs here

**The recovery point is the backup's staleness limit, and it is already checked.** Every store is copied nightly,
and every copy has an alert that fires when its newest good snapshot is older than a limit. That limit *is* the
recovery point, so it is written once, beside the schedule, and the alert reads it. Measured on the day this was
written, over forty copies:

| Copy | Schedule | Recovery point (staleness limit) | Why that number |
|---|---|---|---|
| a store's first copy, at home | nightly | 26 hours | a day, plus two hours for a slow night |
| its twin abroad, copied from the first | nightly, after every first copy has finished | 30 hours | the copy runs after the last first copy, so it is later every day by design |
| a store whose own machine is abroad, pulled home | nightly | 36 hours | the pull waits on a link that drops for hours at a time |
| a router's configuration export | nightly | 26 hours, 50 for one router whose export is known to skip a night | the exception is written beside it, not hidden |
| the weekly integrity check of every repository | weekly | 192 hours | a week, plus a day |

**Two stores carry a closer point than a night.** The sign-in door's database streams to a replica in the other
site, so its point is the replica's lag, seconds in normal running; the nightly copy is the floor beneath it. The
certificate authority has a [cold standby](../ca-standby/README.md) refreshed daily, so its point is a day, like the
rest, and a switch to it loses nothing that a day's certificates did not already outlive.

**The recovery time is measured every day, and not yet checked.** A morning job restores the newest copy of every
proven store into an empty scratch database and counts real rows ([Disaster recovery](../disaster-recovery/README.md)).
On the day this was written it restored all of them, one after another on one machine, in 382 seconds. That is the
time to bring back one store's *data* from its copy: minutes, for every store here. A database moved to its next
major version in place was away for 7 to 26 seconds per cluster, which is the time a planned restart costs.

What is not measured is the time to bring back a whole machine, or a whole site, before any data can go onto it.
That depends on the rebuild from declarations, which has not been timed end to end. So a store's recovery time is
written as two parts: the restore, measured daily; and the machine under it, which the target names as unmeasured
until a rebuild has been timed.

## The configuration, with example values

One line per store: its name, its recovery point in hours, its recovery time in seconds, and the interval of the
schedule that feeds it, in hours.

```
# store            point_h  time_s  interval_h
accounts-db        26       900     24
accounts-db-twin   30       900     24
door-db            26       300     24
files              26       3600    24
router-config      26       60      24
```

The measurements the check reads are what the platform already records: each copy's newest snapshot age (the same
number the staleness alert reads) and the duration of each store's leg in the morning restore.

```
# store            age_h  restore_s
accounts-db        5.1    41
accounts-db-twin   3.8    41
door-db            6.0    22
files              4.4    310
router-config      4.0    1
```

## The drill

[`drill-recovery-targets.sh`](drill-recovery-targets.sh) is the check, and it carries its own cases.

```
./drill-recovery-targets.sh check targets.txt measured.txt   # the real check: exit 0 when every store meets its targets
./drill-recovery-targets.sh selftest                          # the check against example files, passing and broken
```

The check refuses, each on its own line:

1. **a store with no target**: measured but not listed;
2. **a target with no measurement**: listed but never measured, so it is not being kept;
3. **a target the schedule cannot meet**: a recovery point shorter than the interval of the schedule that feeds it;
4. **a stale copy**: a newest snapshot older than its recovery point;
5. **a slow restore**: a restore that took longer than its recovery time.

`selftest` runs the check once on the example files above, where it must pass, then once on a copy broken for each
of the five, where exactly that refusal must appear. `ARM=<name>` removes one guard from the check (`nocover`,
`nomeasure`, `noschedule`, `nostale`, `noslow`), and the selftest then reports exactly that one case coming out
wrong. Exit 0 proved, 1 not, 2 could not run.

## What is still open

- **The recovery time is not yet alerted on.** The morning restore records each leg's duration; nothing yet compares
  it with a target. The check above is the comparison, and wiring its output into the alerts is the next step.
- **The machine under the store.** A recovery time that includes rebuilding the machine needs a timed rebuild from
  declarations. Until one is timed, each target says so rather than guessing.
- **The numbers are the owner's.** The points above were chosen as a day plus slack, because every store is copied
  nightly; a store that needs a closer point gets a replica or a more frequent copy, and the check refuses the
  target until the schedule can meet it.
