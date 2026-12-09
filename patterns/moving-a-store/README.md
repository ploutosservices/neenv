# Moving a store of record

## The problem

An application's books live in one database, and they have to move to another engine. There is no replica between
the two engines to fail over to, so for a short window the application must stop writing, the new store must be
proved to hold every row, and every service must start writing to the new store and never to the old one again.

The ways this goes wrong are quiet. A door that connected before the window commits a write to the old store after
the copy was taken, and that write is lost. One service starts on the new store while another is still on the old,
and the books split in two. Someone rolls back after the new store has taken a write, and that write is lost the
other way. And nobody can say afterwards whether the old store was really left alone, because the evidence they
reach for does not prove it.

So the pattern is one recorded state for the move, a drain that closes writes at the one place every write passes
through, a boot guard in every service, a cheap way back that closes at the first write, and the old store's own
change log as the proof that it was not touched.

## What runs here

One application moved its books from MariaDB to PostgreSQL on all three of its grounds, development, staging and
production. It was rehearsed twice on development first, each time from a fresh restore of production, and timed.

**One recorded state.** One row in the new store holds the move: `old`, `draining`, `drained` or `new`, with the
old store's change-log position at the end of the drain, and the times of the drain, the first boot on the new
store and the first write there. No row means `old`, so adding the table changes nothing.

**The drain closes writes at the one connection point.** Every write opens its connection through one function,
and that function lets a write through on the old store only in `old`, and on the new store only in `new`. From
`draining` until the first boot on the new store, neither store takes a write, and a write that tries is answered
with an error that says the books are moving. The drain then waits until no other session of the old store's write
login is open, so a door that connected before the drain has committed or failed. It compares every row of every
table between the two stores until there is no difference, sets the new store's sequences, and records `drained`
with the old store's change-log position. A failure leaves `draining` and says which step failed. In both
rehearsals the drain took 21 to 22 seconds.

**A boot guard in every service.** Each service carries its own setting for which store it writes to, and checks
it against the record at startup. On the new store it starts only from `drained` or `new`, and the first such
start writes `new`. On the old store it starts only from `old`, `draining` or `drained`. So a setting rendered
before the drain cannot move a ground that still has writes in flight, two services with different settings
cannot both run, and a stale setting cannot roll a ground back. Going back is one explicit verb, never a restart.

**The cheap way back closes at the first write.** On the new store, every write transaction stamps the first
write's time in the record inside its own transaction, so no write can commit without it. `undo` returns from
`new` to `drained` only while that stamp is empty; once it is set, `undo` refuses and names the way back that is
left, a restore. A read-only transaction never stamps.

**The old store's change log is the proof it was left untouched.** The first rehearsal compared table checksums
before and after, and one table's checksum moved with no change in the old store's change log. A checksum that
moves on its own proves nothing, so the evidence is the change log itself: no event on the application's data
after the position the drain recorded. Both rehearsals showed none, before an `undo` and after a write on the new
store.

**What the rehearsals found, fixed before the real moves.** The checksum above. A restore drops every grant, so a
grant made once by a schema revision was missing on a restored store; the drain now grants what it needs before
it closes anything. And a revision that granted on all tables at once refused on a restored store where some
copies belonged to another role; it grants table by table.

**After the move.** Staging and production then ran on the new store with no write on the old one since their
drains. A final dump of the old database was taken per ground and kept with the backups, and only then was the
old database dropped, with its logins and their vault items; the server that held nothing else was retired. The move's own record, its guard and
its verbs were removed with it, so nothing left in the application can open the old engine.

## The configuration, with example values

The record, one row:

```
state           old | draining | drained | new
oldlog_file     the old store's change-log file at the end of the drain
oldlog_pos      its position
drained_at      when the drain finished
moved_at        the first boot on the new store
first_write_at  the first write on the new store; set, it closes undo
```

Each service's setting, one line, rendered by whoever renders the service's environment:

```
STORE_OF_RECORD=new
```

The four verbs, each with a status check that prints the record and the old store's changes since the drain:

```
move status          the record, and every change to the old store since the drain
move drain --run     close writes, wait for open sessions, compare every row, set sequences, record drained
move undrain --run   back to old, from draining or drained
move undo --run      back to drained from new, only while the new store has taken no write
```

## The drill

[`drill-moving-a-store.sh`](drill-moving-a-store.sh) replays a move's events and refuses every rule a move must keep.

```
./drill-moving-a-store.sh check events.txt   # the real check: exit 0 when the move broke no rule
./drill-moving-a-store.sh selftest           # the check against an example move, passing and broken
```

The check refuses, each on its own line:

1. **a step out of order**: a drain from anything but `old`, `drained` from anything but `draining`, an undrain from
   `new`, an undo from anything but `new`;
2. **a drain that proved nothing**: `drained` recorded with a write session still open, or with row differences,
   or with no count of either;
3. **an early boot**: a service started on the new store from anything but `drained`, or on the old store after the
   move;
4. **a stray write**: a write committed on a store the record does not name;
5. **a late undo**: an undo after the new store took a write;
6. **a touched old store**: a change to the application's data on the old store after the drain's position.

`selftest` runs the check once on the example move, where it must pass, then once on a copy broken for each of the
six, where exactly that refusal must appear. `ARM=<name>` removes one guard from the check (`noorder`, `noparity`,
`noboot`, `nowrite`, `noundo`, `nountouched`), and the selftest then reports exactly that one case coming out wrong.
Exit 0 proved, 1 not, 2 could not run.

## What is still open

- **The render and the restart were not rehearsed.** The rehearsals started both services by hand on spare ports
  with the new settings. Placing the settings on a real ground and restarting its containers was first done on
  staging, for real.
- **One application, one pair of engines.** The pattern is written from one move. A store that other applications
  read directly needs each reader moved first, and an application with more than one write path needs every path
  to pass through the one connection point before the drain can close them all.
- **The check replays a log; it does not write one.** The move here kept its record in a table and its evidence in
  the old store's change log. Writing those as the event lines the drill reads is the step that would turn the
  drill into a check on a real move.
