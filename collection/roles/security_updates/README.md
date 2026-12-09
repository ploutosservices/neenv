# security_updates

The nightly half of [patterns/patching](../../../patterns/patching/README.md): `unattended-upgrades` installs
packages from the security pockets only (Debian's and Ubuntu's `-security`), from apt's own timers, and never
reboots. A security kernel installs and waits; `/var/run/reboot-required` says so. The full upgrade and the reboot
are the pattern's monthly job, one machine at a time: [monthly_patch](../monthly_patch/README.md).

Debian 13 or Ubuntu. It needs nothing from the rest of the collection.

| Variable | Default | What it does |
|---|---|---|
| `security_updates_skip` | `false` | a machine patched some other way; declare it and say why |
| `security_updates_origins` | the Debian and Ubuntu security pockets, by `${distro_codename}` | where updates may come from |
| `security_updates_blacklist` | empty | packages never upgraded unattended; the kernel is deliberately not one |
| `security_updates_autoclean_days` | `7` | days between apt cache cleanings |

`Origins-Pattern` takes `key=value` pairs only. The older `Allowed-Origins` form in an `Origins-Pattern` block
makes `unattended-upgrade` crash while parsing, and nothing reports it, so the role's last step reads the file
with `unattended-upgrade --dry-run --debug` and fails the run if it cannot.

Check it on a machine: `systemctl list-timers 'apt-daily*'` shows both timers, and
`/var/log/unattended-upgrades/unattended-upgrades.log` shows each night's run.
