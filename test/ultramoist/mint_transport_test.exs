defmodule Ultramoist.MintTransportTest do
  use ExUnit.Case, async: true

  alias Ultramoist.WebSocket.MintTransport

  @websocket_guid "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
  @own_certificate [transport_opts: [verify: :verify_none]]

  # A TLS server that accepts the connection and reads the upgrade request, but answers it
  # only after a delay, as an exchange does while it is busy. It tells the test when it has.
  # Afterwards it either stays open or closes the connection at once.
  defp start_server(answer_delay_ms, after_answer \\ :stay_open) do
    %{server_config: server_config} =
      :public_key.pkix_test_data(%{
        server_chain: %{root: [key: {:rsa, 2048, 17}], peer: [key: {:rsa, 2048, 17}]},
        client_chain: %{root: [], peer: []}
      })

    {:ok, listen_socket} =
      :ssl.listen(
        0,
        [:binary, active: false, reuseaddr: true, ip: {127, 0, 0, 1}] ++ server_config
      )

    {:ok, {_address, port}} = :ssl.sockname(listen_socket)
    test = self()

    spawn_link(fn ->
      {:ok, accepted} = :ssl.transport_accept(listen_socket)
      {:ok, socket} = :ssl.handshake(accepted)
      request = read_request(socket, "")
      Process.sleep(answer_delay_ms)
      :ssl.send(socket, upgrade_answer(request))
      send(test, :late_answer_sent)

      case after_answer do
        :close -> :ssl.close(socket)
        :stay_open -> Process.sleep(2_000)
      end
    end)

    "wss://127.0.0.1:#{port}/ws"
  end

  defp read_request(socket, received) do
    if String.contains?(received, "\r\n\r\n") do
      received
    else
      {:ok, more} = :ssl.recv(socket, 0, 5_000)
      read_request(socket, received <> more)
    end
  end

  defp upgrade_answer(request) do
    [_, key] = Regex.run(~r/sec-websocket-key: (\S+)/i, request)
    accept = Base.encode64(:crypto.hash(:sha, key <> @websocket_guid))

    "HTTP/1.1 101 Switching Protocols\r\nconnection: upgrade\r\nupgrade: websocket\r\n" <>
      "sec-websocket-accept: #{accept}\r\n\r\n"
  end

  test "gives up on an upgrade that is not answered within the time it is given" do
    url = start_server(400)

    assert {:error, :timeout} =
             MintTransport.open(url, self(), [upgrade_timeout: 100] ++ @own_certificate)
  end

  test "closes a connection it gave up on, so the late answer is not delivered to its caller" do
    url = start_server(400)

    assert {:error, :timeout} =
             MintTransport.open(url, self(), [upgrade_timeout: 100] ++ @own_certificate)

    assert_receive :late_answer_sent, 2_000
    refute_receive {:ssl, _socket, _answer}, 300
    refute_receive {:ssl_closed, _socket}, 100
  end

  test "reports a connection that closes straight after the upgrade, instead of crashing" do
    url = start_server(0, :close)

    case MintTransport.open(url, self(), @own_certificate) do
      {:error, _reason} -> :ok
      {:ok, loop} -> assert_receive {:ws, ^loop, :disconnected}, 2_000
    end
  end
end
