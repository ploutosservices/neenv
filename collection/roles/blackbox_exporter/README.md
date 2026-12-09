# blackbox_exporter

The black-box half of [patterns/watching-and-logs](../../../patterns/watching-and-logs/README.md): Prometheus's
blackbox_exporter on each machine that probes, with the modules that say how a probe judges an answer. What is
probed, from which machine and with which owner stays in Prometheus's scrape configuration; this role owns only the
judgement.

A prober answers a scrape with what it found, so it is a map of your doors, and it answers only where a scraper
lives: loopback, this machine's addresses inside `blackbox_trusted_cidrs` (less `blackbox_exclude_addresses`), and
the tunnel interface. A prober nobody can scrape is refused, except on the machine whose own Prometheus scrapes it on
loopback (`blackbox_scraped_locally: true`).

The configuration is placed before the package is installed: the Debian package starts the exporter on install, on
every address, with whatever `/etc/default` holds, and apt keeps a conffile that is already there. So the first start
is already the bound one. Every change is checked by blackbox's own `--config.check` before the restart.

Debian 13 or Ubuntu. It needs the `ansible.utils` collection (for `ipaddr`) on the controller. TLS probes verify
against the system trust store, so a machine that probes your private names needs [ca_trust](../ca_trust/README.md)
first.

| Variable | Default | What it does |
|---|---|---|
| `blackbox_modules` | `http_200`, `tls_cert`, `smtp_starttls_cert` | the modules, by name, written into `/etc/prometheus/blackbox.yml` |
| `blackbox_trusted_cidrs` | `[]` | the networks whose addresses the prober may answer on |
| `blackbox_exclude_addresses` | `[]` | addresses inside those networks that belong to something else here |
| `blackbox_wg_interface` | `wg0` | the tunnel interface, trusted by interface rather than by CIDR |
| `blackbox_scraped_locally` | `false` | `true` where Prometheus scrapes the prober on loopback |
| `blackbox_port` | `9115` | the port on every bound address |
| `blackbox_header_files`, `blackbox_header_files_dir` | `[]`, `/etc/prometheus/blackbox` | header values a module presents (a health token), one file each, `root:prometheus 0640` |

Writing a module: follow no redirect (a 301 is not the answer the check asked), ask over IPv4 first if that is the
family your doors answer on, and anchor a body regex on the top-level key when the body nests the same key deeper
(a dependency's `"status":"ok"` inside a top-level `"status":"error"` must not pass). A door that should refuse is a
module whose only valid status is the refusal (405 for a POST-only door, 403 for a wrong token).

Check it: `ss -ltnp | grep 9115` shows only the chosen addresses, and
`curl -s '127.0.0.1:9115/probe?module=tls_cert&target=<name>:443' | grep probe_success` runs one probe by hand.
