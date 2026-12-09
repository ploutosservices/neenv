# restic_rest

The append-only copy abroad of [patterns/disaster-recovery](../../../patterns/disaster-recovery/README.md):
restic's [REST server](https://github.com/restic/rest-server) in a container on a machine at another site, often
a NAS. The machines that back up push to it over TLS, each with its own login, and nothing they can send deletes or
rewrites a snapshot already there. A thief holding one machine's credential can add snapshots, not destroy the
history.

**Append-only and private.** `--append-only` refuses every delete, so pruning is done on this machine by its own
scheduled job, never by a client. `--private-repos` lets login `X` reach only `/X/`, so one application's
credential opens no other application's repository. Each login is a line in the server's htpasswd, bcrypt-hashed.
The role reads each password from your password manager on the controller, compares it with its line there, and
sets only the lines that are missing or do not match. Nothing is logged, and no login it does not declare is
removed.

**One address, its own certificate.** The server listens on one private or mesh address, never on every interface.
Its certificate has one name and comes from your own CA ([step_ca](../step_ca/README.md)). The first certificate
needs a one-time token, made on the CA machine so the provisioner's password never leaves it; the key is born on
this machine. After that the container's entrypoint renews the certificate every hour and restarts rest-server
when the certificate on disk is no longer the one it serves, since rest-server reads it only at start. The step CLI
comes as upstream's static release, checked against its digest on the controller, because a NAS has no package for
it.

**Recreated only when its declaration changes.** The container carries a label holding the hash of its image,
address, options, CA address and entrypoint. A run that finds the same hash leaves the container alone; a changed
one removes and recreates it. The run ends by asking the server for its root over TLS with your root, from the
controller.

**The off-site password copy.** A repository abroad is no use if the home site and the password manager are lost
together. With `restic_rest_keys_dir` set, every password named in `restic_rest_offsite_keys` is placed on this
machine apart from the repositories (another share or disk), mode `0600`, with a README for whoever restores. Each
file is then checked against its item by digest, without printing either.

**The auditor's door.** With `restic_rest_audit_keys` set, each key is admitted to the connecting account for one
forced command, `audit-read.sh`. It lists and prints the check results your scheduled jobs write into
`restic_rest_audit_dir`, refuses every other request, and logs each call. An auditor then reads what the copy abroad
says about itself without an account of its own and without a shell.

Any Linux machine with Docker, a NAS included. On the controller: your password manager's CLI, `curl`, and
`python3-bcrypt`. Under `--check` only reads run: the certificate check, the container's label, the htpasswd and the
digests.

| Variable | Default | What it does |
|---|---|---|
| `restic_rest_dir`, `restic_rest_tools_dir` | `/srv/restic-rest`, `<dir>/tools` | repositories and certificate; the step CLI, the root and the entrypoint |
| `restic_rest_docker` | `docker` | how docker is called (`sudo /usr/local/bin/docker` on a NAS without become) |
| `restic_rest_image` | rest-server 0.15.0 by digest | the image |
| `restic_rest_listen` | `""` (required) | the one `address:port` it listens on |
| `restic_rest_options` | append-only, private repositories, TLS | rest-server's options |
| `restic_rest_name`, `restic_rest_ca_url`, `restic_rest_ca_host`, `restic_rest_root` | `""` (required) | the certificate's name, the CA, the CA's inventory name, the root on the controller |
| `restic_rest_ca_address` | `""` | the CA's address, when this machine cannot resolve its name |
| `restic_rest_ca_provisioner`, `restic_rest_ca_password_file`, `restic_rest_ca_host_root` | `admin`, step_ca's paths | how the token is made on the CA machine |
| `restic_rest_renew_expires_in` | `16h` | renew when less than this is left |
| `restic_rest_step_version`, `restic_rest_step_sha256` | `0.31.0`, its digest | the static step CLI |
| `restic_rest_password_command` | `""` | a controller command printing the password of the item named as its last argument |
| `restic_rest_users` | `[]` | `{user, item}`: one login per repository |
| `restic_rest_keys_dir`, `restic_rest_offsite_keys`, `restic_rest_keys_readme` | `""`, `[]`, a short README | the off-site password copy |
| `restic_rest_audit_keys`, `restic_rest_audit_dir`, `restic_rest_audit_read` | `[]`, `<dir>/checks`, `<dir>/audit-read.sh` | the auditor's door |

**What the original platform's own role does beyond this one.** On its NAS it installs a boot hook that recreates
the kernel's tunnel device, which the NAS does not keep across a reboot, restarts the mesh client so it gets a real
interface, and then restarts the container, since rest-server listens on the mesh address only. It also removes a
rehearsal container left from the first setup. Both are that machine's history, not the server's.

Check it from a machine that backs up: with `RESTIC_REST_USERNAME` and `RESTIC_REST_PASSWORD` set to its login,
`restic -r rest:https://<name>:<port>/<user>/ snapshots` lists its snapshots, `restic forget` on the same repository is refused, and the same login on another user's path
gets 401. On the server, `docker inspect restic-rest` shows the label and `/tls/last-renew-ok` is under an hour old.
