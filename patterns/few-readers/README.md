# Encryption for few readers: records only their readers can open

## The problem

Most records are protected by who may reach them: the door decides who signs in ([The door](../the-door/README.md)),
the secret store decides which service reads which password ([Secrets and tokens](../secrets-and-tokens/README.md)).
For a few records that is not enough. A household's tax papers and pay statements should not be readable by the
service that stores them, by the agent that runs it, by whoever restores last week's backup, or by anyone who copies
the database. And files in an object store should not be readable by whoever holds a copy of the object server's
disk, or of its backup.

Access control cannot give that, because the service, its operator and its backups all hold the data. So the
pattern is: **seal the record with a key the store does not hold**. Two shapes are used, one for each problem:

- **A household's key.** Values are encrypted on the way in to the household's **public** key. The writer needs nobody
  present and cannot read back what it wrote; the private half is locked under a passphrase that no server, store or
  log has ever held, and only a person's browser opens it.
- **A customer-supplied key in the object store.** The service that writes files sends its own key with every write
  and every read; the object server encrypts with it and keeps no copy. The object server's disk and its backups hold
  only ciphertext, and the key is held somewhere else.

## What runs here

**The household store.** A finance application keeps each household's tax documents, pay statements and their PDFs.
The columns that carry amounts are sealed; the columns that say what a value is (the form, the box, the label, the
page's state) stay clear, so the application can list, sort and match without reading a figure. Each sealed value is
one armored OpenPGP message, encrypted by `gpg` to the household's public key in a keyring made for that one call and
thrown away, so no keyring accumulates keys a value could be encrypted to by mistake.

Measured in the application's schema on the day this was written: 53 migration files, five sealed columns (the
value of a document's box, a document's notes, a pay statement's line, a pay statement's PDF, and a hand-entered
value), plus sealed amounts inside one JSON column of check results. Measured on the development database the same
day: 8,360 values in those five columns, every one an armored OpenPGP message; one household, with one key.

Why `gpg` and not the database's own public-key functions: the household's key is a modern curve key, and the
database's crypto extension answered "unknown public-key encryption algorithm"; it handles only older key types.
The browser side was always going to be OpenPGP.js, which reads the curve, so one key and one library serve both ends.

**Where the household's key lives.** The household's row carries its name, its members and its key's fingerprint.
The key pair itself is never in a migration: a migration is a file in the repository, mirrored and kept forever, so a
key committed once could only be rotated by rotating the repository. The pair is placed per environment the way
every other secret is, and the public half travels with the private half: one pair, one placement, one thing to
rotate. If the placed pair's fingerprint differs from the one the row names, the service does not use it, so a second
household is never handed the first one's key.

**Who can read.** The service serves the household's private key, still locked, to a signed-in member, so the person
carries no key file between machines. Signing in decides who gets the locked key; the passphrase decides who can open
it, and the service has no verb that accepts a passphrase. The browser asks for the phrase and decrypts. The service
that wrote the rows cannot read them back, and neither can any agent. When an operator's agent once tried to total
some of these values on a development machine, it could not import the private key there: the design working as meant.
A figure in this store is checked by a household member at a screen, or by re-running the loader, which sees the plain
value while parsing, before sealing.

The cost is stated: the passphrase is held by the household and nowhere else, so a lost passphrase is lost records.
The backups hold the ciphertext and restore it faithfully ([Recovery targets](../recovery-targets/README.md)); they
cannot give back what only the passphrase opens.

**The object store.** The storage service writes every file to an S3-compatible object server. A backend may carry a
customer key (SSE-C): 32 random bytes. Every put and get on that backend's bucket sends it; the server encrypts on
write, decrypts on read, and does not keep it. A read without the key, or with a wrong one, is refused. A delete needs
no key. A key that is not 32 bytes stops the service at start, because a bad key would write files that can never be
read back.

Measured in the declarations on the day this was written: production's one backend is sealed; its key is an item in
the password manager, read into the production secret store's path for the storage service (whose policy reads that
path and nothing else) and rendered into the service's environment file; the service runs on a different machine from
the object server, which holds no copy. The restore verifier holds the key as a file, placed from the same item, to
read restored objects; that machine can therefore read every file, as it could before sealing, and nothing new is
exposed. Development's backend is not sealed: its object server is on the loopback, holds no sealed object, and the
key is deliberately not bound there, because development reads nothing of production. No named backend besides the
default exists yet.

**The proof that a bucket is sealed.** Weekly, the object server's newest backup is restored into a scratch server,
and every object of the bucket is read twice: without the key, which must be refused, and with it, which must return
bytes that hash to what the storage database recorded. An object that answers without the key fails the run. This
second read was added after an outage in which an object had been written in the clear: it read back equal with the
key, and only a read without one could show it.

**What this is not.** The secret store's own seal key and its data on the same disk are protected only as well as that
disk ([Secrets and tokens](../secrets-and-tokens/README.md)). A tenant's records are kept apart by the application
([Tenants](../tenants/README.md)), not by a key per tenant.

## The configuration, with example values

A sealed column, and the clear columns beside it:

```sql
CREATE TABLE document_field (
    id          SERIAL PRIMARY KEY,
    document_id INTEGER,
    box         TEXT,          -- clear: which box on the form
    label       TEXT,          -- clear: what the box is called
    enc         TEXT NOT NULL  -- armored OpenPGP, to the household's public key; this database cannot read it
);
```

The household row names its key; the pair is placed per environment, never in the schema:

