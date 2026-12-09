# nginx

The reverse proxy of [patterns/segmentation](../../../patterns/segmentation/README.md): one nginx per edge machine,
holding TLS for every name it serves and telling the service behind it who called. It also carries the server's half of
[patterns/private-names-certs](../../../patterns/private-names-certs/README.md): a name that points at a private address
is refused to public callers by the server.

**A vhost exists because a row says so.** `nginx_sites` is the whole list. A row's `hosts` says which machines serve
it; without one, every machine the role runs on does. A vhost no row names is removed at the next run, so retiring a
name means deleting its row. Nobody has to remember the retired names. Files another role owns go in
`nginx_keep_vhosts`.

**An unserved name is refused, on both ports.** The default server answers :80 with a 404 page that shows the name the
visitor typed and nothing else. On :443 it refuses the handshake (`ssl_reject_handshake`). It never sends the caller on
to whichever site happens to sort first.

**The fence is the caller's source address.** A name is served to private sources only (RFC 1918, loopback, and the
row's `extra_allow`) when it ends in one of `nginx_private_suffixes`, when its row says `internal_only`, or when every
address it resolves to is private. The machine looks the names up at each run. A public name pointed at a private
address hides nothing by itself: the router forwards 443 to the edge, and one `--resolve` line reaches the vhost. The
same decision goes upstream as `X-Road: private|public`, so an application never gets told `public` for a name the
fence guards. DNS can change between runs, so add a daily check that resolves the names again.

**Identity by certificate.** A row with `mtls_ca` verifies a client certificate against your CA. The certificate's
subject DN goes to the backend as `X-Client-Identity`, but only when the chain verified. Otherwise the header is sent
empty, so a caller cannot type an identity into a request. `mtls_required`, `mtls_subject` and `mtls_issuer` turn a
missing or wrong certificate into a 403 for backends that cannot read the header. Such a vhost logs in the `identity`
format: verify result, DN and serial on every line. The serial shows a caller that is still presenting a certificate
from before its renewal. `X-Tenant` comes from the row, and nginx overwrites it on every request just as it overwrites
the identity. Both headers mean something only if the application's own port answers nginx alone, so bind it to
loopback.

**A missing certificate stops one name, not the machine.** nginx refuses to load a configuration that names a missing
certificate. So a name whose certificate is not on the machine yet is rendered HTTP-only for that run: it answers the
ACME challenge and returns 503 to everything else. The run after issuance renders its https. The challenge path is
served on every vhost and on the default server, so a name can get its first certificate before its vhost exists.

**Boot races are retried.** nginx gets a drop-in that restarts it after a failed start. That covers a resolver that is
not up yet, or an address the network has not yet assigned. With `nginx_listen_address` set, the kernel may bind the
address before it exists.

Debian 13 or Ubuntu. Certificates come from elsewhere: certbot's layout under `nginx_cert_dir`, and the CA bundle
`mtls_ca` names. defaults/main.yml describes every row field.

| Variable | Default | What it does |
|---|---|---|
| `nginx_sites` | `[]` | the rows; one vhost each |
| `nginx_keep_vhosts` | `[00-default-refuse]` | files under sites-enabled/ the prune leaves |
| `nginx_private_suffixes` | `[.home.arpa]` | names that are private wherever they appear |
| `nginx_private_sources` | RFC 1918 and loopback | what a fenced name admits |
| `nginx_cert_dir` | `/etc/letsencrypt/live` | `<domain>/fullchain.pem` and `privkey.pem` |
| `nginx_acme_webroot` | `/var/www/acme` | the http-01 challenge directory, one for every vhost |
| `nginx_static_dir`, `nginx_refuse_page_dir` | `/var/www/nginx-static`, `…/no-one-here` | the maintenance page and the 404 page |
| `nginx_listen_address` | `""` | one address to listen on instead of all |

**What the estate's own role does beyond this one.** It runs a second nginx bound only to a private address and splits
the names between the two instances by public or private ruling. A mistake there makes a private name unreachable,
never exposed. It also does these things:

- Admits people by device certificate, from person CAs with revocation lists it fetches and rebuilds.
- Presents a relay identity upstream and proxies to https backends.
- Routes per path through an application's own exposure declaration, and fences single paths on a public name.
- Reads tenants from one list rather than from the row, and rewrites an upstream to loopback where the application
  lives on the same machine.
- Allows the sites' own dynamic public addresses, which it resolves at each run.
- Adds a stream block for the code host's ssh, and NAT on the gateway.
- Uses its own branded 404 and maintenance pages.

Check it on a machine: `nginx -T` lists exactly your rows plus `00-default-refuse`. `curl -k
--resolve undeclared.example:443:<edge address> https://undeclared.example/` fails the handshake. A fenced name answers 403 from a public address.
