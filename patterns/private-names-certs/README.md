# Certificates for private names

## The problem

A site that only the estate's own people use still needs a certificate a browser trusts. There are two ways to
give it one. The estate's own CA can sign it, under a private suffix, and then every device that opens it must
trust the estate's root ([The root of trust](../root-of-trust/README.md)). Or the site can have a name in a public
zone and a certificate from a public CA, which every browser and every phone trusts already, including a guest's
and a client's.

The public way has two traps. The usual way to prove a name to a public CA is to answer on it from the internet
(the HTTP challenge), which a private site cannot do and should not be made to do. And a public certificate is not
private: every certificate a public CA issues is published in Certificate Transparency logs, which anyone can
search, so the name of every private site is public the day its certificate is issued. A third trap is not about
certificates at all: pointing a public name at a private address feels like hiding the site, and it hides nothing
from a caller who already knows the name.

So the pattern is: a public CA issues by **DNS challenge**, proving control of the name by writing a record in
its zone, never by answering on it; one certificate covers one site; each name has the issuer its zone calls for;
a name that resolves to a private address is refused to public callers **by the server**; renewal has its own
clock and an alert three weeks before the end; and the credential that writes the challenge can edit DNS records
and nothing else. The cost, Certificate Transparency, is accepted and written down, not discovered.

## What runs here

**Two issuers, by zone, never both.** A name in a **public** zone gets a Let's Encrypt certificate by DNS
challenge, whatever address it points at. A name under the **private** suffix gets a one-year certificate from the
estate's own CA, by the HTTP challenge on the host that serves it, because that host already answers on the name
and a DNS challenge there would need a key that writes into the private zones, which are static files rendered
from the configuration. A public name is never issued by the estate's CA and a private name is never issued by the
public one.

**The DNS challenge, through the DNS provider's API.** certbot's Cloudflare plugin writes the challenge record and
removes it. The credential is one API token, kept in the password manager and placed by the configuration run, from
that single value, on every host that issues public certificates (five here), because a copy placed by hand on each host
drifted once: one host kept a revoked token and its renewals failed quietly until a certificate neared expiry. The
token may edit DNS records and nothing else; adding a zone needs a different, wider credential. The zones themselves are synced from files in git by a tool that never touches a challenge record, so a sync
and a renewal never fight over one.

**One certificate per site.** A site is a name plus the `www.` in front of it, and nothing else shares its
certificate. This was ruled after two measured failures of shared certificates: a retired name kept coming back
every sixty days as the second name on another site's certificate, because deleting a DNS record cannot take a
name off somebody else's certificate; and a certificate renewing by HTTP challenge carried a name about to move to
another host, so its renewal would have failed weeks after the move and taken TLS off two unrelated sites. Measured
in the declarations on the day this was written: 53 public certificates in the host variables of four of those
hosts, carrying 56 names; none a wildcard.

**The declaration is checked twice.** On every push, CI refuses a declared certificate that spans two sites, a
public one that could be issued by answering on the name, a private one that is not exactly one private name by the
HTTP challenge, a site that names a certificate no host declares, and a site serving a name its certificate does
not cover. Each day, on each of the six hosts that hold certificates from either issuer, a check reads certbot's own renewal files and is red on
any lineage that breaks the same rules, which catches a certificate a person made by hand at a prompt.
The issuing task runs only for a certificate the host and the declaration disagree about, and forces the reissue,
because certbot in non-interactive mode, asked for a lineage whose names are unchanged, exits 0 having done nothing
and would leave an old renewal method in place for ever.

**A private address hides nothing; the server refuses.** Of the 56 names on public certificates, 16 resolve
publicly to a private address, so they are reachable only from inside. That is not what keeps them private. The
router forwards port 443 to the proxy whole, and the proxy serves any name it has a site for, so a caller who sends
the name to the router's public address reaches it whatever the DNS record says. Measured once, before the guard
existed: three internal sites, one a sign-in mock that let anybody in, answered the internet that way. So every site
whose name resolves to a private address, or is declared internal, carries a source-address guard: private ranges
are allowed, the estate's own public addresses are allowed where a site serves both locations, and everything else
is refused. The address class is resolved when the configuration runs, so a check that re-measures it is needed
too.

**Renewal has its own clock.** certbot writes a renewal file for every certificate and the packaged timer renews
it at thirty days before the end; a certificate made without one is a copy, and a copy is a future outage. A probe
of every served certificate alerts at twenty-one days, which means renewal has been failing for over a week. A
reissued certificate reloads the proxy; without that, the new file sits on disk while the old one is served until
it expires.

