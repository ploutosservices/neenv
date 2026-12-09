# Machines, network and egress: every machine from the catalogue, one private mesh, and what may reach what

## The problem

A small estate grows one machine at a time. Each one is set up by hand on the day it arrives, so no two are quite
alike. Nobody can rebuild one from a written description, and nobody can list every machine without asking around.
The network grows the same way. A VPN is added for one laptop, then a second site, then a cloud machine, and nobody
can say which machine reaches which, or what the internet can reach. Outbound traffic is usually not thought about
at all. And the choice of how many servers to run is made by habit: everything on one box until it falls over, or a
new machine for every service until there are too many to patch.

So the pattern is: **every machine is a row in one catalogue**, written from a file in git, and a machine is built
from that row and the configuration repository, never by hand. **One private mesh** joins the sites and the cloud
machines, with each member holding exactly one address of its own. **The internet reaches only named edges.** What
leaves the estate is stated plainly, including where it is not limited. And **a service gets its own machine only
for a reason that can be named.**

Three neighbouring pages go deeper. Which port answers whom is [Segmentation](../segmentation/README.md). Public and
private names are [Names](../names/README.md). Rebuilding from nothing is [Disaster recovery](../disaster-recovery/README.md).

## What runs here

**The catalogue is written from git.** The machines and their groups are declared in one Ansible INI inventory in the
configuration repository. A loader writes each host into NetBox as a device and each group as a tag on its members,
with the host's inline variables as its configuration context. Every object the loader writes carries the loader's
tag. An object with that tag that no declaration produces any more is deleted, so a machine removed from the file
leaves the catalogue at the next load. A second run of the loader writes nothing. Plays read their hosts from NetBox,
and the estate's checks read the declaration directly. Measured in the repository on the day this was written: 16
machines in 94 groups; 13 of them managed by the configuration runs; 2 cloud machines, 2 development machines and 12
others. The last three numbers are what the drill's collector reads from the file.

**A machine is built from its row.** A cloud machine is rebuilt through its provider's API by one script. The script
finds the instance by the address its public name resolves to, so a wrong id cannot rebuild the wrong machine. It
makes a new root password and stores it in the password manager before using it. It seeds root's keys from the
declared list, and it replaces the instance's stored first-boot script with an empty one. A second script then runs
the plays in the order a bare image needs: the account and the local resolver first, then the cloud machine's own
play (mesh, firewall, containers, proxy), then the full site play. A development machine goes from a bare Debian
install to a working stack with one command. Every stage of that command can be re-run and stops on the first
failure ([The dev box](../dev-box/README.md)). Anything still placed on a machine by hand is a defect, and stays
listed until it is fixed.

**One mesh, four anchors.** The private network is WireGuard. Its anchors are the two site routers and the two cloud
machines, and each anchor peers directly with the other three. If any one anchor fails, the other three still reach
each other. A *mesh member* is an anchor or a client the anchors admit, and each member holds one address of its own
on the mesh. Only anchors carry traffic between sites. A client (a person's laptop or phone, or a small machine
elsewhere) dials a router and relays nothing; the routers carry the client list. The list is one file in git, and a
play pushes it to both routers. Measured on the day this was written: 12 clients, every one with a key, every one
holding one `/32` of its own on the mesh. The routers' management API admits callers only from the mesh. The controller is a development machine, which
is not on the mesh, so the play makes its router calls from a cloud anchor. A second, hosted overlay network is kept
for the few machines that cannot run WireGuard; it advertises no site network.

**A peer that admits more than its own address is homed at one anchor.** A laptop or phone may dial either router.
One client, a small machine at a third site, is different: it is declared with a home and dials that one router only.
It sends all its traffic through that router, and so is admitted there for every address. The cloud anchors reach it
through that router: their configuration adds the machine's other addresses (its mesh address and its site's private
range) to that router's peer, but never a default route. Once, a default route did reach the cloud anchors. WireGuard's setup tool reads
`0.0.0.0/0` in a peer's allowed addresses as "send everything into this tunnel", and both cloud machines' public sites
went off the internet until the route was removed. The template now drops any default route before it renders.

