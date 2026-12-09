# What it costs: one yearly total by kind, and no ledger per item

## The problem

A platform run by one decider has few costs, and most of them are fixed: machines bought once, a few rented
machines, domain names, an internet line and some subscriptions. Tracking each of them through the year, item by
item and month by month, is the cost-tracking practice of a large organisation: tags on every resource, a budget
per team, a report per service. Here it would be a second ledger that copies the bank statements and goes stale the
first month nobody updates it.

Knowing nothing is no better. Without a total, nobody can say what the platform costs a year, whether a new machine
or a new tenant is affordable, or what a successor takes on. And a thing that costs money and is counted nowhere,
such as a rented machine kept after its service moved or a domain renewing for a client who left, is paid for
every year without anyone deciding to.

So the pattern is: **one total a year, by kind**: three sums (hardware, services, subscriptions) whose sum is the
year's figure, written once from the year's statements, and **every thing that
costs money named under one kind**, so the total is checked against the catalogue and not against memory.
**Per-item cost tracking is declined** ([What comes next](../what-comes-next/README.md)): an amount is written for
each kind, never for one item. The statements already hold each payment; this page keeps the three sums they are
read for.

## What runs here

**Three kinds, one number each.**

| Kind | What it holds |
|---|---|
| Hardware | Machines, drives and parts bought in the year, and the power protection they stand behind |
| Services | What is rented by the month or by use: cloud machines, the internet line at each site, electricity where it is metered for the machines, off-site storage |
| Subscriptions | Fixed fees on a calendar: domain names, the DNS provider, mail, code hosting, any paid software |

A thing belongs to the kind of the payment, not of its use: a rented cloud machine is a service, a bought one is
hardware in the year it was bought and costs nothing in the years after, until it is replaced. Hardware is counted
in the year it is paid, not spread across its life: a year with a new server is an expensive year, and the total
says so.

**What the total has to cover, measured in the configuration repository on the day this was written
(2026-12-09):** 16 machines in the catalogue, 2 of them rented from a cloud provider and 14 at the owner's sites (two
of those are storage appliances and two are development machines); 11 registered domain names, each a public zone
in the DNS declaration, all on one DNS provider. Each site's router is not in the inventory, so it is added by hand.
The subscriptions are not declared anywhere the configuration can read; they are listed by hand from the
statements.

**The amounts are not measured here.** No file in the configuration holds a price or a payment, and none should: an
amount comes from a statement, not from a declaration. The yearly figure is the operator's to write, by the method
below.

**The method, once a year.**

1. Take the year's statements: the bank, each card, each provider's invoices.
2. Put each payment for the platform under one of the three kinds. Personal payments and the tenants' own costs
   stay out.
3. Write the three sums, the currency and the date into the year's file. Nothing else is written per payment.
4. Name every thing that costs money under its kind, by name and without an amount: the machines and domains come
   from the catalogue, the services and subscriptions from the statements.
5. Run the drill. A machine or a domain it calls uncounted is either paid for and missing from the sums, or no
   longer needed: decide which, then add its `counted` line (and its cost to that kind's sum, if it was paid this
   year), or retire the thing.

## The configuration, with example values

The year's file, kept beside the catalogue in the configuration repository (the amounts are examples, not this
platform's):

```
# costs-2026: the platform's yearly total, written from the year's statements
year 2026 written=2026-12-15 currency=EUR
total hardware 1800
total services 540.00
total subscriptions 210.50
counted hardware machine:server-a
counted hardware machine:server-b
counted services machine:cloud1
counted services service:internet-site1
counted subscriptions domain:example.org
counted subscriptions service:mail-provider
```

A thing bought in an earlier year still has a `counted hardware` line with nothing new in that year's sum: it is
named so that the drill knows it was looked at, not because it cost anything this year.

## The drill

[`drill-costs.sh`](drill-costs.sh) reads the catalogue (an Ansible INI inventory for the machines, a DNS-as-code
directory for the domains), adds the lines you write, and checks the year's file against both.

```
./drill-costs.sh facts inventory ./inventory.ini > facts.txt &&   # every machine
./drill-costs.sh facts zones ./dns/public >> facts.txt &&         # every registered domain
echo "thing machine router-site1" >> facts.txt &&                 # what the catalogue does not hold
echo "thing service mail-provider" >> facts.txt &&                # each service or subscription from the statements
cat costs-2026.txt >> facts.txt &&
./drill-costs.sh check facts.txt     # the real check: exit 0 when every promise holds
./drill-costs.sh selftest            # both collectors, then the check against an example, passing and broken
```

A collector that fails (exit 2) may already have written some lines, so the commands are chained with `&&` and a
facts file from a failed run is thrown away, never checked.

The inventory collector writes one line per host, once, whatever groups it is in, and stops on a host range it does
not expand, a section it does not know, or a line that is not an INI host (a YAML inventory). The zone collector
reads the names of the files in a directory that end in `.yaml`, `.yml`, `.json`, `.zone` or `.db` or start with
`db.`, one zone each, and drops that suffix or prefix; any other file is skipped. Text after a ` #` on a line is a
comment. An amount is a number with at most two decimals and no
thousands separator; anything else stops the check (exit 2), as does an impossible date, a second total for one kind
or a second year in one file.

The check refuses, each on its own line:

1. **no total**: no year line, or a kind with no total;
2. **uncounted**: a machine, domain or service that is named under no kind;
3. **counted twice**: one thing named under two kinds;
4. **gone**: a thing named under a kind that is in no catalogue line, such as a machine retired since;
5. **an amount for one item**: a `counted` line with anything after the name, since per-item tracking is declined;
6. **stale**: a total written more than 400 days ago, dated after today (`TODAY`, default the system's date), or
   written in neither its own year nor the next (last year's file with only the date changed).

`selftest` first runs the inventory collector on a made-up inventory (a host with no group, one host in two groups,
a host with a port, variables and children; a host range and a YAML inventory must stop it) and the zone collector
on a made-up directory (a hidden file, a README and a subdirectory it must skip, a `db.` prefix and a capital letter
it must undo); then it runs the check on hand-written facts, once as they are, where it must pass, and once broken
in nine ways, where exactly that refusal must appear. `ARM=<name>` removes one guard (`nototal`, `nouncounted`, `notwice`,
`nogone`, `noperitem`, `nostale`) and the selftest then reports exactly that guard's cases coming out wrong; `ARM`
is refused outside the selftest. Exit 0 proved, 1 not, 2 could not run.

Run here on the configuration repository's inventory and DNS declaration, with no year's file: the collectors
write 16 machines and 11 domains, and the check refuses four times for the total (no year line, and no total for
any of the three kinds) and 27 times for a thing counted under no kind. That is the state this page records: the
method is written and the yearly total is not yet.

## What is still open

- **This platform's total is not written.** The amounts are the operator's, from the statements; until the first
  year's file exists the drill refuses, as it should.
- **Subscriptions are not declared anywhere.** They are listed by hand each year, so a subscription missing from the
  statements' reading is missing from the drill too; only the machines and domains are checked against a source the
  configuration keeps.
- **The tenants' costs are not split out.** A tenant's share of a machine is not computed; the total is the
  platform's, and pricing a tenant is the firm's decision, not a pattern.
