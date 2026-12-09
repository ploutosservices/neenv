#!/bin/bash
# patch-upgrade.sh — the monthly full upgrade and reboot of ONE machine, run on that machine (neenv
# patterns/patching, the monthly half). Two halves, kept apart:
#
#   patch-upgrade.sh preflight   is this machine due, and fit to patch?  Reads only.
#       exit 0   due and fit
#       exit 10  not the first Sunday of the month: nothing to do, and nothing was judged
#       exit 1   REFUSED: the last line on stderr says why
#   patch-upgrade.sh run         the upgrade and, if one is needed, the reboot. Run it as a transient systemd
#       unit (patch-upgrade.service, started by the role's run.yml) and leave it: the upgrade restarts ssh and
#       docker, and may stop the scheduler worker that started it. A failed run leaves the unit failed, where
#       an alert on failed units sees it.
#
# Security updates land nightly by themselves (roles/security_updates, no automatic reboot). THIS is the other
# half: everything else, and the reboot, on the FIRST SUNDAY of the month, each machine in its own schedule slot
# so no two are down together, and REFUSED when the machine is already unwell: a reboot on top of a failed unit
# or a broken nginx configuration turns a red into an outage nobody chose.
#
# WHY A DAY-OF-MONTH GATE INSIDE THE TOOL: schedule it every Sunday. Cron's "1-7 AND Sunday" is OR in most
# implementations; a gate the tool evaluates itself reads one way. PATCH_FORCE=1 skips the gate for a drill and
# says so in the journal.
#
# THE REBOOT IS DEFERRED FIVE SECONDS by a transient timer, so this run ends, and the journal carries its
# verdict, BEFORE the machine goes away.
set -uo pipefail

UNIT=patch-upgrade.service
BOOT_DIR=${PATCH_BOOT_DIR:-/boot}
REBOOT_FLAG=${PATCH_REBOOT_FLAG:-/var/run/reboot-required}
DOCKER_SOCK=${PATCH_DOCKER_SOCK:-/var/run/docker.sock}
# A docker compose project to drain before the upgrade (a job scheduler's workers, say), and the services in it
# that stay up (its database). Empty: nothing is drained.
DRAIN_COMPOSE=${PATCH_DRAIN_COMPOSE:-}
DRAIN_KEEP=${PATCH_DRAIN_KEEP:-db}
DRAIN_GRACE=${PATCH_DRAIN_GRACE:-1800}
# Root needs no sudo; any other user needs passwordless sudo for these commands.
if [[ $(id -u) -eq 0 ]]; then SUDO=(); else SUDO=(sudo -n); fi

log()  { echo "$*"; }
warn() { echo "WARN: $*" >&2; }
die()  { echo "$*" >&2; exit 1; }

due() {
  local dom; dom=$(date +%-d)
  [[ "${PATCH_FORCE:-}" == "1" || "$dom" -le 7 ]]
}

preflight() {
  command -v apt-get >/dev/null || die "apt-get not found — not a Debian-family machine"
  # THE DAY GATE COMES FIRST. A machine unwell on a day nothing is patched is the failed-unit alert's to say,
  # not this job's; judging fitness first would make a job that patches nothing report a failure.
  if ! due; then
    log "not the first Sunday of the month (day $(date +%-d)) — nothing to do; PATCH_FORCE=1 overrides for a drill"
    exit 10
  fi
  # --plain: without it a failed unit's row opens with a bullet, and $1 is the bullet.
  # A FAILED TIMER RUN IS NOT AN UNWELL MACHINE: a oneshot its timer starts holds `failed` only until its next
  # run, and nothing is left running for the reboot to break, so it is named and is not a stop. A failed
  # service meant to stay up (anything else) refuses.
  # LAST MONTH'S OWN FAILED RUN IS NOT AN UNWELL MACHINE EITHER: the unit latches `failed` until it is reset,
  # and run.yml resets it before it starts this month's run.
  local u failed="" stale=""
  for u in $(systemctl --failed --no-legend --plain 2>/dev/null | awk '{print $1}'); do
    if [[ "$u" == "$UNIT" ]]; then
      warn "not a refusal: the last patch run on this machine failed ($UNIT) — this run replaces it"
    elif [[ "$(systemctl show -p Type --value "$u" 2>/dev/null)" == oneshot \
          && "$(systemctl show -p TriggeredBy --value "$u" 2>/dev/null)" == *.timer* ]]; then
      stale+="$u "
    else
      failed+="$u "
    fi
  done
  [[ -z "$stale" ]] || warn "not a refusal: the last run of timer-driven oneshot(s) failed — $stale— the timer runs them again"
  [[ -z "$failed" ]] || die "refusing to patch a machine that is already unwell — failed units: $failed"
  if command -v nginx >/dev/null; then "${SUDO[@]}" nginx -t >/dev/null 2>&1 || die "refusing: nginx -t fails on this machine"; fi
  if [[ -S "$DOCKER_SOCK" ]]; then
    local unhealthy; unhealthy=$("${SUDO[@]}" docker ps --filter health=unhealthy --format '{{.Names}}' 2>/dev/null | tr '\n' ' ')
    [[ -z "$unhealthy" ]] || die "refusing: unhealthy container(s): $unhealthy"
  fi
  log "due and fit to patch"
}

