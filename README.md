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

`KvStore.Server` is a GenServer that keeps the data in a plain map. Calls
go through its mailbox one at a time, so there are no races between
writers. The trade-off is that reads queue behind writes; a later step
moves reads to ETS.

## Roadmap

- [x] Scaffold + GenServer get/put/delete
- [ ] ETS-backed reads
- [ ] Key expiry
- [ ] Supervision + crash tests
- [ ] TCP server (bound to 127.0.0.1)
- [ ] Disk snapshots + polish
