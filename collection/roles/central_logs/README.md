# central_logs

The role behind [patterns/central-logs](../../../patterns/central-logs/README.md): every server streams its journal,
seconds after each entry is written, to one receiver, with the journal's own tools (`systemd-journal-upload` and
`systemd-journal-remote`, one Debian package). The receiver keeps one store, retained by size, and writes for
node_exporter, every 5 minutes, which senders it heard from and how big the store is. The pattern's
`central-logs.yml` holds the alert rules that read those facts.

Debian 13 or Ubuntu. Two things come from elsewhere, and the role does not make them:

- **Each sender's certificate and key,** made on the machine by your CA ([patterns/root-of-trust](../../../patterns/root-of-trust/README.md)),
  the key `0640 root:journal-upload`. The role refuses to configure an uploader whose files are missing.
- **The door:** nginx on the receiver, holding TLS for the store's name and admitting only certificates whose subject
  is a log sender's. The pattern gives its configuration. journal-remote itself listens on loopback in plain HTTP.

| Variable | Default | What it does |
|---|---|---|
| `central_logs_receiver` | `false` | `true` on the one machine that keeps the store |
| `central_logs_name`, `central_logs_url_port` | `logs.home.arpa`, `443` | the door, as senders dial it; the port is written out, because with none journal-upload dials 19532 |
| `central_logs_port` | `8361` | journal-remote's loopback port, behind nginx |
| `central_logs_dir` | `/var/log/journal/remote` | the store |
| `central_logs_max_use`, `central_logs_keep_free` | `200G`, `50G` | retention by size for the whole store, and the disk space it never takes |
| `central_logs_upload_cert`, `central_logs_upload_key` | `/etc/identity/journal-<host>/…` | the sender's certificate (leaf, then intermediate) and key |
| `central_logs_upload_group` | `journal-upload` | the group that may read the key; journal-upload runs as a dynamic user and is given it |
| `central_logs_textfile_dir` | `/var/lib/prometheus/node_exporter` | where the receiver's facts go |
| `central_logs_dropin` | `local` | the name of the systemd drop-ins the role writes |

Retention: check that your systemd's `journal-remote.conf` manual page knows `MaxUse=` and `KeepFree=`. A systemd
that does not ignores them, and the store grows until the disk is full. A new sender's first run sends its whole
local journal, so the store jumps when a machine joins.

Check it: on the receiver, `journalctl -D /var/log/journal/remote _HOSTNAME=<sender> -n 5` shows a sender's latest
lines; on a sender, `journalctl -u systemd-journal-upload` shows each delivery or the reason it failed (a 403 means
its certificate is not a log sender's). The pattern's `drill-central-logs.sh` tests the alert rules.
