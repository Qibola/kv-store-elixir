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

## Roadmap

- [x] Scaffold + GenServer get/put/delete
- [x] ETS-backed reads
- [x] Key expiry
- [ ] Supervision + crash tests
- [ ] TCP server (bound to 127.0.0.1)
- [ ] Disk snapshots + polish
