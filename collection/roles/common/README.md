# common

Every machine's baseline, the part of [patterns/incidents](../../../patterns/incidents/README.md) that has to be true
before anything goes wrong: who may log in and how, the tools every session expects, a journal that survives a
death, and the small settings a machine otherwise gets from whichever installer made it.

**Keys are lists, files are generated.** root's `authorized_keys` and the administrator's are written whole from
`common_root_authorized_keys` and `common_admin_authorized_keys`. An append cannot retire a key, and retiring is the
point: when a device is lost, the key comes out of one list and leaves every machine at the next run. The
administrator's sudo is a declared drop-in checked by `visudo -cf`, and cloud-init's own copy of the same grant is
removed, because a grant typed once (or written by a first boot) is one a rebuild loses or keeps without anyone
deciding.

**sshd takes keys only, by declaration.** `PasswordAuthentication no` and `PermitRootLogin prohibit-password`
everywhere, whatever the image shipped. On an internet-facing machine `common_sshd_max_startups` deepens the
unauthenticated queue: the default drops new connections at random once ten are mid-login, and on a scanned public
port that drops your own scheduled jobs with the bots.

**A machine that dies leaves a journal.** journald is told `Storage=persistent` and capped. **cloud-init never
renames a machine**: it restores the hostname from cached instance data on every boot. **A static resolver**, when
`common_dns_server` is set, replaces systemd-resolved and keeps dhcpcd off `resolv.conf`. **No unit fails for want of
hardware**: smartd is masked only where `smartctl --scan` finds nothing, and openipmi only in a virtual machine.
**IPv4 stays the default** after private IPv6 arrives, by RFC 6724's own table in `gai.conf`.

Security updates are not here; they are [security_updates](../security_updates/README.md).

Debian 13 or Ubuntu. It needs nothing from the rest of the collection.

| Variable | Default | What it does |
|---|---|---|
| `common_root_authorized_keys` | `[]` (left alone) | root's `authorized_keys`, whole lines, generated in full |
| `common_admin_user` | `""` | the person who administers the machines by hand, where their home exists |
| `common_admin_authorized_keys` | `[]` | their `authorized_keys`, generated in full |
| `common_admin_sudo` | `true` | their passwordless sudo, declared |
| `common_admin_retired_sudoers` | `[90-cloud-init-users]` | undeclared drop-ins of the same grant, removed |
| `common_packages` | curl, dig, git, jq, tcpdump, tmux and the rest | the tools every session expects |
| `common_locale` | `en_US.UTF-8` | generated, so a session's `LANG` names a real locale |
| `common_journal_max_use` | `200M` | the persistent journal's cap |
| `common_dns_server` | `""` | a static resolver for `resolv.conf` |
| `common_masked_units` | `[]` | units this machine must not run |
| `common_sshd_max_startups` | `""` | sshd's `MaxStartups` on an internet-facing machine |
| `common_ssh_tcp_forwarding` | `false` | `AllowTcpForwarding yes` on a jump host |
| `common_ipv4_before_private_ipv6` | `true` | the RFC 6724 `gai.conf` |

**What the estate's own role does beyond this one.** It sets the administrator's console password from the password
manager, hashed per machine, only where none is set or where the role set it before. It writes the automation
account's and root's ssh client configuration (aliases generated from a host list, the machine-wide known hosts and
the CA trust line) and places the service key for root, except on the scheduler's machine, where a short-lived ssh
certificate renewed every hour from the CA replaces it. It installs unattended-upgrades itself (here that is
`security_updates`), and carries machine-specific residue: a retired package list, a MAC vendor table where a
network sweep runs, a database unit's runtime-directory drop-in, and the guest agent for virtual machines.

Check it on a machine: `sshd -T | grep -E 'passwordauthentication|permitrootlogin'` prints `no` and
`prohibit-password`, `journalctl --list-boots` lists more than one boot after a reboot, and `getent ahosts` on a name
with both an A and a private AAAA lists the IPv4 address first.