```yaml
household:
  slug: h1
  key_id: AAAA1111BBBB2222CCCC3333DDDD4444EEEE5555   # the fingerprint; a placed pair with another one is not used
placed_per_environment:
  APP1_HOUSEHOLD_PUBLIC_KEY:  "secret:app1/production/household-public"    # one line of base64
  APP1_HOUSEHOLD_PRIVATE_KEY: "secret:app1/production/household-private"   # still locked by the passphrase
# the passphrase: in no file, no store, no variable and no log
```

The storage service's backends, with the key read from the secret store:

```yaml
S3_URL: https://objects.example.org
S3_BUCKET: app1-store
S3_SSE_C_KEY: "secret:storage/production/sse-c"      # 32 random bytes, base64; never on the object server
backends:                                            # more destinations, each optionally sealed
  archive:
    endpoint_url: https://archive.example.org
    bucket: app1-archive
    sse_c_key: "secret:storage/production/archive-sse-c"
```

## The drill

[`drill-few-readers.sh`](drill-few-readers.sh) reads a directory of SQL schema files, then checks those lines with
the ones you append from the database, the key pairs and the object store.

```
./drill-few-readers.sh facts app1 ./migrations > facts.txt      # sealed columns and keys in files; reads no value
# one line per sealed column, counted where the data is:
#   SELECT count(enc), count(*) FILTER (WHERE enc LIKE '-----BEGIN PGP MESSAGE-----%') FROM document_field;
echo "values app1 document_field.enc total=120 sealed=120" >> facts.txt
# one line per key pair, written where the pair is read (locked: gpg --list-packets reports the key protected):
echo "key app1 h1 fpr=AAAA1111BBBB2222CCCC3333DDDD4444EEEE5555 private=locked" >> facts.txt
echo "backend production default sse=1 key_at=password-manager,secret-store,service" >> facts.txt
echo "proof production default keyless=refused" >> facts.txt     # from the last read made without the key
./drill-few-readers.sh check facts.txt     # the real check: exit 0 when every promise holds
./drill-few-readers.sh selftest            # the collector, then the check against an example, passing and broken
```

The collector writes a `sealed` line for each column whose name says it holds ciphertext (`SEALED_RE`, default
`enc` or a name ending `_enc`), and a `keyblock` line for each file that carries a private key block. It splits each
file into statements at `;` after removing `--` comments, and reads a column from every item of a `CREATE TABLE`
body (the first on the `CREATE` line included, constraints left out), from `ALTER TABLE ... ADD [COLUMN]` (several
actions in one statement included) and from `ALTER TABLE ... RENAME [COLUMN] <old> TO <new>`. It does not read block
comments, or a `;` inside a quoted string or a function body; a file written that way can hide a column. A schema file
name with a space stops it.

The other lines are written by you. A `key` line's fingerprint is the full 40 hex digits. A `backend` line's `key_at`
lists every place the backend's key is held, each as one word of your choosing (`password-manager`, `secret-store`,
`service`, `verifier` in the examples), except one word the check reads: `object-server`, the machine that stores the
objects, which is refused. An unsealed backend is written `sse=0 key_at=none`; a sealed one must name a place.

The check refuses, each on its own line:

1. **a value in the clear**: a sealed column holding values that are not ciphertext;
2. **a key in the schema**: a private key in a schema file, which is copied everywhere and kept forever;
3. **one key for two owners**: two households in one store with the same key fingerprint;
4. **a readable key**: a private key the service stores without a passphrase, so the writer can read back;
5. **the key beside the data**: a sealed backend whose key is held on the object server itself;
6. **an unproven seal**: a sealed backend with no read without the key measured, or one that answered such a read.

`selftest` first runs the collector on two made-up migrations written in each form above and checks it reads the five
sealed columns, leaves out the clear ones, and finds a key pasted into a file; it runs the collector again with every
name counted as sealed, and checks that no constraint is read as a column; then it runs the check, on hand-written
facts, once on the example, where it must pass, and once on a copy broken for each of the six, where exactly that
refusal must appear. A collector that writes the wrong lines fails the selftest (exit 1). `ARM=<name>` removes one
guard (`noclear`, `noinrepo`, `noshared`, `noreadable`, `nobeside`, `nounproven`) and the selftest then reports
exactly that one case coming out wrong; `ARM` is refused outside the selftest. Exit 0 proved, 1 not, 2 could not run,
which includes: a malformed line (a fingerprint that is not 40 hex digits, more sealed values than values, a sealed
backend with `key_at=none`, an unsealed one naming a place); a second `values`, `key`, `backend` or `proof` line for
the same thing; a facts file with no sealed or backend line; a store with sealed columns and no key line; a sealed
column with no values line; and a values or proof line for something no sealed or backend line names. A refusal is
printed only once the facts file is known to be readable, so a run that exits 2 prints none.

Run here on the application's 53 migrations, the five columns' counts and the one key from the development database,
and the two backend lines from the declarations, the check refuses exactly one thing: production's backend, because
this page's measurement read nothing of production and so has no proof line for it. The weekly restore proof is where
that line comes from.

## What is still open

- **The collector reads plain statements.** A column added inside a function body, behind a block comment or after a
  `;` in a quoted string is not seen.
- **Sealed values inside a JSON column are not seen by the collector.** It reads column names; amounts sealed inside a
  JSON document are counted by hand.
- **The `readable` guard needs a key line written where the key is read.** On development the household row holds no
  key and the placed pair is readable only by the application's own account, so this page's run wrote the row's
  state (no private key stored) and did not measure the lock on the placed copy.
- **No second reader.** A household's records open with one passphrase. There is no escrow and no second key, so
  losing the passphrase loses the records.
- **The object store has one key per backend, not per tenant.** A tenant who wants a key of its own needs a backend of
  its own.
- **Rotation of the customer key is not built.** Changing it means reading every object with the old key and writing
  it with the new one; there is no verb for that yet, and the old key must be kept until it has run.