**The cost, stated.** Every name on a public certificate is in Certificate Transparency logs, and the 16 private
ones are also in public DNS with their private addresses. The estate accepts that: what a name reveals is that a
service exists and roughly what it is, not a way in. A name whose existence must not be known gets a private-suffix
name and the estate's CA, and gives up being trusted by devices that do not carry the estate's root. A wildcard
certificate would keep individual names out of the logs, but one key would then serve every site that uses it; it
is not used here. No address is given to the public CA on registration, so its expiry mail reaches nobody; the
probe above is the warning.

## The configuration, with example values

The declaration, per host:

```yaml
site_certs:
  - reports.example.org                     # one name
  - name: example.org                       # a site: the name and its www
    domains: [example.org, www.example.org]
```

The issuing command the configuration runs for a declared site the host does not yet hold correctly:

```
certbot certonly --non-interactive --agree-tos --register-unsafely-without-email \
  --dns-cloudflare --dns-cloudflare-credentials /etc/letsencrypt/cloudflare.ini \
  --dns-cloudflare-propagation-seconds 30 --key-type ecdsa --force-renewal \
  --cert-name example.org -d example.org -d www.example.org
```

The guard on a private site (nginx):

```nginx
server {
    server_name reports.example.org;
    allow 10.0.0.0/8;
    allow 172.16.0.0/12;
    allow 192.168.0.0/16;
    allow 127.0.0.0/8;
    allow 198.51.100.7;          # the other location's public address, only where a site serves both
    deny  all;
}
```

The expiry alert (Prometheus, from the blackbox exporter):

```yaml
- alert: ProbeCertExpiring
  expr: (probe_ssl_earliest_cert_expiry{job="cert_expiry"} - time()) < 21 * 86400
```

## The drill

[`drill-private-certs.sh`](drill-private-certs.sh) reads certbot's own files on a host, then checks those with the
lines you append from your zones, a request from outside and your DNS provider. Put every host's lines and the
appended ones into one file: the name, guard and token lines are for the whole estate, not one host.

```
sudo ./drill-private-certs.sh facts /etc/letsencrypt > facts.txt      # on each host that issues
echo "name reports.example.org zone=public resolves=private issuer=public" >> facts.txt
echo "guard reports.example.org refuses_public=1" >> facts.txt   # from a request sent from outside
echo "token dns-challenge scope=dns" >> facts.txt
./drill-private-certs.sh check facts.txt     # the real check: exit 0 when every promise holds
./drill-private-certs.sh selftest            # the collector, then the check against an example, passing and broken
```

The check refuses, each on its own line:

1. **an HTTP challenge for a public certificate**: a public lineage whose renewal does not use the DNS challenge;
2. **a shared certificate**: a certificate carrying a name that is neither its own nor `www.` in front of it, or a
   wildcard;
3. **the wrong issuer**: a name in a public zone with a private certificate, or the reverse (the name line's
   issuer is yours to fill in from what the name serves; the check does not join it to certbot's files);
4. **a private address taken for a guard**: a name that resolves to a private address whose server does not
   refuse public callers, or for which no guard line was measured;
5. **a renewal that is failing**: a certificate on disk with less than 21 days left when facts ran (`WARN_DAYS`);
   what the proxy serves is the probe's to measure;
6. **a wide challenge credential**: a DNS credential that can do more than edit records.

`selftest` first builds a made-up certbot directory with three certificates (a site by DNS challenge, one by HTTP
challenge carrying another site's name, one from a private CA) and checks the collector reads each correctly; then
it runs the check once on the example, where it must pass, and once on a copy broken for each of the six, where
exactly that refusal must appear (the guard has two broken cases: refused to nobody, and never measured). `ARM=<name>` removes one guard (`nodns`, `nosite`, `noissuer`, `noguard`,
`noexpiry`, `noscope`) and the selftest then reports exactly that one case coming out wrong; `ARM` is refused
outside the selftest. Exit 0 proved, 1 not, 2 could not run, which includes a file with no lineage line. Run on a
development machine here, the collector read 42 certificates, all from the estate's CA by the HTTP challenge, one
name each, the nearest 364 days from expiry, and the check passed.

## What is still open

- **The address class is computed when the configuration runs.** The guard is rendered from what a name resolved to when the configuration
  ran; if the record changes afterwards, the guard is stale until the next run.
- **A list of accepted private addresses in public zones has gone stale.** A file meant to only ever shrink, naming
  the public names that are allowed to point at a private address, now lists more names than its own status line
  says remain, and no check reads it.
- **The CI half sees only declared sites.** Sites written as proxy templates rather than as data are not visible to
  it; the daily check on the hosts covers what they hold, not what they serve.
- **Certificate Transparency is not watched.** Nothing alerts on a certificate for one of the estate's names that
  the estate did not ask for, which is what those logs are for.
