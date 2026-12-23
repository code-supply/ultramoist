defmodule Ultramoist.WebSocketPostTest do
  # async: false - Ultramoist.FakeTransport registers its fake connection by name
  use ExUnit.Case, async: false

  @request %{"type" => "action", "payload" => %{"action" => %{"type" => "order"}, "nonce" => 1}}

  defp connected do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    assert_receive {:transport_opened, conn, _url}
    assert Ultramoist.WebSocket.status(pid) == :connected
    {pid, conn}
  end

  defp reply(pid, conn, id, response) do
    frame = JSON.encode!(%{"channel" => "post", "data" => %{"id" => id, "response" => response}})
    send(pid, {:ws, conn, {:frame, frame}})
  end

  # @spec WSP-API-001
  test "sends a request as a post frame and returns the response that carries its id" do
    {pid, conn} = connected()
    caller = Task.async(fn -> Ultramoist.WebSocket.post(pid, @request, 1_000) end)

    assert_receive {:frame_sent, frame}
    assert %{"method" => "post", "id" => id, "request" => @request} = JSON.decode!(frame)
    assert is_integer(id)

    response = %{"type" => "action", "payload" => %{"status" => "ok"}}
    reply(pid, conn, id, response)

    assert {:ok, ^response} = Task.await(caller)
  end

  # @spec WSP-API-002
  test "answers not connected, and sends nothing, while the socket is down" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self(), auto_connect: false)

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    assert_receive {:transport_opened, _conn, _url}
    assert {:error, :not_connected} = Ultramoist.WebSocket.post(pid, @request, 1_000)
    refute_receive {:frame_sent, _frame}, 20
  end

  # @spec WSP-API-003
  test "answers a timeout when no response comes, and ignores one that comes late" do
    {pid, conn} = connected()

    assert {:error, :timeout} = Ultramoist.WebSocket.post(pid, @request, 30)
    assert_receive {:frame_sent, frame}
    %{"id" => id} = JSON.decode!(frame)

    reply(pid, conn, id, %{"type" => "action", "payload" => %{}})
    assert Ultramoist.WebSocket.status(pid) == :connected
  end

  # @spec WSP-API-004
  test "gives each of several waiting posts the response with its own id, whatever the order they come in" do
    {pid, conn} = connected()

    first = Task.async(fn -> Ultramoist.WebSocket.post(pid, Map.put(@request, "n", 1), 1_000) end)
    assert_receive {:frame_sent, first_frame}

    second =
      Task.async(fn -> Ultramoist.WebSocket.post(pid, Map.put(@request, "n", 2), 1_000) end)

    assert_receive {:frame_sent, second_frame}

    %{"id" => first_id} = JSON.decode!(first_frame)
    %{"id" => second_id} = JSON.decode!(second_frame)
    assert first_id != second_id

    reply(pid, conn, second_id, %{"type" => "action", "payload" => "second"})
    reply(pid, conn, first_id, %{"type" => "action", "payload" => "first"})

    assert {:ok, %{"payload" => "first"}} = Task.await(first)
    assert {:ok, %{"payload" => "second"}} = Task.await(second)
  end

  # @spec WSP-API-005
  test "answers disconnected to the posts still waiting when the socket drops" do
    {pid, conn} = connected()
    caller = Task.async(fn -> Ultramoist.WebSocket.post(pid, @request, 5_000) end)
    assert_receive {:frame_sent, _frame}

    send(pid, {:ws, conn, :disconnected})

    assert {:error, :disconnected} = Task.await(caller)
  end
end
