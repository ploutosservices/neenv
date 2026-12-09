# Secrets and tokens: one path per reader and environment, read with the reader's own certificate

## The problem

A service needs passwords, client secrets and tokens to start. The usual places for them are an environment file
written by hand, a variable in the deploy system, or a shared vault login that every service uses. Each of those
fails the same three questions: which process can read this secret, which environment's secret is it, and who
read it last week. A file written by hand is read by whoever can read the disk; a deploy-system variable is read by
every job; a shared vault login means the log says "the vault login" read it. And a development machine that holds
a production secret, even by accident, is a development machine that can change production.

So the pattern is: machine secrets live in a secret store, **one store per environment**; each secret has **one
path per reader and environment**; a reader signs in with **its own day-long certificate** and gets a token that
lives an hour; its policy names exactly the paths it reads, all in its own environment; and every request is
written to an audit log. People's passwords, and the few secrets needed before the secret store can start, live in
a password manager instead ([The first day](../first-day/README.md)). Where the certificates come from is
[The root of trust](../root-of-trust/README.md); how each agent gets its own is [Agent identity](../agent-identity/README.md).

## What runs here

**Two stores, each for one kind of reader.** The password manager (Vaultwarden) holds what people read and what
must exist before anything else runs: the secret store's own root token and recovery key, the CA keys' passwords,
the people's logins. The secret store (OpenBao) holds what machines read. A machine secret is born, or copied once
from the password manager by a script that compares the two by digest and prints no value, into the secret store;
from then on machines read it there.

**One store per environment.** Production's store runs as a three-member cluster; staging and development each have
their own single store. A store admits only identities of its own environment: every converge writes the policies
and sign-in roles for that environment and deletes any other environment's. This was learned the hard way: when
every policy went into every store, a staging identity signed in to production's store and was stopped only because
production held no staging data at that path.

**The paths.** One key-value engine at `secret/`, laid out by environment first:

| Path | Holds | Read by |
|---|---|---|
| `secret/<env>/<app>/<name>` | an application's own secrets | that application, in that environment |
| `secret/<env>/clients/<app>` | an application's client secret at the sign-in door | the application, and the door, which sets it |
| `secret/<env>/shared/<name>` | a token several readers hold on purpose | each reader its policy names |

**One policy and one sign-in role per identity.** A policy is a file in the configuration repository named
`<app>@<env>.hcl`, and that file name is the identity: the certificate's common name. The converge makes, for each
file, a policy with that name and a certificate sign-in role that admits **that common name alone**, signed by the
organisation's CA chain. The role gives a token that lives **one hour** and can be renewed to **24 hours** at most; the
certificate itself lives 24 hours. A role can also be bound to the addresses the identity signs in from, because the
workload CA publishes no revocation list: a certificate left behind on a machine that no longer holds the identity
is then refused by its address.

Measured in the repository on the day this was written: 64 policy files (36 production, 11 staging, 17
development) naming 198 paths. Every one of the secret paths names its own file's environment. Five wildcards reach
beyond an application's own paths, each with its reason written in the policy: the sign-in door in each environment
reads every client secret (three), and the development machine's setup reads each agent's two code-host tokens to
install them (two). Most paths are read-only (186 of 198); a writer that seeds another application's secret at
deploy time has create and update on that one path, and no read, so it cannot read back what it wrote.

Measured on the development store the same day, signing in with the infrastructure agent's development
certificate: the token lived 3600 seconds, renewable, with its own policy and the default one; it read a path its
policy names (200), was refused another application's path (403) and a production path (403: that store holds no
production policy and no production data); a sign-in naming another identity's role with this certificate was
refused (400); and the audit log recorded each request with the reader's identity.

**How a service reads.** On a server, an agent of the secret store runs as a service, signs in with the machine's
certificate for that application, and renders the application's environment file from a template. When a render
changes the file's bytes it restarts the application; when the bytes are the same it does nothing, so restarting
the agent never restarts an application. A secret or key that is missing makes the render fail and keep the old
file, rather than write a file with a hole in it. For configuration runs, a one-shot reader on the target machine
signs in, prints one field and exits; its token lives only in that process, and the controller holds no production
identity.

**The audit log.** Each store's configuration declares an audit device (the store refuses one enabled over its API),
writing every request and answer to the system journal with secret values replaced by keyed hashes. The journal is
collected centrally ([Central logs](../central-logs/README.md)), and a daily check reports who read the password
manager ([Watching and logs](../watching-and-logs/README.md)).

**Rotation and expiry.** Certificates and tokens expire by themselves: a day and an hour. Long-lived secrets do not:

