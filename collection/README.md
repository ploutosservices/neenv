# The collection

The Ansible roles behind the patterns, with defaults and an example inventory, untied from the estate they were
written for. A role is published here only when its tree passes the same publishing gate as the rest of neenv: no
name, address or account of ours anywhere in it.

The roles arrive one at a time. Each names the pattern it implements; the pattern says why, the role says how.

| Role | Pattern |
|---|---|
| [time_sync](roles/time_sync/README.md) | [time](../patterns/time/README.md) |
| [security_updates](roles/security_updates/README.md) | [patching](../patterns/patching/README.md), the nightly half |
| [central_logs](roles/central_logs/README.md) | [central-logs](../patterns/central-logs/README.md) |
| [monthly_patch](roles/monthly_patch/README.md) | [patching](../patterns/patching/README.md), the monthly half |
| [node_exporter](roles/node_exporter/README.md) | [capacity](../patterns/capacity/README.md) |
| [ca_trust](roles/ca_trust/README.md) | [root-of-trust](../patterns/root-of-trust/README.md), every machine's half |
| [blackbox_exporter](roles/blackbox_exporter/README.md) | [watching-and-logs](../patterns/watching-and-logs/README.md), the black-box probes |
| [ssh_certs](roles/ssh_certs/README.md) | [root-of-trust](../patterns/root-of-trust/README.md), the SSH half |
| [dns](roles/dns/README.md) | [names](../patterns/names/README.md), the private zones |
| [restic](roles/restic/README.md) | [recovery-targets](../patterns/recovery-targets/README.md), the machine's half |
| [docker](roles/docker/README.md) | [segmentation](../patterns/segmentation/README.md), the container host |
| [common](roles/common/README.md) | [incidents](../patterns/incidents/README.md), every machine's baseline |
| [automation_user](roles/automation_user/README.md) | [incidents](../patterns/incidents/README.md), the one account that does work |
| [nginx](roles/nginx/README.md) | [segmentation](../patterns/segmentation/README.md), the reverse proxy |
| [step_ca](roles/step_ca/README.md) | [root-of-trust](../patterns/root-of-trust/README.md), the authority; [ca-standby](../patterns/ca-standby/README.md), its stopped copy |
| [restic_rest](roles/restic_rest/README.md) | [disaster-recovery](../patterns/disaster-recovery/README.md), the append-only copy abroad |

Try it: copy `example/`, replace the machines in `inventory.ini`, and run
`ansible-playbook site.yml` from that directory.

Contributions are welcome as issues and pull requests; each is reviewed before it is merged.
