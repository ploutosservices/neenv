# node_exporter

The role behind [patterns/capacity](../../../patterns/capacity/README.md): Prometheus's node_exporter on every
machine, reading both textfile directories (yours, and the one Debian's collectors write pending updates, SMART and
NVMe facts to), with the collectors' timers running and the SMART timer freed of its boot-time disk-name condition
so NVMe-only machines report too.

The exporter serves no credential, but it serves a map of the machine, so it answers only where a scraper lives:
loopback, this machine's addresses inside `node_exporter_trusted_cidrs`, and the tunnel interface. A device LAN, a
container bridge or a public address is outside that set by construction. A machine with no trusted address binds
loopback only and the play says so.

Debian 13 or Ubuntu. It needs the `ansible.utils` collection (for `ipaddr`) on the controller, and nothing from the
rest of this collection; [time_sync](../time_sync/README.md) and [central_logs](../central_logs/README.md) write
their facts into the first textfile directory.

| Variable | Default | What it does |
|---|---|---|
| `node_exporter_trusted_cidrs` | `[]` | the networks whose addresses the exporter may answer on |
| `node_exporter_listen_address` | `""` | one address or name to bind instead (a cloud machine reached by its tunnel name) |
| `node_exporter_wg_interface` | `wg0` | the tunnel interface, trusted by interface rather than by CIDR |
| `node_exporter_port` | `9100` | the port on every bound address |
| `node_exporter_textfile_dirs` | yours, then Debian's collectors' | the directories read for facts |
| `node_exporter_textfile_owner` | `root` | the account allowed to write the first directory |

A bind to a named address is a boot-order dependency: the role orders the exporter after the network, the tunnel
and the local resolver, and spaces its restarts five seconds apart so a late link is recovered from.

Check it on a machine: `ss -ltnp | grep 9100` shows only the chosen addresses, and
`curl -s 127.0.0.1:9100/metrics | grep node_textfile_mtime_seconds` lists every fact file. The pattern's
`drill-capacity.sh` tests the alert rules.
