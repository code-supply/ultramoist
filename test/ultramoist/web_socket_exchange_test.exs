defmodule Ultramoist.WebSocket.ExchangeTest do
  # async: false - Ultramoist.FakeTransport registers its fake connection by name
  use ExUnit.Case, async: false

  alias Ultramoist.WebSocket.Exchange

  @signature %{"r" => "0xaa", "s" => "0xbb", "v" => 27}

  defp connected do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    assert_receive {:transport_opened, conn, _url}
    {pid, conn}
  end

  defp respond(pid, conn, frame_text, response) do
    %{"id" => id} = JSON.decode!(frame_text)
    frame = JSON.encode!(%{"channel" => "post", "data" => %{"id" => id, "response" => response}})
    send(pid, {:ws, conn, {:frame, frame}})
  end

  defp exchange(pid, extra \\ []) do
    Task.async(fn ->
      Exchange.exchange_request(
        [type: "cancel", cancels: [[a: 0, o: 123]]],
        [web_socket: pid, signature: @signature, nonce: 1_797_000_000_000, vault_address: nil] ++
          extra
      )
    end)
  end

  # @spec WSP-API-006
  test "posts the signed action as the body the HTTP client would send, and returns the response's payload" do
    {pid, conn} = connected()
    caller = exchange(pid)

    assert_receive {:frame_sent, frame}

    assert %{
             "method" => "post",
             "request" => %{
               "type" => "action",
               "payload" => %{
                 "action" => %{"type" => "cancel", "cancels" => [%{"a" => 0, "o" => 123}]},
                 "signature" => @signature,
                 "nonce" => 1_797_000_000_000,
                 "vaultAddress" => nil
               }
             }
           } = JSON.decode!(frame)

    ok = %{
      "status" => "ok",
      "response" => %{"type" => "cancel", "data" => %{"statuses" => ["success"]}}
    }

    respond(pid, conn, frame, %{"type" => "action", "payload" => ok})

    assert {:ok, ^ok} = Task.await(caller)
  end

  # @spec WSP-API-007
  test "returns an error response's text as an error, and a transport failure as it is" do
    {pid, conn} = connected()
    caller = exchange(pid)
    assert_receive {:frame_sent, frame}
    respond(pid, conn, frame, %{"type" => "error", "payload" => "Order has invalid size."})
    assert {:error, "Order has invalid size."} = Task.await(caller)

    assert {:error, :timeout} = Task.await(exchange(pid, timeout: 20))
  end

  # @spec WSP-API-008
  test "leaves info and stats requests to the HTTP client, so it can stand in for it whole" do
    opts = [base_url: "http://unused.invalid", real_network: false]

    assert_raise RuntimeError, ~r/real network/, fn ->
      Exchange.info_request(%{"type" => "meta"}, opts)
    end

    assert_raise RuntimeError, ~r/real network/, fn ->
      Exchange.stats_request("vaults", opts)
    end
  end
end
