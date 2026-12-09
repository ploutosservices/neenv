# restic

The machine's half of [patterns/recovery-targets](../../../patterns/recovery-targets/README.md): restic on a machine
that backs up, copies or restores, ready for the jobs your scheduler runs. It places one password file per
repository the machine touches and initialises the repositories this machine owns. It runs no backup itself.

**Passwords.** Each entry of `restic_repos` names a file and the item in your password manager that holds its
password. The controller reads each one with `restic_password_command` and the machine gets
`<restic_dir>/<file>.pass`, owned by the backup account, mode `0400`, in a directory only that account can open.
Nothing is logged. A job then runs `restic` with `RESTIC_PASSWORD_FILE` pointing at its file.

**Initialising.** `restic_init` lists the repositories this machine creates when they have no `config` yet. Name a
repository on one machine only, the one that produces into it, so two machines never race an init. A repository
that already exists is left alone.

**A NAS.** A NAS that cannot run your distribution's dynamically linked restic can be given upstream's static
release: set `restic_static_binary` on the machine that drives the NAS and it keeps the checksum-pinned binary at
`<restic_dir>/<restic_static_name>` for a job to copy across.

Debian 13 or Ubuntu. On the controller: your password manager's CLI.

| Variable | Default | What it does |
|---|---|---|
| `restic_owner` | `automation` | the account the backup jobs run as |
| `restic_dir` | `/etc/restic` | where the password files go |
| `restic_password_command` | `""` | a controller command printing the password of the item named as its last argument; refused while empty if `restic_repos` is not |
| `restic_repos` | `[]` | `{file, item}`: one password file each |
| `restic_init` | `[]` | `{path, file}`: repositories this machine creates when absent, and the password file each uses |
| `restic_static_binary` | `false` | keep upstream's static restic for a NAS |
| `restic_static_name`, `restic_static_version`, `restic_static_sha256` | `restic-static`, `0.20.0`, its digest | the static binary |

Check it on a machine: as the backup account, `RESTIC_REPOSITORY=<repo> RESTIC_PASSWORD_FILE=/etc/restic/<file>.pass
restic snapshots --latest 1` lists the newest snapshot.
