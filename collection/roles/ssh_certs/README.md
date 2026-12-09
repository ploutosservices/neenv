# ssh_certs

The SSH half of [patterns/root-of-trust](../../../patterns/root-of-trust/README.md): every machine proves its own
name with an SSH host certificate from your step-ca, and admits a user certificate only for the principals listed
for each account. SSH certificates are not X.509, so the root does not sign them; the CA signs with its own SSH host
and user keys.

**Host certificates.** The certificate names the machine only: its inventory name, `<name><suffix>` for each of
`ssh_certs_name_suffixes` under which DNS answers for it, and `ssh_certs_extra_principals`. A role or service name is
a DNS alias of a machine's name, so moving a role re-signs nothing. Signing runs on the controller with the CA's
provisioner: the host's public key is copied to a private directory there, signed by `step ssh certificate --host
--sign`, and the certificate copied back; no machine ever holds a signing credential. A certificate is re-signed only
when it is missing, names other principals, belongs to another key, or has fewer than `ssh_certs_renew_days` left. A
client that trusts the CA's host key (`@cert-authority` in `known_hosts`) then needs no per-machine host key line.

**User certificates.** sshd trusts the CA's user key, as the CA publishes it at `/ssh/roots`, and
`AuthorizedPrincipalsFile` admits a certificate into an account only for the principals in
`/etc/ssh/principals/<account>`. `ssh_certs_user_principals` is the whole list; an account not in it, root included,
admits no certificate. Keys in `authorized_keys` work as before, so the role never cuts off the way you came in.

Every sshd drop-in is tested with `sshd -t` before a reload, and one sshd refuses is removed again.

Debian 13 or Ubuntu. On the controller: the `step` CLI, and your password manager's CLI for
`ssh_certs_password_command`. On the machine: [ca_trust](../ca_trust/README.md) first, for the root `step --root`
names.

| Variable | Default | What it does |
|---|---|---|
| `ssh_certs_ca_url` | `https://ca.home.arpa:9000` | your step-ca |
| `ssh_certs_root` | ca_trust's first root | the ONE root the CA chains to (`step --root` refuses a bundle) |
| `ssh_certs_provisioner` | `admin` | the provisioner that signs host certificates |
| `ssh_certs_password_command` | `""` (refused) | a command on the controller that prints the provisioner's password; passed to step on stdin, never logged |
| `ssh_certs_name_suffixes`, `ssh_certs_extra_principals` | `[]`, `[]` | the machine's other names |
| `ssh_certs_renew_days` | `60` | re-sign when fewer days are left |
| `ssh_certs_key` | `/etc/ssh/ssh_host_ed25519_key` | the host key that is certified |
| `ssh_certs_prefix` | `local` | the names of the drop-ins and the user CA key file |
| `ssh_certs_user_principals` | `{}` | account: [principals], the only accounts that admit a certificate |
| `ssh_certs_user_ca_key_type` | `ecdsa-sha2-nistp256` | the CA's user key type (`/ssh/roots` serves the key without it) |

Check it: `ssh-keygen -L -f /etc/ssh/ssh_host_ed25519_key-cert.pub` shows the principals and the end of its life, and
`ssh -o UserKnownHostsFile=<file with only the @cert-authority line> <machine> true` connects with no host-key prompt.
