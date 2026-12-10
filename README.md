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

## Roadmap

- [x] Scaffold + GenServer get/put/delete
- [x] ETS-backed reads
- [ ] Key expiry
- [ ] Supervision + crash tests
- [ ] TCP server (bound to 127.0.0.1)
- [ ] Disk snapshots + polish
