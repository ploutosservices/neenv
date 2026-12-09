# step_ca

The certificate authority of [patterns/root-of-trust](../../../patterns/root-of-trust/README.md): one private CA,
[step-ca](https://smallstep.com/docs/step-ca), that speaks ACME inward. Machines and services renew short-lived
certificates unattended, over the same protocol a public CA uses. With `step_ca_standby: true` it sets up the stopped
second copy that [patterns/ca-standby](../../../patterns/ca-standby/README.md) describes.

**Initialised once, ever.** `step ca init` mints a new root. A second run would replace the trust anchor and invalidate
every certificate the CA ever issued, so the role runs it only when `config/ca.json` does not exist. After that first
run the root key is on the disk. The role says so and stops there; it does not delete the key. You move the key into
your password manager and delete the file. From then on `step_ca_assert_root_key_absent` fails every run that finds the
key back on disk. Only the intermediate signs day to day, so a compromised CA machine costs you one intermediate and
not the root.

**Passwords are read, never stored.** The key password and the admin provisioner's password come from two commands run
on the controller, typically your password manager's CLI. The role writes them into `password.txt` and
`provisioner-password.txt`, without logging or diffing them. It refuses a password that comes back empty or short,
because `step ca init` would happily encrypt the root with an empty string.

**The CA enforces the lifetimes.** The authority-wide ceiling and each ACME provisioner's lifetimes are declared, and
the CA refuses a request for more instead of truncating it. Each class of identity gets its own provisioner. Service
identities live 24 hours: revoking one means removing a line and waiting a day, and renewal at two thirds of
life leaves about 8 hours of slack if the CA is down.
Names a person opens in a browser live a year, which stays under the 398 days
browsers accept. The role does not template `ca.json`, because `step ca init` writes key material into it. It changes
only the claims, and only when they differ. step rewrites "24h" as "24h0m0s", so the comparison ignores that tail.
Otherwise every run would rewrite the file and restart the CA.

**Started means answering.** The unit is the role's own, because the package ships only the binary. It refuses to
start without `ca.json`, so a lost configuration fails loudly rather than leaving a running CA that answers nothing. It
runs sandboxed, since this process holds the signing key. The role then waits for `/health` to say `ok`. Provisioners
are listed, added and updated only after that, because `step ca provisioner list` asks the running CA. The list is
parsed as JSON, never grepped.

**The standby is never a CA by accident.** It gets the same package, account, directory and unit, disabled and stopped,
and any password file found there is deleted. The unit needs `password.txt`, so neither a reboot nor a stray `systemctl
start` can bring up a second CA. The pattern's `ca-standby.sh` fills the directory and does the switch.

Debian 13 or Ubuntu (Smallstep's `debs` repository). Trust in the root on every other machine is
[ca_trust](../ca_trust/README.md); SSH host certificates are [ssh_certs](../ssh_certs/README.md).

| Variable | Default | What it does |
|---|---|---|
| `step_ca_name`, `step_ca_names`, `step_ca_port` | `Local CA`, `[ca.home.arpa]`, `9000` | the CA's name, the names it answers to, its port |
| `step_ca_default_duration`, `step_ca_max_duration`, `step_ca_min_duration` | `24h`, `8760h`, `5m` | the authority-wide claims |
| `step_ca_acme_provisioners` | `acme` 24 h, `acme-web` a year | one ACME provisioner per class of identity |
| `step_ca_admin_provisioner` | `admin` | the JWK provisioner init creates |
| `step_ca_key_password_command`, `step_ca_provisioner_password_command` | `""` | controller commands printing the two passwords |
| `step_ca_assert_root_key_absent` | `true` | fail while the root key is on disk |
| `step_ca_standby` | `false` | install, stop and disable; no passwords, no init |

**What the estate's own role does beyond this one.** It runs an SSH CA: host and user signing keys from the password
manager, with the admin provisioner signing host keys at converge. It has an OIDC provisioner that turns a person's
sign-in into a 30-day SSH user certificate for listed accounts, and an X5C provisioner that gives the scheduler's
workload certificate a 4-hour SSH certificate for one account. Both use templates that refuse X.509. It presents an
intermediate cross-signed by a name-constrained root, with the old root's chain first, checks that every presented
certificate is the intermediate's own key, and checks `step ca health` against each root on its own. It points the CA
host's own step client at the roots file rather than at init's root.

Check it on the CA: `step ca health` prints `ok`. `step ca provisioner list` shows your ACME provisioners with their
lifetimes. A certificate request for longer than the provisioner's maximum is refused. `ls secrets/` shows no
`root_ca_key`. On the standby, `systemctl is-enabled step-ca` prints `disabled`.