**Inward: the internet reaches named edges.** Each site's router forwards a short, fixed list of ports, to the
site's edge. The cloud machines are their own edge, behind a host firewall that denies inbound by default
([Segmentation](../segmentation/README.md) has the measured forwards and the firewall rules). Every listening socket
is a row in a placement registry, which records the machine, the port and the zones it may be reached from. Measured
in the registry on the day this was written: 163 listener rows for 66 applications on 13 machines, plus rows for
services every machine runs; 77 are exposed, and 86 bind loopback only, reached from the machine itself, most through the proxy on it (the registry
spells that two ways: `local` on 81 rows, `loopback` on 5). With the
every-machine rows expanded for the two cloud machines, 17 rows may be reached from the internet. Every one of them
is on a cloud machine or on one of the two machines the registry names as the routers' forward targets.

**Outward: not limited, and said so.** Neither site's servers nor the cloud machines restrict outbound traffic. The
cloud machines' firewalls allow all outgoing traffic, with one exception: every cloud machine refuses its provider's
metadata service at `169.254.169.254`. That service gives the instance's stored first-boot script, with a credential,
to any process on the machine that asks. At home there is no outbound rule at all; the routers translate addresses
and pass the traffic. The mesh carries no internet exit: an old hub that sent every peer's traffic out to the
internet was removed. The cost is stated: a compromised server can send data anywhere on the internet, and nothing
on the network would stop it. What does limit it is that each service holds only its own credentials
([Secrets and tokens](../secrets-and-tokens/README.md)), and that the central logs record what each machine did
([Central logs](../central-logs/README.md)). A container that must reach out needs IP forwarding on its host. That
setting is declared, because a change once removed it and cut a container off from the service it called, while the
host itself still reached it.

**One server or many.** Measured in the registry on the day this was written: 13 machines carry listener rows, from 1
application to 19. Five machines hold rows of more than one environment, staging beside production. One of the five
holds development, staging and production, because the non-production sign-in door runs on a production machine. A
machine is split off for one of these reasons, each of them already in use here:

- **A development machine never runs production.** A production API once ran for a week from a development machine
  under a person's account, and nothing reported it. It was found only because that machine was about to be wiped.
  Since then every entry point an application declares must have a placement row of its own, or a stated none, and
  development machines hold development rows only.
- **What answers the internet without a router in front sits on a cloud machine**, with its own firewall: the public
  web, inbound mail, and the mesh anchors that must stay up when a site's line is down.
- **A standby lives at the other site**, so that losing one site loses no store
  ([Disaster recovery](../disaster-recovery/README.md)).
- **Production's sign-in door and secret store never share a machine with their non-production copies.** Production's
  door and its three-member secret store run on three machines; the non-production door, the staging store and the
  development store each run on another ([The door](../the-door/README.md),
  [Secrets and tokens](../secrets-and-tokens/README.md)). The machine that holds the non-production door holds other
  production services, but not production's door or store.

Everything else shares a machine. Each extra machine is one more to patch, back up, watch and rebuild, and the
hardware is a handful of small machines ([Capacity](../capacity/README.md)).

## The configuration, with example values

The catalogue's source, an INI inventory (the loader writes it into NetBox; the hosts' kinds follow their groups):

```ini
[servers]
web1 ansible_host=10.0.1.11
db1  ansible_host=10.0.1.12

[cloud]
edge1 ansible_host=edge1.example.org

[devbox]
dev1
```

The mesh clients, one file pushed to both routers:

```yaml
wireguard_peers:
  - name: laptop1
    public_key: "<the laptop's public key>"
    allowed_address: "10.8.0.10/32"            # its own address, nothing more
  - name: pi1
    public_key: "<the machine's public key>"
    allowed_address: "10.8.0.30/32,0.0.0.0/0"  # it leaves by site1, so site1 admits every address from it
    home: site1                                # the other anchors get 10.8.0.30/32 only, never the /0
```

A cloud anchor's view of a router, rendered from the list (the template drops any default route):

```ini
[Peer]
# site1
PublicKey = <site1's public key>
Endpoint = site1.example.org:51820
AllowedIPs = 10.8.0.1/32,10.0.1.0/24,10.8.0.30/32
PersistentKeepalive = 25
```

A cloud machine's firewall, outward:

```
ufw default deny incoming
ufw default allow outgoing
ufw deny out to 169.254.169.254 comment 'the metadata service gives any process a credential'
```

## The drill

[`drill-machines.sh`](drill-machines.sh) reads an INI inventory and a peer list, then checks those lines together
with the lines you append from the anchors' configuration, the placement registry, the routers and the cloud
machines' firewalls.

