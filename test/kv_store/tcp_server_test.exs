defmodule KvStore.TcpServerTest do
  use ExUnit.Case, async: true

  setup context do
    store = :"kv_#{context.test}"
    start_supervised!({KvStore.Store, name: store, sweep_interval: :infinity})
    server = start_supervised!({KvStore.TcpServer, port: 0, store: store})
    %{store: store, server: server, port: KvStore.TcpServer.port(server)}
  end

  defp connect(port) do
    {:ok, socket} =
      :gen_tcp.connect(~c"127.0.0.1", port, [:binary, packet: :line, active: false])

    socket
  end

  defp request(socket, line) do
    :ok = :gen_tcp.send(socket, line <> "\r\n")
    {:ok, reply} = :gen_tcp.recv(socket, 0, 1_000)
    String.trim_trailing(reply, "\r\n")
  end

  test "listens on an ephemeral port on loopback only", %{port: port, server: server} do
    assert port > 0
    {:ok, {ip, ^port}} = :inet.sockname(:sys.get_state(server).socket)
    assert ip == {127, 0, 0, 1}
  end

  test "put, get and delete over a connection", %{port: port, store: store} do
    socket = connect(port)

    assert request(socket, "PING") == "PONG"
    assert request(socket, "GET greeting") == "NOT_FOUND"
    assert request(socket, "PUT greeting hello world") == "OK"
    assert request(socket, "get greeting") == "VALUE hello world"
    assert KvStore.get(store, "greeting") == {:ok, "hello world"}
    assert request(socket, "DELETE greeting") == "OK"
    assert request(socket, "GET greeting") == "NOT_FOUND"
  end

  test "PUTEX keys expire", %{port: port} do
    socket = connect(port)

    assert request(socket, "PUTEX token 30 abc") == "OK"
    assert request(socket, "GET token") == "VALUE abc"
    Process.sleep(50)
    assert request(socket, "GET token") == "NOT_FOUND"
  end

  test "bad requests get an error and keep the connection open", %{port: port} do
    socket = connect(port)

    assert request(socket, "FLY away") == "ERROR unknown command FLY"
    assert request(socket, "PUTEX k soon v") == "ERROR usage: PUTEX <key> <ttl_ms> <value>"
    assert request(socket, "PING") == "PONG"
  end

  test "clients are served independently", %{port: port} do
    a = connect(port)
    b = connect(port)

    assert request(a, "PUT shared 1") == "OK"
    assert request(b, "GET shared") == "VALUE 1"

    :ok = :gen_tcp.close(a)
    assert request(b, "PING") == "PONG"
  end

  test "values put from Elixir are sent on one line", %{port: port, store: store} do
    :ok = KvStore.put(store, "map", %{a: 1})
    :ok = KvStore.put(store, "lines", "one\ntwo")
    socket = connect(port)

    assert request(socket, "GET map") == "VALUE %{a: 1}"
    assert request(socket, "GET lines") == ~s(VALUE "one\\ntwo")
  end
end