# DRAIN BEFORE THE UPGRADE TOUCHES DOCKER. A full upgrade that moves docker-ce or containerd restarts them, and a
# plain container stop kills whatever job a scheduler worker on this machine is running. A graceful stop with a
# grace longer than any job runs lets each worker finish its job first. The patch job itself is not one of the
# jobs waited for: run.yml started this unit and ended. The services named in PATCH_DRAIN_KEEP stay up; after a
# reboot the project's own unit brings the rest back, and without one, drain_undo does.
_drain_services() {
  local keep; keep=$(tr ' ' '\n' <<<"$DRAIN_KEEP" | sed '/^$/d')
  "${SUDO[@]}" docker compose -f "$DRAIN_COMPOSE" config --services 2>/dev/null | grep -vxF "${keep:-}" | tr '\n' ' '
}
drain() {
  [[ -n "$DRAIN_COMPOSE" && -f "$DRAIN_COMPOSE" ]] || return 0
  local svcs; svcs=$(_drain_services)
  [[ -n "${svcs// /}" ]] || die "a drain is declared ($DRAIN_COMPOSE) but compose names no service to drain"
  log "draining before the upgrade: stopping $svcs— each worker finishes its running job first (grace ${DRAIN_GRACE}s)"
  # shellcheck disable=SC2086
  "${SUDO[@]}" docker compose -f "$DRAIN_COMPOSE" stop -t "$DRAIN_GRACE" $svcs \
    || die "could not drain — nothing was upgraded or rebooted"
  log "drained"
}
drain_undo() {
  [[ -n "$DRAIN_COMPOSE" && -f "$DRAIN_COMPOSE" ]] || return 0
  "${SUDO[@]}" docker compose -f "$DRAIN_COMPOSE" up -d >/dev/null 2>&1 \
    && log "drained services back up" || warn "drained services did not come back up — docker compose -f $DRAIN_COMPOSE up -d"
}

run() {
  if ! due; then
    log "not the first Sunday of the month (day $(date +%-d)) — nothing to do; PATCH_FORCE=1 overrides for a drill"
    return 0
  fi
  [[ "${PATCH_FORCE:-}" == "1" ]] && log "PATCH_FORCE=1 — day-of-month gate skipped (drill or operator's word)"
  local before after pending
  before=$(uname -r)
  "${SUDO[@]}" env DEBIAN_FRONTEND=noninteractive apt-get update -qq || die "apt-get update failed"
  pending=$(apt list --upgradable 2>/dev/null | grep -c / || true)
  log "pending upgrades before: $pending (running kernel $before)"
  drain
  "${SUDO[@]}" env DEBIAN_FRONTEND=noninteractive apt-get -y -qq \
    -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold full-upgrade \
    || { drain_undo; die "apt-get full-upgrade failed — read the journal; nothing was rebooted"; }
  "${SUDO[@]}" env DEBIAN_FRONTEND=noninteractive apt-get -y -qq autoremove --purge || warn "autoremove failed (non-fatal)"
  after=$(ls "$BOOT_DIR"/vmlinuz-* 2>/dev/null | sed "s#$BOOT_DIR/vmlinuz-##" | sort -V | tail -1)
  pending=$(apt list --upgradable 2>/dev/null | grep -c / || true)
  log "upgraded; pending now: $pending; newest installed kernel $after"
  if [[ -f "$REBOOT_FLAG" || "$after" != "$before" ]]; then
    log "REBOOTING in 5s: reboot-required=$([[ -f "$REBOOT_FLAG" ]] && echo yes || echo no), kernel $before -> $after"
    "${SUDO[@]}" systemd-run --on-active=5 --unit=patch-upgrade-reboot --description="patch-upgrade.sh reboot" systemctl reboot \
      || { drain_undo; die "could not schedule the reboot"; }
  else
    log "no reboot needed — kernel unchanged and nothing asked for one"
    drain_undo
  fi
  log "DONE"
}

case "${1:-}" in
  preflight) preflight ;;
  run)       run ;;
  *)         die "usage: patch-upgrade.sh preflight|run" ;;
esac