```
DEV_GROUP=devbox CLOUD_GROUP=cloud ./drill-machines.sh facts inventory inventory.ini > facts.txt
./drill-machines.sh facts peers peers.yml >> facts.txt
echo "anchor site1 addr=10.8.0.1" >> facts.txt               # one line per mesh anchor
echo "seen web1 source=placement" >> facts.txt               # one line per machine another source names
echo "edge web1" >> facts.txt                                # one line per machine a router forwards to
echo "listen web1 443 env=production reach=public" >> facts.txt   # one line per listener
echo "metadata edge1 blocked=1" >> facts.txt                 # one line per cloud machine, from its firewall
MESH=10.8.0.0/24 ./drill-machines.sh check facts.txt   # the real check: exit 0 when every promise holds
./drill-machines.sh selftest                           # the collectors, then the check against an example
```

The inventory collector gives each host a kind: `devbox` if it is in `DEV_GROUP`, `cloud` if it is in `CLOUD_GROUP`
(membership through `[group:children]` counts), and `server` otherwise. Hosts before the first section are read as
hosts with no group, a host's `:port` is dropped, and a host range such as `web[01:09]` stops the reader: expand it
first. The peer collector starts a new peer at any `- key:` line, reads values quoted either way, and skips a peer
with an empty key, as the play that installs peers does. It reads no private key.

The check refuses, each on its own line:

1. **an undeclared machine**: a machine named by a `seen`, `listen`, `edge` or `metadata` line that the catalogue does
   not hold;
2. **a mesh address not its own**: a member that holds no `/32` on the mesh, or more than one, or one that another
   member also holds, or a name another member also has;
3. **a wide peer**: a peer that admits more than its own mesh address (a default route, another network) and names no
   anchor as its home. That only the home admits the rest is the anchors' template's job; the drill does not read the
   anchors' rendered configuration;
4. **an inside machine open to the internet**: a listener reachable from `public` on a machine that is neither a cloud
   machine nor an edge line;
5. **an open metadata service**: a cloud machine with no `metadata` line saying the service is blocked;
6. **production on a development machine**: a production listener on a `devbox` machine.

`selftest` first runs both collectors on a made-up inventory and peer list. It checks that they read the hosts with
their kinds, including a host before any section and one that is a cloud machine only through a child group, and the
keyed peers with their addresses, whichever key comes first. A group's variables and a peer with no key must be left
out, and a host range must stop the reader. It checks that a malformed address stops the check. Then it runs the
check on hand-written facts: once on the example, where it must pass, and once on each of twelve broken copies, every
one breaking one promise (three for an undeclared machine, four for the mesh, two for the metadata service, one for
each of the rest), where exactly that refusal must appear. `ARM=<name>` removes one guard (`noundeclared`, `nomesh`,
`nowide`, `noinward`, `nometadata`, `nodevprod`), and the selftest then reports that guard's cases, and no others,
coming out wrong. `ARM` is refused outside the selftest. Exit 0 means proved, 1 not proved, 2 could not run; 2
includes a malformed line (an empty or malformed address among them), a facts file with no machine line, a `MESH`
that is not an IPv4 network, an inventory section the reader does not know or a host range, and an inventory with no
host.

Run here on the day this was written, on the inventory (16 machine lines), the peer list (12 peer lines), the
placement registry's 163 listener rows (with the every-machine rows expanded for the two cloud machines) and the 13
machines that registry names, plus four anchor lines, two metadata lines and two edge lines, the check passes. The
anchor addresses are from the mesh's declaration. The metadata lines are from the cloud play's declared rule, not
read from the machines' firewalls. The two edge lines are from the registry's own notes on which machine each router
forwards to, not read from the routers. Without the two edge lines, the check refuses exactly the two machines behind
the routers that listen for the internet.

## What is still open

- **Outbound traffic is not limited.** Neither the servers nor the routers have an outbound allow-list. A compromised
  server could send data anywhere. Only the cloud metadata service is refused.
- **The edge and metadata lines are not read from the devices here.** A separate check reads the routers' forward
  tables and compares them with the declared public names, but the drill's edge lines were written from the
  registry. The firewall rule is declared in the cloud play and was not read back from the machines for this page.
- **Machines inside a site are not kept apart from each other.** Inside the server network and the mesh, any machine
  reaches any service another machine offers there ([Segmentation](../segmentation/README.md) says why, and what
  stands in for it).
- **Environments share machines.** Five machines hold staging beside production, and one also runs the
  non-production sign-in door. The rule that a development machine runs no production is kept. A rule that
  production machines run nothing else is not.
- **The drill does not prove the catalogue is complete.** It refuses a machine that another source names and the
  catalogue lacks, but only for the sources you feed it. A machine that no source names is not found.
