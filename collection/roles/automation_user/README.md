# automation_user

The one account that does work on a server, from [patterns/incidents](../../../patterns/incidents/README.md): every
scheduled job and every configuration run arrives as it, people do not. One account to look at when something
acted, and one set of keys to remove when a key leaks.

**Its keys.** Each private key is a variable from Ansible vault, written with `diff: no` and `no_log`, because a
`--check --diff` run would otherwise print it. Keep the code host's writer and reader on separate keys and separate
accounts there: a collaborator grant SETS the level, so one read grant on a shared account can take write away from
the jobs that push. `authorized_keys` is generated in full, so a key removed from the list leaves the machine, and
`known_hosts` is copied from the controller, so the account never trusts a host on first use.

**Its clones follow origin on a clock.** Each clone in `automation_user_clones` is made or pulled as the account
(never as root, which git refuses as "dubious ownership" wherever sudo does not pass `SUDO_UID`), its read key is
pinned on the repository, and a timer pulls every clone with `--ff-only` every few minutes at a fixed per-machine
offset. A clone somebody edited is refused loudly and left alone. Without the timer a machine's code is as fresh as
its last job, and a machine with no jobs never pulls.

**Groups, declared both ways.** It joins `systemd-journal`, so a volatile journal does not read as an empty one, and
it is removed from `docker`, which is root-equivalent: scripts call `sudo docker` everywhere, one habit instead of a
per-machine question.

Debian 13 or Ubuntu. It needs nothing from the rest of the collection.

| Variable | Default | What it does |
|---|---|---|
| `automation_user_name` | `automation` | the account |
| `automation_user_private_keys` | `[]` | `{file, content}`: keys under `~/.ssh`, mode 0600 |
| `automation_user_authorized_keys` | `[]` | whole lines of `authorized_keys`; the file is generated in full |
| `automation_user_known_hosts_file` | `""` | a controller file copied to `~/.ssh/known_hosts` |
| `automation_user_sudo` | `true` | passwordless sudo, checked by `visudo -cf` before it lands |
| `automation_user_groups` | `[systemd-journal]` | groups it joins |
| `automation_user_forbidden_groups` | `[docker]` | groups it is removed from |
| `automation_user_people` | `[]` | people who join its group and `systemd-journal` |
| `automation_user_clones` | `[]` | `{repo, dest, key}`: clones made, pinned to the read key and followed by the timer |
| `automation_user_pull_calendar` | `*:0/5` | the timer's `OnCalendar` |
| `automation_user_pull_spread` | `240` | seconds of fixed per-machine offset |
| `automation_user_required_files` | `[]` | `{dest, path}`: a file the jobs read, refused when the pull leaves it absent |

**What the estate's own role does beyond this one.** It renders the agents' declared public keys onto one hub
machine, each pinned by a forced command to that agent's own backup directory, and makes those directories. It
writes two credential files for named groups of machines (the mirror job's code-host token and a deploy carrier's
identity, the latter read from the password manager and from a secrets service at run time) and withdraws each file
wherever its group does not list the machine. Those belong to services this collection does not publish.

Check it on a machine: `sudo -u automation git -C <dest> pull --ff-only` succeeds with no credential named,
`systemctl list-timers config-pull.timer` shows the next run, and `id automation` lists no `docker`.
