# The door: a sign-in client per application and environment, and the roles people give at it

## The problem

Every application needs to know who is using it, and most need to know what that person may do. If each
application keeps its own users, a person who leaves has to be removed from each one, and nobody can say in one
place who holds what. If one sign-in service is shared by every environment, a development build can be handed a
production session, and a test login can reach production. And if the sign-in service also decides what a person
may do inside an application, it ends up holding a copy of every application's customers and rules, and that copy
goes stale.

So the pattern is: **one door** (a sign-in service) per side of the production line; **one client per application
per environment**, each with its own secret and its own fixed list of return addresses; and the door holds exactly
one thing about permissions: **the roles one person gives another**, declared by each application in its own
manifest and made at the door by the converge. What a role permits stays in the application's code.

## What runs here

**Two doors.** The door is Keycloak. A non-production door holds one realm per non-production environment
(development and staging); production has its own instance with its own production realm, never a realm beside the
others. A development session therefore cannot be presented to production: it was issued by another server, under
another issuer name. On the non-production door, agents and tests sign in as test users with passwords; nobody
can act as another user there. Acting as another user exists only in production, from a console that signs in by
certificate.

**The four layers, and which one the door owns.**

1. **Who a person is.** The door: sign-in, through a provider the person already has (Google, Microsoft, GitHub) or
   a passkey, and one disable that ends the person everywhere.
2. **A role one person gives another.** The door, as a role on the application's client, often scoped to a tenant:
   a school's principal, a family's accountant. One place to see who holds what; one act removes it when the person
   leaves.
3. **A relationship.** The application's data: the parent of this child, the holder of this account. Derived from
   the data, never given by hand, so never copied into the door.
4. **What a role may do.** The application's code. The door never carries a permission.

**A client per application and environment.** Each application has a client with the same name in every realm, and
a different secret in each: the secret sits at the application's client path in that environment's secret store,
where both the application and the door read it ([Secrets and tokens](../secrets-and-tokens/README.md)). How the
client maps to tenants is the application's choice ([Tenants](../tenants/README.md)): the content system runs each
tenant as its own site, so each tenant's site has its own client; an application that serves every tenant from one
code base has one client, and tells tenants apart by role and by the request's tenant header.

Each client lists the exact addresses the door may send a person back to after sign-in. Measured in the
declarations on the day this was written: 47 clients across the three realms (13 development, 12 staging, 22
production; production also holds the clients of the third-party tools people use, such as the code host, chat
and dashboards), with 119 return addresses. None is a wildcard, and every one is a name of its realm's
environment: development addresses name a development host or the loopback, staging addresses a staging host,
production addresses neither. Most clients also declare a back-channel sign-out address, so signing out at the door
ends the application's session too.

**Lifetimes.** An access token lives an hour. A door session lasts ten hours idle and twelve at most, so a working day
needs one sign-in, and the refresh token dies with the session.

**Given roles, from the manifests.** Each application declares the roles people give in its own manifest, by name,
and says whether each is per tenant:

```json
"given_roles": [ { "name": "principal", "per_tenant": true }, { "name": "operator", "per_tenant": false } ]
```

The door's converge reads every application's manifest from its repository's default branch, fetching each first: a
failed fetch stops the run, because a stale copy would make it delete a role someone holds. It then makes each role
on the client of the application that **enforces** it, in every realm: a per-tenant role as `<tenant>:<role>` for
each tenant that has a name placed for that application (a realm can be told to skip a tenant, such as the platform's
own, which holds no given role there), a plain one by its name. Every role it makes carries a mark.
A marked role no manifest declares any more is deleted by the same converge; a role without the mark (made by hand,
or built into the door) is never touched. A grouping of roles that two applications enforce for the same tenant is a
door group carrying both roles, so one grant gives both. Measured the same day: three manifests declare given roles,
twelve in all, nine of them per tenant.

**Who holds a role is decided by people.** A tenant's administrator, or the owner in production, gives and removes
roles in the realm's console. No code prints an application's members into the door, and no agent gives a role.

**The application reads its roles from the token**, at `resource_access.<its client>.roles`; nothing is looked up at
the door while a request is served. An application whose token should carry only roles it asks for has its client's
"full scope" turned off: its given roles then sit in an optional scope of their own, which the application requests.
Before a client is narrowed this way, a token exchanged from it is measured to carry the target's roles still.

