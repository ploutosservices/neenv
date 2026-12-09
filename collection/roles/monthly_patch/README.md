# monthly_patch

The monthly half of [patterns/patching](../../../patterns/patching/README.md): the full upgrade and, when one is
needed, the reboot, on the first Sunday of the month, one machine per schedule slot, refused on a machine that is
already unwell. The nightly security updates are [security_updates](../security_updates/README.md).

Debian 13 or Ubuntu. It needs nothing from the rest of the collection.

The role installs one tool, `patch-upgrade`, with two verbs. `preflight` reads only: exit 0 is due and fit, exit 10
is "not the first Sunday, nothing judged", exit 1 is a refusal whose reason is the last line on stderr. `run` does
the upgrade and the reboot. A machine is refused when a service meant to stay up has failed, when `nginx -t` fails,
or when a container reports unhealthy. A failed oneshot started by a timer is named, not a stop; its next run decides.

Schedule `tasks_from: run` every Sunday, each machine in its own slot, the slots further apart than a reboot takes
([example/patch-monthly.yml](../../example/patch-monthly.yml)). The day gate is inside the tool, because cron's
"days 1-7 and Sunday" means "or" in most implementations. `run.yml` judges while connected, then starts the upgrade
as the transient unit `patch-upgrade.service` and leaves: the upgrade restarts ssh and docker, and may stop the
scheduler worker the play runs in. The reboot is scheduled five seconds out, so the run's verdict reaches the
journal first.

| Variable | Default | What it does |
|---|---|---|
| `monthly_patch_skip` | `false` | a machine patched some other way; declare it and say why |
| `monthly_patch_tool` | `/usr/local/sbin/patch-upgrade` | where the tool is installed |
| `monthly_patch_drain_compose` | empty | a docker compose file whose services stop gracefully before the upgrade (a scheduler's workers) |
| `monthly_patch_drain_keep` | `db` | services of that project that stay up |
| `monthly_patch_drain_grace` | `1800` | seconds a running job may take to finish; longer than your longest job |
| `patch_force` | `false` | `run.yml` only: skip the first-Sunday gate, for a drill; the journal says so |

Check it on a machine: `patch-upgrade preflight; echo $?` reads 10 on any day after the 7th, and
`journalctl -u patch-upgrade` holds the last run. Alert on a failed `patch-upgrade.service` and on the pattern's
`RebootPending`.
