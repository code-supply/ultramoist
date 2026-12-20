defmodule Ultramoist.WebSocketTest do
  use ExUnit.Case, async: true

  # @spec WS-DATA-001
  test "returns an increasing reconnect delay per attempt, capped at a maximum" do
    assert Ultramoist.WebSocket.backoff_delay(0) == 1_000
    assert Ultramoist.WebSocket.backoff_delay(1) == 2_000
    assert Ultramoist.WebSocket.backoff_delay(5) == 60_000
    assert Ultramoist.WebSocket.backoff_delay(10) == 60_000
  end

  # @spec WS-API-001
  test "reflects connected status once the transport reports connected" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    assert_receive {:transport_opened, _conn, _url}
    assert Ultramoist.WebSocket.status(pid) == :connected
  end

  # @spec TELEM-API-008
  test "emits telemetry once the transport reports connected" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    ref = :telemetry_test.attach_event_handlers(self(), [[:ultramoist, :web_socket, :connected]])
    on_exit(fn -> :telemetry.detach(ref) end)

    {:ok, _pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    assert_receive {[:ultramoist, :web_socket, :connected], ^ref, _measurements, metadata}
    assert metadata.url == "ws://fake"
  end

  # @spec TELEM-API-006
  test "emits telemetry for a successful connect attempt, naming the url" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    ref =
      :telemetry_test.attach_event_handlers(self(), [
        [:ultramoist, :web_socket, :connect_attempt, :stop]
      ])

    on_exit(fn -> :telemetry.detach(ref) end)

    {:ok, _pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    assert_receive {[:ultramoist, :web_socket, :connect_attempt, :stop], ^ref, measurements,
                    metadata}

    assert metadata.url == "ws://fake"
    assert metadata.outcome == :ok
    assert is_integer(measurements.duration)
  end

  # @spec TELEM-API-007
  test "emits telemetry for a failed connect attempt, naming the url and reason" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self(), fail_next_open: true)

    ref =
      :telemetry_test.attach_event_handlers(self(), [
        [:ultramoist, :web_socket, :connect_attempt, :stop]
      ])

    on_exit(fn -> :telemetry.detach(ref) end)

    {:ok, _pid} =
      Ultramoist.WebSocket.start_link(
        url: "ws://fake",
        transport: Ultramoist.FakeTransport,
        backoff_delay: fn _attempt -> 0 end
      )

    assert_receive {[:ultramoist, :web_socket, :connect_attempt, :stop], ^ref, _measurements,
                    metadata}

    assert metadata.url == "ws://fake"
    assert metadata.outcome == :error
    assert metadata.reason == :connection_refused
  end

  # @spec WS-API-007
  test "can be started under a registered name for other processes to call into" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, _pid} =
      Ultramoist.WebSocket.start_link(
        name: __MODULE__.NamedSocket,
        url: "ws://fake",
        transport: Ultramoist.FakeTransport
      )

    assert_receive {:transport_opened, _conn, _url}
    assert Ultramoist.WebSocket.status(__MODULE__.NamedSocket) == :connected
  end

  # @spec WS-API-008
  test "defaults to the configured Hyperliquid WebSocket URL when none is given" do
    Application.put_env(:ultramoist, :chain, :testnet)
    on_exit(fn -> Application.delete_env(:ultramoist, :chain) end)

    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, _pid} = Ultramoist.WebSocket.start_link(transport: Ultramoist.FakeTransport)

    assert_receive {:transport_opened, _conn, "wss://api.hyperliquid-testnet.xyz/ws"}
  end

  # @spec WS-API-005
  test "reports disconnected status before any connection is established" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self(), auto_connect: false)

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    assert Ultramoist.WebSocket.status(pid) == :disconnected
  end

  # @spec TELEM-API-009
  test "emits telemetry when the transport reports a disconnect" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(
        url: "ws://fake",
        transport: Ultramoist.FakeTransport,
        backoff_delay: fn _attempt -> 0 end
      )

    assert_receive {:transport_opened, conn, _url}

    ref =
      :telemetry_test.attach_event_handlers(self(), [[:ultramoist, :web_socket, :disconnected]])

    on_exit(fn -> :telemetry.detach(ref) end)

    send(pid, {:ws, conn, :disconnected})

    assert_receive {[:ultramoist, :web_socket, :disconnected], ^ref, _measurements, metadata}
    assert metadata.url == "ws://fake"
  end

  # @spec TELEM-API-010
  test "emits telemetry naming the computed delay and attempt count when a reconnect is scheduled" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(
        url: "ws://fake",
        transport: Ultramoist.FakeTransport,
        backoff_delay: fn _attempt -> 5_000 end
      )

    assert_receive {:transport_opened, conn, _url}

    ref =
      :telemetry_test.attach_event_handlers(self(), [
        [:ultramoist, :web_socket, :reconnect_scheduled]
      ])

    on_exit(fn -> :telemetry.detach(ref) end)

    send(pid, {:ws, conn, :disconnected})

    assert_receive {[:ultramoist, :web_socket, :reconnect_scheduled], ^ref, _measurements,
                    metadata}

    assert metadata.url == "ws://fake"
    assert metadata.delay_ms == 5_000
    assert metadata.attempt == 1
  end

  # @spec WS-API-002
  test "reconnects with a backoff delay after the transport reports a disconnect" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(
        url: "ws://fake",
        transport: Ultramoist.FakeTransport,
        backoff_delay: fn _attempt -> 0 end
      )

    assert_receive {:transport_opened, conn, _url}

    send(pid, {:ws, conn, :disconnected})
    assert Ultramoist.WebSocket.status(pid) == :reconnecting

    assert_receive {:transport_opened, _reconnected_conn, _url}
    assert Ultramoist.WebSocket.status(pid) == :connected
  end

  # @spec WS-API-010
  test "schedules another backoff retry instead of crashing when a reconnect attempt fails" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(
        url: "ws://fake",
        transport: Ultramoist.FakeTransport,
        backoff_delay: fn _attempt -> 0 end
      )

    assert_receive {:transport_opened, conn, _url}

    Ultramoist.FakeTransport.fail_next_open()
    send(pid, {:ws, conn, :disconnected})

    assert_receive {:transport_open_failed, _url}
    assert Process.alive?(pid)
    assert Ultramoist.WebSocket.status(pid) == :reconnecting

    assert_receive {:transport_opened, _reconnected_conn, _url}
    assert Ultramoist.WebSocket.status(pid) == :connected
  end

  # @spec WS-API-009
  test "ignores a stale event from a superseded connection instead of crashing" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    assert_receive {:transport_opened, _conn, _url}
    assert Ultramoist.WebSocket.status(pid) == :connected

    send(pid, {:ws, make_ref(), :disconnected})

    assert Process.alive?(pid)
    assert Ultramoist.WebSocket.status(pid) == :connected
  end

  test "ignores a raw socket message from a connection it gave up on instead of crashing" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    assert_receive {:transport_opened, _conn, _url}

    send(pid, {:ssl, make_ref(), "HTTP/1.1 101 Switching Protocols\r\n\r\n"})
    send(pid, {:ssl_closed, make_ref()})

    assert Ultramoist.WebSocket.status(pid) == :connected
    assert Process.alive?(pid)
  end

  # @spec TELEM-API-011
  test "emits telemetry naming the key, subscription, and outcome for a subscribe call" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    callback = fn _message -> :ok end
    subscription = %{"type" => "userFills"}

    assert_receive {:transport_opened, _conn, _url}
    assert Ultramoist.WebSocket.status(pid) == :connected

    ref = :telemetry_test.attach_event_handlers(self(), [[:ultramoist, :web_socket, :subscribe]])
    on_exit(fn -> :telemetry.detach(ref) end)

    assert :ok = Ultramoist.WebSocket.subscribe(pid, "user_fills", subscription, callback)

    assert_receive {[:ultramoist, :web_socket, :subscribe], ^ref, _measurements, metadata}
    assert metadata.url == "ws://fake"
    assert metadata.key == "user_fills"
    assert metadata.subscription == subscription
    assert metadata.outcome == :subscribed

    assert :ok = Ultramoist.WebSocket.subscribe(pid, "user_fills", subscription, callback)

    assert_receive {[:ultramoist, :web_socket, :subscribe], ^ref, _measurements, metadata2}
    assert metadata2.outcome == :noop
  end

  # @spec WS-API-004
  test "subscribing with an existing key is a no-op" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    callback = fn _message -> :ok end
    subscription = %{"type" => "userFills"}

    assert :ok = Ultramoist.WebSocket.subscribe(pid, "user_fills", subscription, callback)
    assert_receive {:frame_sent, _frame}

    assert :ok = Ultramoist.WebSocket.subscribe(pid, "user_fills", subscription, callback)
    refute_receive {:frame_sent, _}
  end

  # @spec SUB-API-004
  test "sends the subscribe envelope only once when a second key subscribes with identical content" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    callback = fn _message -> :ok end
    subscription = %{"type" => "userFills", "user" => "0xabc"}

    assert :ok = Ultramoist.WebSocket.subscribe(pid, {:tab, 1}, subscription, callback)
    assert_receive {:frame_sent, _frame}

    assert :ok = Ultramoist.WebSocket.subscribe(pid, {:tab, 2}, subscription, callback)
    refute_receive {:frame_sent, _}
  end

  # @spec SUB-API-005
  test "sends the unsubscribe envelope only after the last subscriber for that content unsubscribes" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    callback = fn _message -> :ok end
    subscription = %{"type" => "userFills", "user" => "0xabc"}

    :ok = Ultramoist.WebSocket.subscribe(pid, {:tab, 1}, subscription, callback)
    assert_receive {:frame_sent, _subscribe_frame}
    :ok = Ultramoist.WebSocket.subscribe(pid, {:tab, 2}, subscription, callback)

    assert :ok = Ultramoist.WebSocket.unsubscribe(pid, {:tab, 1})
    refute_receive {:frame_sent, _}

    assert :ok = Ultramoist.WebSocket.unsubscribe(pid, {:tab, 2})
    assert_receive {:frame_sent, frame}
    assert JSON.decode!(frame) == %{"method" => "unsubscribe", "subscription" => subscription}
  end

  # @spec TELEM-API-012
  test "emits telemetry naming the key and outcome for an unsubscribe call" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    assert_receive {:transport_opened, _conn, _url}

    callback = fn _message -> :ok end
    subscription = %{"type" => "userFills", "user" => "0xabc"}

    :ok = Ultramoist.WebSocket.subscribe(pid, {:tab, 1}, subscription, callback)
    assert_receive {:frame_sent, _subscribe_frame}
    :ok = Ultramoist.WebSocket.subscribe(pid, {:tab, 2}, subscription, callback)

    ref =
      :telemetry_test.attach_event_handlers(self(), [[:ultramoist, :web_socket, :unsubscribe]])

    on_exit(fn -> :telemetry.detach(ref) end)

    assert :ok = Ultramoist.WebSocket.unsubscribe(pid, {:tab, 1})

    assert_receive {[:ultramoist, :web_socket, :unsubscribe], ^ref, _measurements, metadata}
    assert metadata.url == "ws://fake"
    assert metadata.key == {:tab, 1}
    assert metadata.outcome == :noop

    assert :ok = Ultramoist.WebSocket.unsubscribe(pid, {:tab, 2})

    assert_receive {[:ultramoist, :web_socket, :unsubscribe], ^ref, _measurements, metadata2}
    assert metadata2.key == {:tab, 2}
    assert metadata2.outcome == :unsubscribed
  end

  # @spec WS-API-003
  test "resubscribes to all active subscriptions after reconnecting" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(
        url: "ws://fake",
        transport: Ultramoist.FakeTransport,
        backoff_delay: fn _attempt -> 0 end
      )

    assert_receive {:transport_opened, conn, _url}

    callback = fn _message -> :ok end
    subscription = %{"type" => "userFills"}

    assert :ok = Ultramoist.WebSocket.subscribe(pid, "user_fills", subscription, callback)
    assert_receive {:frame_sent, _frame}

    send(pid, {:ws, conn, :disconnected})
    assert_receive {:transport_opened, _reconnected_conn, _url}

    assert_receive {:frame_sent, _frame}
  end

  # @spec WS-API-003
  test "resubscribes only once per unique content after reconnecting, even with multiple local subscribers" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(
        url: "ws://fake",
        transport: Ultramoist.FakeTransport,
        backoff_delay: fn _attempt -> 0 end
      )

    assert_receive {:transport_opened, conn, _url}

    callback = fn _message -> :ok end
    subscription = %{"type" => "userFills"}

    :ok = Ultramoist.WebSocket.subscribe(pid, {:tab, 1}, subscription, callback)
    assert_receive {:frame_sent, _frame}
    :ok = Ultramoist.WebSocket.subscribe(pid, {:tab, 2}, subscription, callback)
    refute_receive {:frame_sent, _}

    send(pid, {:ws, conn, :disconnected})
    assert_receive {:transport_opened, _reconnected_conn, _url}

    assert_receive {:frame_sent, _frame}
    refute_receive {:frame_sent, _}
  end

  # @spec SUB-API-006
  test "replays the last matching message to a subscriber who joins existing content" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    assert_receive {:transport_opened, conn, _url}

    test_pid = self()
    callback1 = fn message -> send(test_pid, {:callback1_invoked, message}) end
    callback2 = fn message -> send(test_pid, {:callback2_invoked, message}) end
    subscription = %{"type" => "clearinghouseState", "user" => "0xabc", "dex" => ""}

    :ok = Ultramoist.WebSocket.subscribe(pid, {:tab, 1}, subscription, callback1)
    assert_receive {:frame_sent, _frame}

    incoming =
      JSON.encode!(%{
        "channel" => "clearinghouseState",
        "data" => %{"user" => "0xabc", "dex" => "", "clearinghouseState" => %{}}
      })

    send(pid, {:ws, conn, {:frame, incoming}})
    assert_receive {:callback1_invoked, _message}

    :ok = Ultramoist.WebSocket.subscribe(pid, {:tab, 2}, subscription, callback2)
    refute_receive {:frame_sent, _}

    assert_receive {:callback2_invoked, decoded}
    assert decoded == JSON.decode!(incoming)
  end

  # @spec SUB-API-007
  test "does not replay stale data to a new subscriber after every previous subscriber for that content has left" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    assert_receive {:transport_opened, conn, _url}

    test_pid = self()
    callback1 = fn message -> send(test_pid, {:callback1_invoked, message}) end
    callback2 = fn message -> send(test_pid, {:callback2_invoked, message}) end
    subscription = %{"type" => "clearinghouseState", "user" => "0xabc", "dex" => ""}

    :ok = Ultramoist.WebSocket.subscribe(pid, {:tab, 1}, subscription, callback1)
    assert_receive {:frame_sent, _subscribe_frame}

    incoming =
      JSON.encode!(%{
        "channel" => "clearinghouseState",
        "data" => %{"user" => "0xabc", "dex" => "", "clearinghouseState" => %{}}
      })

    send(pid, {:ws, conn, {:frame, incoming}})
    assert_receive {:callback1_invoked, _message}

    :ok = Ultramoist.WebSocket.unsubscribe(pid, {:tab, 1})
    assert_receive {:frame_sent, _unsubscribe_frame}

    :ok = Ultramoist.WebSocket.subscribe(pid, {:tab, 2}, subscription, callback2)
    assert_receive {:frame_sent, _fresh_subscribe_frame}
    refute_receive {:callback2_invoked, _}
  end

  # @spec SUB-API-001
  test "subscribe wraps the subscription in an envelope, sends it, and stores the callback" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    assert_receive {:transport_opened, _conn, _url}

    callback = fn _message -> :ok end
    subscription = %{"type" => "userFills", "user" => "0xabc"}

    assert :ok = Ultramoist.WebSocket.subscribe(pid, "userFills:0xabc", subscription, callback)

    assert_receive {:frame_sent, frame}
    assert JSON.decode!(frame) == %{"method" => "subscribe", "subscription" => subscription}
  end

  # @spec SUB-API-002
  test "invokes the matching subscription's callback when a message arrives" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    assert_receive {:transport_opened, conn, _url}

    test_pid = self()
    callback = fn message -> send(test_pid, {:callback_invoked, message}) end
    subscription = %{"type" => "userFills", "user" => "0xabc"}

    assert :ok = Ultramoist.WebSocket.subscribe(pid, "userFills:0xabc", subscription, callback)
    assert_receive {:frame_sent, _frame}

    incoming =
      JSON.encode!(%{"channel" => "userFills", "data" => %{"fills" => [], "user" => "0xabc"}})

    send(pid, {:ws, conn, {:frame, incoming}})

    assert_receive {:callback_invoked,
                    %{"channel" => "userFills", "data" => %{"fills" => [], "user" => "0xabc"}}}
  end

  # @spec SUB-API-008
  test "routes a candle frame to the subscription for its coin and interval, which it names as s and i" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    assert_receive {:transport_opened, conn, _url}

    test_pid = self()
    callback = fn message -> send(test_pid, {:callback_invoked, message}) end
    subscription = %{"type" => "candle", "coin" => "BTC", "interval" => "1m"}

    assert :ok = Ultramoist.WebSocket.subscribe(pid, "candle:BTC:1m", subscription, callback)
    assert_receive {:frame_sent, _frame}

    for {coin, interval} <- [{"ETH", "1m"}, {"BTC", "5m"}] do
      other =
        JSON.encode!(%{
          "channel" => "candle",
          "data" => %{"s" => coin, "i" => interval, "c" => "1"}
        })

      send(pid, {:ws, conn, {:frame, other}})
    end

    incoming =
      JSON.encode!(%{"channel" => "candle", "data" => %{"s" => "BTC", "i" => "1m", "c" => "2"}})

    send(pid, {:ws, conn, {:frame, incoming}})

    assert_receive {:callback_invoked,
                    %{"channel" => "candle", "data" => %{"s" => "BTC", "i" => "1m", "c" => "2"}}}

    refute_receive {:callback_invoked, _other}, 50
  end

  # @spec SUB-API-009
  test "routes a trades frame, which carries a list of trades, to the subscription for their coin" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    assert_receive {:transport_opened, conn, _url}

    test_pid = self()
    callback = fn message -> send(test_pid, {:callback_invoked, message}) end
    subscription = %{"type" => "trades", "coin" => "xyz:CRWD"}

    assert :ok = Ultramoist.WebSocket.subscribe(pid, "trades:xyz:CRWD", subscription, callback)
    assert_receive {:frame_sent, _frame}

    other =
      JSON.encode!(%{"channel" => "trades", "data" => [%{"coin" => "xyz:NET", "tid" => 1}]})

    send(pid, {:ws, conn, {:frame, other}})

    incoming =
      JSON.encode!(%{"channel" => "trades", "data" => [%{"coin" => "xyz:CRWD", "tid" => 2}]})

    send(pid, {:ws, conn, {:frame, incoming}})

    assert_receive {:callback_invoked,
                    %{"channel" => "trades", "data" => [%{"coin" => "xyz:CRWD", "tid" => 2}]}}

    refute_receive {:callback_invoked, _other}, 50
  end

  # @spec TELEM-API-013
  test "emits telemetry naming the channel and how many subscriptions a frame matched" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    assert_receive {:transport_opened, conn, _url}

    callback = fn _message -> :ok end
    subscription = %{"type" => "userFills", "user" => "0xabc"}

    assert :ok = Ultramoist.WebSocket.subscribe(pid, "userFills:0xabc", subscription, callback)
    assert_receive {:frame_sent, _frame}

    ref =
      :telemetry_test.attach_event_handlers(self(), [
        [:ultramoist, :web_socket, :frame_received]
      ])

    on_exit(fn -> :telemetry.detach(ref) end)

    incoming =
      JSON.encode!(%{"channel" => "userFills", "data" => %{"fills" => [], "user" => "0xabc"}})

    send(pid, {:ws, conn, {:frame, incoming}})

    assert_receive {[:ultramoist, :web_socket, :frame_received], ^ref, _measurements, metadata}
    assert metadata.url == "ws://fake"
    assert metadata.channel == "userFills"
    assert metadata.match_count == 1
  end

  # @spec SUB-API-005
  test "does not invoke a same-type subscription's callback when a message arrives for a different user" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    assert_receive {:transport_opened, conn, _url}

    test_pid = self()
    callback = fn message -> send(test_pid, {:callback_invoked, message}) end
    subscription = %{"type" => "clearinghouseState", "user" => "0xabc", "dex" => ""}

    assert :ok =
             Ultramoist.WebSocket.subscribe(
               pid,
               "clearinghouseState:0xabc",
               subscription,
               callback
             )

    assert_receive {:frame_sent, _frame}

    incoming =
      JSON.encode!(%{
        "channel" => "clearinghouseState",
        "data" => %{"user" => "0xother", "dex" => "", "clearinghouseState" => %{}}
      })

    send(pid, {:ws, conn, {:frame, incoming}})

    refute_receive {:callback_invoked, _}
  end

  # @spec SUB-API-003
  test "unsubscribe removes the subscription and sends an unsubscribe envelope" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    assert_receive {:transport_opened, _conn, _url}

    callback = fn _message -> :ok end
    subscription = %{"type" => "userFills", "user" => "0xabc"}

    assert :ok = Ultramoist.WebSocket.subscribe(pid, "userFills:0xabc", subscription, callback)
    assert_receive {:frame_sent, _subscribe_frame}

    assert :ok = Ultramoist.WebSocket.unsubscribe(pid, "userFills:0xabc")

    assert_receive {:frame_sent, frame}
    assert JSON.decode!(frame) == %{"method" => "unsubscribe", "subscription" => subscription}
  end

  # @spec SUB-API-004
  test "does not invoke the callback for a subscription that has been unsubscribed" do
    {:ok, _agent} = Ultramoist.FakeTransport.start(self())

    {:ok, pid} =
      Ultramoist.WebSocket.start_link(url: "ws://fake", transport: Ultramoist.FakeTransport)

    assert_receive {:transport_opened, conn, _url}

    test_pid = self()
    callback = fn message -> send(test_pid, {:callback_invoked, message}) end
    subscription = %{"type" => "userFills", "user" => "0xabc"}

    assert :ok = Ultramoist.WebSocket.subscribe(pid, "userFills:0xabc", subscription, callback)
    assert_receive {:frame_sent, _subscribe_frame}

    assert :ok = Ultramoist.WebSocket.unsubscribe(pid, "userFills:0xabc")
    assert_receive {:frame_sent, _unsubscribe_frame}

    incoming = JSON.encode!(%{"channel" => "userFills", "data" => %{"fills" => []}})
    send(pid, {:ws, conn, {:frame, incoming}})

    refute_receive {:callback_invoked, _}
  end

  # @spec WS-API-006
  test "connects to the real testnet WebSocket endpoint" do
    {:ok, conn} =
      Ultramoist.WebSocket.MintTransport.open(Ultramoist.Config.web_socket_url(:testnet), self())

    assert_receive {:ws, ^conn, :connected}

    Ultramoist.WebSocket.MintTransport.send_frame(conn, JSON.encode!(%{"method" => "ping"}))

    assert_receive {:ws, ^conn, {:frame, response}}, 5_000
    assert %{"channel" => "pong"} = JSON.decode!(response)
  end

  test "leaves unrelated messages in the mailbox instead of consuming them while awaiting the WebSocket upgrade" do
    send(self(), :unrelated_message)

    {:ok, conn} =
      Ultramoist.WebSocket.MintTransport.open(Ultramoist.Config.web_socket_url(:testnet), self())

    assert_receive {:ws, ^conn, :connected}
    assert_receive :unrelated_message
  end
end