- **A sign-in client's secret** has a rotation script: it writes a new version at the client's path (the old one stays
  in the path's history), converges the door, converges the application's render, and proves the rotation by
  signing in through the application. A client whose reader is not listed in the script is refused, because
  rotating a secret whose reader is unknown breaks someone silently. A 90-day cadence is written down and kept by
  hand; it is not scheduled, because a scheduled run would change production with nobody watching.
- **Everything else** is rotated after an exposure, all at once on one day, not on a calendar: here, scheduled
  rotation broke more than it protected ([What comes next](../what-comes-next/README.md) records that verdict).
- **The store's own seal key** is rotated by adding a new key beside the old one, never by editing it.

**Break-glass.** Each store unseals itself at start with a static seal key that is readable only by root on its machine;
a store that waited for a person stayed sealed for three hours after a patch reboot. The cost is stated: whoever
reads that key file and the data together reads the store, so at rest the data is as safe as the machine's disk,
no safer. The store's root token and its recovery key exist in the password manager and nowhere else, one item per
machine, stored the moment they were made. The sign-in door's local administrator is sealed the same way and
rotated after every use. A person reaching for any of these is reading a named item, and the password manager's
own log records it.

## The configuration, with example values

One identity's policy, in the repository at `policies/app1@production.hcl`:

```hcl
# app1 in production: its own secrets, read only, and its client secret at the door
path "secret/data/production/app1/*"       { capabilities = ["read"] }
path "secret/data/production/clients/app1" { capabilities = ["read"] }
```

What the converge makes from it (keys simplified):

```yaml
policy: app1.production                     # the file's name, '@' written as '.'
cert_role:
  name: app1.production
  allowed_common_names: [app1@production]   # this identity alone
  policies: [app1.production]          # the token carries this policy
  token_ttl: 1h
  token_max_ttl: 24h
  token_bound_cidrs: []                     # or the addresses it signs in from
```

The agent's sign-in, and a template that renders one field:

```hcl
auto_auth { method "cert" { config = {
  name = "app1.production"
  client_cert = "<identity dir>/cert.pem"
  client_key  = "<identity dir>/key.pem" } } }
template_config { exit_on_retry_failure = true }   # give up and exit rather than retry for ever
template {
  source               = "env.ctmpl"
  destination          = "<the application's env file>"
  error_on_missing_key = true                       # a missing secret fails the render; the old file stays
}
```

## The drill

[`drill-secrets.sh`](drill-secrets.sh) reads a directory of policy files, then checks those with the lines you
append from each store's list of sign-in roles and its configuration.

```
./drill-secrets.sh facts ./policies > facts.txt                 # reads policies, never a secret
echo "role app1@production instance=production admits=app1@production ttl_h=1 max_h=24" >> facts.txt
echo "store production audit=1" >> facts.txt                    # one line per store
echo "wide door@production secret/data/production/clients/* reason=the-door-sets-every-client-secret" >> facts.txt
./drill-secrets.sh check facts.txt     # the real check: exit 0 when every promise holds
./drill-secrets.sh selftest            # the collector, then the check against an example, passing and broken
```

The check refuses, each on its own line:

1. **another environment's secret**: a policy path under `secret/` in an environment other than its identity's, or
   in none (paths outside `secret/`, the store's own system paths and any other mount, are judged by no guard);
2. **an undeclared wide read**: a wildcard outside the identity's own application's paths, with no `wide` line
   giving a reason;
3. **a shared role**: a sign-in role that admits any identity besides its own;
4. **a long token**: a token that lives more than an hour (`MAX_TTL_H`) or renews past a day (`MAX_MAX_H`);
5. **a foreign identity**: a store that admits an identity of another environment;
6. **no audit**: a store with no audit log.

`selftest` first runs the collector on two made-up policy files and checks the lines it writes, then adds a third
whose path block is spread over several lines and checks that the collector stops on it rather than skip it; then it runs the check, on hand-written facts, once on
the example, where it must pass, and once on a copy broken for each of the six, where exactly that refusal must
appear. `ARM=<name>` removes one guard (`noworld`, `nowide`, `noalone`, `nottl`, `noforeign`, `noaudit`) and the
selftest then reports exactly that one case coming out wrong; `ARM` is refused outside the selftest. Exit 0 proved, 1
not, 2 could not run, which includes a malformed line, a facts file with no path, role or store line, and a role on a store
no store line measures. The collector also stops on a policy file it reads no path from (an empty file, or a policy in
JSON syntax). Run on this estate's 64 policy
files with the development store's role and store lines, the check refuses exactly the five wide reads above until
their five `wide` lines are added, and then passes.

## What is still open

- **The role lines are written by hand.** Listing a store's roles needs its root token, so the drill's collector
  reads only the policy files; the token lifetimes above were measured by signing in, not by reading every role. The
  check does not confirm that every identity with a policy has a role line, or every role a policy.
- **Roles bound to addresses are the exception.** Without a revocation list for workload certificates, a certificate
  copied off a machine works from anywhere until it expires, at most a day, for every role not bound to addresses.
- **The door's database password and its brokers' secrets have no rotation script.** They are rotated by hand.
- **A secret's readers are known from the policies, not from the reads.** The audit log can show who read a path;
  nothing yet compares it with the policies to find a grant nobody uses.
