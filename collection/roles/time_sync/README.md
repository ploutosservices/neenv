# time_sync

The role behind [patterns/time](../../../patterns/time/README.md): chrony on every machine, asking three
NTS-authenticated servers from three operators and a public pool, moving the clock only when two sources agree,
and writing chrony's own offset for node_exporter every minute so the pattern's alert rules can judge it.

Debian 13 or Ubuntu. It needs nothing from the rest of the collection.

| Variable | Default | What it does |
|---|---|---|
| `time_sync_skip` | `false` | a machine that keeps its own time service; declare it and say why |
| `time_sync_servers` | Cloudflare, Netnod, PTB, each `iburst nts` | the authenticated sources |
| `time_sync_pools` | `2.debian.pool.ntp.org`, `maxsources 2` | the plain sources, which also set the clock before the first NTS handshake |
| `time_sync_minsources` | `2` | how many sources must agree before the clock moves |
| `time_sync_textfile_dir` | `/var/lib/prometheus/node_exporter` | where the facts go; empty writes none |

Do not mix servers that smear leap seconds with servers that step them: around a leap they disagree by up to half
a second.

Check it on a machine: `chronyc -N authdata` shows the NTS sources with a non-zero key length, and
`chronyc tracking` shows the offset. The pattern's `drill-time.sh` tests the alert rules.
