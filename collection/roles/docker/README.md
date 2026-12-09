# docker

The container host of [patterns/segmentation](../../../patterns/segmentation/README.md): Docker Engine, the CLI,
containerd and the buildx and compose plugins from download.docker.com.

**The apt source follows the machine.** Distribution, suite and architecture are read from the machine's facts, so
the same role serves Debian and Ubuntu, amd64 and arm64. An architecture missing from `docker_apt_arch_map` is
refused, not guessed: a source for the wrong architecture installs nothing and apt blames the package. The key is
fetched in check mode too, so `--check` reports a changed keyring only when the key really differs.

**Two things it settles that Docker leaves loose.** IP forwarding is declared in `/etc/sysctl.d`, so turning it off
for another reason cannot quietly cut containers off. The daemon starts after the network is online, because Docker
copies `resolv.conf` into a container once, at create, and a container created before DHCP wrote it keeps an empty
resolver for life.

**A published port bypasses ufw.** Docker writes its own DNAT rules. On a machine with a public interface, publish
to `127.0.0.1` or one named private address, never to every address; the pattern says why and what to declare.

Debian 13 or Ubuntu. It needs nothing from the rest of the collection.

| Variable | Default | What it does |
|---|---|---|
| `docker_apt_distro` | the machine's distribution | `debian` or `ubuntu` under download.docker.com/linux/ |
| `docker_apt_suite` | the machine's release | the suite |
| `docker_apt_arch_map` | x86_64, aarch64, armv7l | uname's architecture to dpkg's |
| `docker_apt_arch` | from the map | the architecture the source declares |

Check it on a machine: `docker run --rm hello-world` prints its greeting, and `sysctl net.ipv4.ip_forward` is 1.
