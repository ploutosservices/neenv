# Agent identity: who an agent is at each door, the least it may do, and how it is cut off

## The problem

An estate run by AI agents has more actors than people, and the actors change: an agent is added for a new
application, a machine it worked from is wiped, an agent is retired. If agents borrow a person's credential, every
commit and every read of a secret looks like that person did it, and the only way to stop one agent is to stop the
person. If agents share one credential, the same is true one level down. And a credential that lives for a year is
a credential that works for a year after anyone decides it should not.

So the pattern is: at every door an agent presents its **own** credential, born on its own machine; what it may
read is derived from what its code reads, plus a declared list with a reason per line; and every credential
can be cut off **for one agent alone**, at each door, with the slowest of them a day (one door here does not keep this yet; see the end). [The dev box](../dev-box/README.md)
describes the machine the agents share; this page is about the credentials they carry out of it.

## What runs here

**Four doors, one identity per agent at each.** An agent's identity is not one thing. It is an account and key at
the code host, an account at the password manager, a client certificate for calling services, and, for the one
agent that runs the servers, a way onto them. Each is made separately and can be ended separately.

- **The code host.** Each agent has its own account, and the SSH key it pushes with was made on the machine the
  agent works on and never copied: the configuration makes it once and does not make a second one on a later run,
  so the key the code host knows stays valid. A script creates the account, puts its password in the password
  manager before any use, and uploads only the public half. It grants no repository: an account that exists and
  can reach nothing is the starting state, and membership is a separate act per repository. Measured by asking
  the code host who a key is: it answers with the agent's own name and the machine the key was made on. The commit
  author and the account that pushed the commit are the same identity. Before this, every agent pushed with the
  owner's credential under its own name in the author field: the name was decorative and the authority borrowed.
- **The password manager.** Each agent registers its own account on its own machine with a password that exists
  for the first time there ([The first day](../first-day/README.md)). It is granted a collection by handing the
  collection's key to the account's public key, so the one who grants cannot read the agent's vault. What each
  agent may read is **derived**: a script reads every repository's code, records which secret each piece of code
  reads, and grants each agent exactly the items its own code reads. Grants the code cannot show are declared in a
  file, one line each with a reason; on the day this was written that file held 130 grants, 128 with a stated
  reason and 2 marked as having none, which the daily drift check names on every run.
- **Calling services: a day-long certificate.** Each agent, and each application, has a client certificate whose
  name is `<who>@<environment>`, signed by the workload CA, with a key made on its own machine and readable by that
  identity alone. It lives **24 hours**. The machine renews it every eight hours by presenting the certificate it
  already has (mutual TLS), with no password and no token; a renewal that succeeds can run a declared command so
  the process holding the old pair picks up the new one. Every run of the machine's setup fails if a certificate
  there names another environment. Measured on the development machine on the day this was written: 21
  certificates, every one naming `@dev` and living 24 hours.
- **The servers.** Only the infrastructure agent reaches them, as a service user. The application agents hold no
  shell login on any other ground; what they need from production comes through brokers that answer with their
  own token ([The dev box](../dev-box/README.md)). People reach servers with an SSH certificate signed after they
  sign in ([The root of trust](../root-of-trust/README.md)). The infrastructure agent does not yet: it uses one
  service key, placed on the machines it works from by a declared list and checked by fingerprint, and moved
  aside on any machine not on the list.

**Cutting one agent off, door by door.**

| Door | The act | How long until it holds |
|---|---|---|
| Code host | disable the agent's account; a wiped machine's old keys are removed when the agent registers again from the new one | at its next request; it stops that agent and nothing else |
| Password manager | remove the agent's membership of its collection | at once for new reads; every item the collection held is the list to rotate, because what was read stays read |
| Service certificate | refuse its renewal at the CA | at most 24 hours: the certificate it holds expires |
| Servers | take the agent's machine off the service key's list and converge | at once on that machine; the key itself is shared, so ending it ends every holder |

The derived grants are what make the second row cheap: the items an agent could read are exactly the items its
code reads plus its declared lines, so the rotation list is known before anything goes wrong, not reconstructed
afterwards.

