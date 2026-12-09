# dns

The private half of [patterns/names](../../../patterns/names/README.md): Bind9 on every DNS server, primary for
every private zone from the same zone files. No server transfers a zone to another. Each server resolves through
itself, answers recursive questions only from the networks you list, and forwards everything else to public
resolvers.

**The zone files.** Either keep `<zone>.zone` for every zone in `dns_zone_dir` (zone files in git), or set
`dns_zone_render_command` to a command that writes them: it runs once per run on the controller, given an empty
scratch directory as its last argument, so an OctoDNS render from your catalogue lands on every server unchanged.
Every file is checked by `named-checkzone` before it replaces the one in place; a broken file never lands. Give
each file a serial made from its own bytes and a run with no record change copies nothing. A zone dropped from
`dns_zones` keeps its file until it is named in `dns_retired_zone_files`.

**Resolving through itself.** `resolv.conf` names `127.0.0.1`, and NetworkManager, where its unit exists, is told
to leave `resolv.conf` alone. Before Bind9 is installed, the first forwarder answers so the package can be fetched.
Where ufw runs (a cloud server with a default-deny firewall), `:53` is opened to `dns_ufw_sources`.

Debian 13 or Ubuntu. It needs nothing from the rest of the collection; the public zones live at your DNS host.

| Variable | Default | What it does |
|---|---|---|
| `dns_zones` | `[]` (refused) | the private zones every server serves |
| `dns_zone_dir` | `files/zones` beside the playbook | where the controller finds `<zone>.zone` |
| `dns_zone_render_command` | `""` | a controller command that writes the zone files into the directory it is given last; replaces `dns_zone_dir` |
| `dns_retired_zone_files` | `[]` | zone files removed from every server |
| `dns_forwarders` | `1.1.1.1`, `9.9.9.9` | the only resolvers asked about other names |
| `dns_forward_only` | `true` | never fall back to asking the root servers |
| `dns_dnssec_validation` | `auto` | Bind9's `dnssec-validation` |
| `dns_recursion_clients` | `127.0.0.1` | who may ask a recursive question: loopback and your private networks |
| `dns_resolve_locally` | `true` | `resolv.conf` names the local Bind9 |
| `dns_ufw_sources` | the three private ranges | where ufw runs, who may reach `:53` |

Check it on a server: `dig @127.0.0.1 <name in a zone>` answers with the `aa` flag, `dig @127.0.0.1 example.org`
answers through the forwarders, and the same question from an address outside `dns_recursion_clients` is refused.