**Administrators prove more.** A person who administers presents their device's certificate as a second factor
([A second factor](../second-factor/README.md)); the door's own local administrator is a sealed break-glass login,
rotated after every use.

## The configuration, with example values

One realm's client, in the shape the configuration declares it (keys simplified):

```yaml
realms:
  - name: staging
    clients:
      - client_id: app1
        redirect_uris:                       # exact addresses, never a pattern
          - https://app1.staging.example.org/auth/callback
        post_logout_redirect_uris: [https://app1.staging.example.org/]
        backchannel_logout_url: https://app1.staging.example.org/auth/backchannel-logout
        full_scope: false                    # the token carries only the roles app1 asks for
        secret: "secret:app1/staging/client" # read from the staging secret store, never typed here
access_token_seconds: 3600
sso_idle_seconds: 36000
sso_max_seconds: 43200
```

## The drill

[`drill-door.sh`](drill-door.sh) reads a realm export (the door's own JSON export of one realm, without users) for
each environment, then checks those lines with the ones you append from the manifests, the tenant list and a digest
of each client's secret.

```
./drill-door.sh facts staging staging-realm.json > facts.txt         # clients, return addresses, marked roles
./drill-door.sh facts production production-realm.json >> facts.txt
echo "declare app1 principal per_tenant=1" >> facts.txt   # one line per role a manifest declares
echo "tenant t1" >> facts.txt                             # one line per tenant
# one line per client and environment, computed where the secret is read, the secret piped and never typed:
echo "secret staging app1 sha=$(<read the secret> | sha256sum | cut -c1-12)" >> facts.txt
./drill-door.sh check facts.txt     # the real check: exit 0 when every promise holds
./drill-door.sh selftest            # the collector, then the check against an example, passing and broken
```

The collector keeps only client roles carrying the mark your converge puts on the roles it makes; set `MARK` to that
attribute's name (default `given`). It reads each client's return, post-logout and back-channel sign-out addresses,
and leaves out an address relative to the door's own (the door's built-in account pages) and Keycloak's `+`. A
return address's environment is read from its host name (`ENVS`, default `dev staging`; a label such as `dev-east`
counts as `dev`; the top-level domain is never read; the loopback is `LOOPBACK_ENV`, default `dev`; a host naming
none is production), so the environment you give `facts` must be spelt the same way, or `production`.

The check refuses, each on its own line:

1. **a crossed return**: a client that may send a person to an address of another environment;
2. **a wildcard return**: a return address with a `*` in it;
3. **one secret in two environments**: the same digest for a client's secret in two realms;
4. **an undeclared role**: a marked role on a client whose manifest does not declare it;
5. **an unknown tenant**: a per-tenant role naming a tenant the tenant list does not hold;
6. **a role not made**: a role a manifest declares, not per tenant, missing from its client in a realm that has the
   client.

`selftest` first runs the collector on a made-up realm export and checks it reads the client, its return address and
the marked role, and leaves out a built-in one; then it runs the check, on hand-written facts, once on the example,
where it must pass, and once on a copy broken for each of the six, where exactly that refusal must appear.
`ARM=<name>` removes one guard (`noenv`, `nowild`, `noshared`, `noundeclared`, `notenant`, `nomissing`) and the
selftest then reports exactly that one case coming out wrong; `ARM` is refused outside the selftest. Exit 0 proved,
1 not, 2 could not run, which includes a malformed line, a role declared twice with different `per_tenant`, and a
facts file with no client or no declare line. Run here
on the client and return-address lines written from the three realms' declarations (47 clients, 119 addresses, and
one declare line so that the check runs), the first two guards pass; the role and secret guards need a realm export
and the secrets' digests, which this page's measurement did not take. The `shared` guard proves nothing without
`secret` lines: a facts file with none passes it.

## What is still open

- **A per-tenant role is not checked for absence.** The converge can skip a tenant in one realm on purpose, so the
  drill reports a declared per-tenant role that is missing only when it is not per tenant.
- **The drill reads declarations or exports, not tokens.** It does not sign in and look at what a token carries;
  narrowing a client is measured by hand, by exchanging a token, before it is turned on.
- **Who holds a role is not reviewed on a schedule.** The door shows it in one place; nobody is asked yet, at a
  fixed time, to confirm the holders of each tenant's roles.