**A person's device is cut off the same way, with one more wall.** Its machine is removed from the person's list
at the door first, which holds at once; then the person CA revokes the certificate and every door that admits
people refuses it within the hour, when it next fetches the revocation list.

## The configuration, with example values

The agents' identities on one development machine, in the shape the configuration declares them (keys simplified):

```yaml
agents: [app1, app2, infra, audit]
estate_identity:
  - cn: "{{ item }}@dev"          # who, and the environment of the machine it runs on
    owner: "{{ item }}"           # the key is readable by this user alone
    duration: 24h
    renew_every: 8h               # by mutual TLS with the certificate it holds
    reload: ""                    # the command that makes the consumer pick up the new pair, if any
```

A declared grant the derivation cannot see:

```yaml
grants:
  - { agent: app1, item: "sign-in test login, non-production",
      reason: "the end-to-end tests sign in as this user; no code path names it" }
```

What a door that admits agents checks, in order: the certificate verifies against the workload CA; its name's
environment is the door's own; the name before `@` equals the caller the request claims to be.

## The drill

[`drill-agent-identity.sh`](drill-agent-identity.sh) reads the certificates on a machine, then checks those with
the lines you append from each door's account list and your password manager's grants.

```
sudo ./drill-agent-identity.sh facts dev /etc/identity/*/cert.pem > facts.txt   # reads certificates, never keys
echo "door app1 code-host own=1 born=here alone=1" >> facts.txt      # one line per agent and door
echo "grant app1 app1-db-password derived=1 declared=0" >> facts.txt # one line per item an agent can read
./drill-agent-identity.sh check facts.txt     # the real check: exit 0 when every promise holds
./drill-agent-identity.sh selftest            # the collector, then the check against an example, passing and broken
```

The check refuses, each on its own line:

1. **a borrowed credential**: an agent reaching a door with a credential that is not its own;
2. **a key made elsewhere**: an agent's credential made off its own machine, or copied to it;
3. **a door that cannot cut off one agent**: a credential whose ending would end another agent too;
4. **an unexplained grant**: an item an agent can read that neither its code reads nor a declaration explains;
5. **the wrong environment**: a certificate on a machine whose name gives another environment, or none;
6. **a long life**: a certificate that lives more than 24 hours (`MAX_LIFE_H`), so that refusing its renewal does
   not cut it off within a day.

`selftest` first makes two certificates with a throwaway CA (a day-long `app1@dev` and a year-long
`app1@production`) and checks the collector reads each name and lifetime; then it runs the check, on hand-written
facts, once on the example, where it must pass, and once on a copy broken for each of the six, where exactly that refusal must appear.
`ARM=<name>` removes one guard (`noown`, `noborn`, `noalone`, `noleast`, `noenv`, `nolife`) and the selftest then
reports exactly that one case coming out wrong; `ARM` is refused outside the selftest. Exit 0 proved, 1 not, 2 could
not run, which includes a file with no door line or no cert line. Agents, doors and items are single words. Run on the development machine here, the collector read 21
certificates, all `@dev` and all 24 hours. Written honestly for this estate, the servers door fails the check
twice for the infrastructure agent: its service key was not made on the machine it is used from (`born`), and it
is one key on several machines, so it cannot be ended on one machine without ending it on all of them (`alone`).

## What is still open

- **The infrastructure agent's way onto the servers is a shared key**, not a certificate per agent and machine.
  It is the one door here that a single agent cannot be cut off at alone, and the one credential that travels.
- **Refusing a certificate's renewal is not wrapped in a verb.** The person CA has a revocation script; the
  workload CA's equivalent is done by hand, so the 24 hours in the table are the certificate's life, not a
  practised procedure.
- **Taking the service key off a machine moves it aside rather than destroying it**, so a machine that needed it
  is one move from working; until the moved copy is deleted, the agent on that machine still holds it.
- **The drill's door lines are written by hand.** Only the certificates are read from the machine; each door's
  account list is not yet read by the collector, and the check does not confirm that every agent has a line for
  every door.
