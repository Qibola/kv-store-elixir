# kv-store-elixir

A key-value store with expiry, reachable over TCP, written in Elixir.
It is a learning project for GenServer, ETS and supervisors.

## Usage

The project has no dependencies yet. From the repo root:

```
mix test
```

The application starts a default store, so in `iex -S mix`:

```elixir
KvStore.put(:greeting, "hello")
#=> :ok
KvStore.get(:greeting)
#=> {:ok, "hello"}
KvStore.delete(:greeting)
#=> :ok
KvStore.get(:greeting)
#=> :error
```

Keys and values can be any Elixir term. Every function also takes a
server as its first argument, so you can run separate stores side by side:

```elixir
{:ok, pid} = KvStore.Server.start_link(name: nil)
KvStore.put(pid, "a", 1)
```

### Expiry

`put/4` takes a `:ttl` in milliseconds. Once it passes, the key reads as
missing. With options, name the server explicitly (the default store is
`KvStore.Server`):

```elixir
KvStore.put(KvStore.Server, :session, "abc", ttl: 5_000)
KvStore.get(:session)
#=> {:ok, "abc"}
# ...five seconds later
KvStore.get(:session)
#=> :error
```

A plain `put` stores a key with no expiry and clears any earlier TTL.

### Over TCP

Set `KV_STORE_PORT` to serve the default store over TCP. The listener
binds to 127.0.0.1 only, so it is never reachable from other machines:

```
KV_STORE_PORT=4040 mix run --no-halt
```

Then, from another terminal, talk to it one line per request:

```
$ nc 127.0.0.1 4040
PUT greeting hello world
OK
GET greeting
VALUE hello world
PUTEX session 5000 abc
OK
DELETE greeting
OK
GET greeting
NOT_FOUND
```

| Request | Reply |
| --- | --- |
| `PING` | `PONG` |
| `GET <key>` | `VALUE <value>` or `NOT_FOUND` |
| `PUT <key> <value>` | `OK` |
| `PUTEX <key> <ttl_ms> <value>` | `OK` |
| `DELETE <key>` | `OK` |

Command words are case-insensitive. Keys cannot contain spaces; the value
is the rest of the line. Keys and values sent over TCP are strings, so
`GET greeting` over TCP and `KvStore.get(:greeting)` are different keys.
A bad request gets `ERROR <reason>` and the connection stays open.

### Snapshots

Set `KV_STORE_SNAPSHOT` to a file path to keep the default store across
restarts. The store loads the file on start, saves it every 30 seconds,
and saves once more on a clean shutdown (`data/` is in `.gitignore`):

```
KV_STORE_SNAPSHOT=data/kv.snapshot KV_STORE_PORT=4040 mix run --no-halt
```

You can also save on demand. For your own stores, pass the same options
to `KvStore.Store`:

```elixir
KvStore.snapshot()
#=> {:ok, 2}

{KvStore.Store,
 name: :my_store, snapshot_path: "data/my_store.snapshot", snapshot_interval: 10_000}
```

Without a snapshot path, `KvStore.snapshot/1` returns
`{:error, :no_snapshot_path}` and the store lives in memory only.

## How it works

`KvStore.Server` is a GenServer that owns a `:protected` ETS table.
Writes (`put`, `delete`) go through its mailbox one at a time, so the
server is the only writer and there are no races between writers.

Reads skip the mailbox. When the server is registered under an atom name
(the default store is `KvStore.Server`), its table gets the same name and
`KvStore.get/2` calls `:ets.lookup/2` in the caller's own process, so many
readers can work at once without queueing behind writes. A write replies
only after it has updated the table, so you always read your own writes.
An unnamed server (a bare pid) has no table name to look up, so reads
through a pid fall back to a call to the server.

Each row is `{key, value, expires_at}`, where `expires_at` is a monotonic
time in milliseconds or `:infinity`. Expiry is checked in two places.
Reads treat an expired row as missing, so a key disappears the moment its
TTL passes. The server also sweeps the table on a timer (every second by
default, set with `:sweep_interval`) and deletes expired rows with one
`:ets.select_delete/2`, so keys nobody reads again still free their memory.

### Supervision

An ETS table dies with the process that owns it, so a plain server crash
would lose every key. Each store is therefore a small supervision tree,
`KvStore.Store`, with two children under `:rest_for_one`:

1. `KvStore.TableKeeper` creates the table, makes itself the table's
   *heir*, and hands ownership to the server.
2. `KvStore.Server` claims the table from the keeper when it starts.

If the server crashes, ETS gives the table back to the keeper, the
supervisor restarts only the server, and the new server claims the same
table, so no data is lost. Reads by name keep working in between, since
the table never goes away. If the keeper itself crashes, the server is
restarted after it with a fresh, empty table.

Start your own store under a supervisor with
`{KvStore.Store, name: :my_store}`. A bare `KvStore.Server` still works on
its own, but then its data dies with it.

### TCP server

`KvStore.TcpServer` listens with `:gen_tcp` in `packet: :line` mode, so
each `recv` returns one whole request line. A linked acceptor process
loops on `accept`; each client then gets its own process under the
`KvStore.ConnectionSupervisor` `Task.Supervisor`, which owns the socket
and answers one reply per line until the client disconnects. A slow or
crashing client never blocks the listener or other clients.

Parsing lives in `KvStore.Protocol` as a pure function, so most protocol
tests need no socket. The socket tests start their own listener with
`port: 0` and read the ephemeral port back with `KvStore.TcpServer.port/1`.

### Disk snapshots

`KvStore.Snapshot` writes the table with `:erlang.term_to_binary/1`.
Expiry deadlines are monotonic times, which mean nothing in a new VM, so
the file stores each key's *remaining* TTL and loading turns it back into
a deadline on the new clock. Expired keys are left out. Each save writes a
temporary file and renames it over the old one, so a crash mid-write
never leaves a half-written snapshot.

In a `KvStore.Store`, the keeper loads the snapshot when it creates the
table, not the server. A server that restarts after a crash gets the live
table back from the keeper, so it never rolls back to an older snapshot.
The server traps exits so a supervisor shutdown runs `terminate/2`, which
saves a final snapshot; a crash skips that, since the keeper still holds
the data. A snapshot that exists but can't be read stops the store from
starting, rather than starting empty and later overwriting it. Only load
snapshots you wrote yourself: decoding a file can create atoms.

## Roadmap

- [x] Scaffold + GenServer get/put/delete
- [x] ETS-backed reads
- [x] Key expiry
- [x] Supervision + crash tests
- [x] TCP server (bound to 127.0.0.1)
- [x] Disk snapshots + polish
