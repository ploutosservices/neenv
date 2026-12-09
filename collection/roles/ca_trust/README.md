# ca_trust

The role behind [patterns/root-of-trust](../../../patterns/root-of-trust/README.md): every machine puts your root
certificate(s) in its system trust store, one file per root, then reads back the fingerprints it actually trusts and
refuses to finish unless they are exactly the ones you declared. Optionally it writes the client-CA bundle a door
that asks for a certificate names to the browser (intermediates, then roots), beside the store and never in it.

Debian 13 or Ubuntu. It needs nothing from the rest of the collection. The CA itself is a separate job on one
machine; this role runs on all of them.

| Variable | Default | What it does |
|---|---|---|
| `ca_trust_roots_file` | `files/roots.crt` beside the playbook | your root certificate(s), PEM, in order; public |
| `ca_trust_fingerprints` | `[]` | each root's SHA-256 fingerprint, in the file's order; the role refuses while empty |
| `ca_trust_prefix` | `local-root-ca` | the store file name: `<prefix>.crt`, then `<prefix>-2.crt` and on |
| `ca_trust_probe_url` | empty | an internal https URL that must verify against the store; empty skips it |
| `ca_trust_intermediates_file` | empty | the intermediate(s) for the client-CA bundle; empty writes no bundle |
| `ca_trust_client_bundle` | `/etc/ssl/local-client-ca.pem` | where that bundle goes |

If the fingerprint assert fails, do not edit the list to match the machine: something put a different certificate
in the store, and finding out what is the job. Removing a root from the file and the list removes its store file on
the next run.

Check it on a machine: `openssl x509 -in /usr/local/share/ca-certificates/local-root-ca.crt -noout -fingerprint
-sha256`, and `curl` an internal https name with no `-k`.
