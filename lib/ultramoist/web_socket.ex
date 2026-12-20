defmodule Ultramoist.WebSocket do
  @moduledoc false

  use GenServer

  @backoff_delays [1_000, 2_000, 5_000, 10_000, 30_000, 60_000]

  # @spec WS-DATA-001
  def backoff_delay(attempt) do
    Enum.at(@backoff_delays, attempt, List.last(@backoff_delays))
  end

  def start_link(opts) do
    {gen_opts, init_opts} = Keyword.split(opts, [:name])
    GenServer.start_link(__MODULE__, init_opts, gen_opts)
  end

  def status(pid), do: GenServer.call(pid, :status, :infinity)

  def subscribe(pid, key, subscription, callback) do
    GenServer.call(pid, {:subscribe, key, subscription, callback}, :infinity)
  end

  def unsubscribe(pid, key), do: GenServer.call(pid, {:unsubscribe, key}, :infinity)

  @impl true
  def init(opts) do
    url = Keyword.get_lazy(opts, :url, &Ultramoist.Config.web_socket_url/0)
    transport = Keyword.fetch!(opts, :transport)
    backoff_delay = Keyword.get(opts, :backoff_delay, &backoff_delay/1)

    state = %{
      url: url,
      transport: transport,
      conn: nil,
      status: :disconnected,
      reconnect_attempts: 0,
      backoff_delay: backoff_delay,
      subscriptions: %{},
      last_messages: %{}
    }

    {:ok, state, {:continue, :connect}}
  end

  @impl true
  def handle_continue(:connect, state) do
    {:noreply, attempt_connect(state)}
  end

  @impl true
  def handle_call(:status, _from, state) do
    {:reply, state.status, state}
  end

  # @spec WS-API-004
  @impl true
  def handle_call(
        {:subscribe, key, subscription, _callback},
        _from,
        %{subscriptions: subs} = state
      )
      when is_map_key(subs, key) do
    notify_subscribe(state, key, subscription, :noop)
    {:reply, :ok, state}
  end

  # @spec SUB-API-001
  # @spec SUB-API-004
  # @spec SUB-API-006
  def handle_call({:subscribe, key, subscription, callback}, _from, state) do
    already_subscribed? = has_subscription_content?(state.subscriptions, subscription)
    will_send? = state.status == :connected and not already_subscribed?

    if will_send?, do: send_envelope(state, "subscribe", subscription)
    notify_subscribe(state, key, subscription, if(will_send?, do: :subscribed, else: :noop))

    if cached = Map.get(state.last_messages, subscription), do: callback.(cached)

    entry = %{subscription: subscription, callback: callback}
    {:reply, :ok, %{state | subscriptions: Map.put(state.subscriptions, key, entry)}}
  end

  # @spec SUB-API-003
  # @spec SUB-API-005
  # @spec SUB-API-007
  @impl true
  def handle_call({:unsubscribe, key}, _from, state) do
    {entry, subscriptions} = Map.pop(state.subscriptions, key)
    still_subscribed? = entry && has_subscription_content?(subscriptions, entry.subscription)
    will_send? = entry && not still_subscribed?

    last_messages =
      if will_send? do
        send_envelope(state, "unsubscribe", entry.subscription)
        Map.delete(state.last_messages, entry.subscription)
      else
        state.last_messages
      end

    notify_unsubscribe(state, key, if(will_send?, do: :unsubscribed, else: :noop))

    {:reply, :ok, %{state | subscriptions: subscriptions, last_messages: last_messages}}
  end

  # @spec WS-API-001
  # @spec WS-API-003
  @impl true
  def handle_info({:ws, conn, :connected}, %{conn: conn} = state) do
    state.subscriptions
    |> Enum.map(fn {_key, %{subscription: subscription}} -> subscription end)
    |> Enum.uniq()
    |> Enum.each(fn subscription -> send_envelope(state, "subscribe", subscription) end)

    :telemetry.execute([:ultramoist, :web_socket, :connected], %{}, %{url: state.url})

    {:noreply, %{state | status: :connected, reconnect_attempts: 0}}
  end

  # @spec SUB-API-002
  # @spec SUB-API-006
  @impl true
  def handle_info({:ws, conn, {:frame, text}}, %{conn: conn} = state) do
    message = JSON.decode!(text)

    {last_messages, match_count} =
      Enum.reduce(state.subscriptions, {state.last_messages, 0}, fn
        {_key, %{subscription: subscription, callback: callback}}, {acc, count} ->
          if matches?(subscription, message) do
            callback.(message)
            {Map.put(acc, subscription, message), count + 1}
          else
            {acc, count}
          end
      end)

    :telemetry.execute([:ultramoist, :web_socket, :frame_received], %{}, %{
      url: state.url,
      channel: message["channel"],
      match_count: match_count
    })

    {:noreply, %{state | last_messages: last_messages}}
  end

  # @spec WS-API-002
  @impl true
  def handle_info({:ws, conn, :disconnected}, %{conn: conn} = state) do
    :telemetry.execute([:ultramoist, :web_socket, :disconnected], %{}, %{url: state.url})

    {:noreply, schedule_reconnect(state)}
  end

  def handle_info(:reconnect, state) do
    {:noreply, attempt_connect(state)}
  end

  # @spec WS-API-009
  @impl true
  def handle_info({:ws, _stale_conn, _event}, state) do
    {:noreply, state}
  end

  # A socket the transport gave up on can still deliver to this process, and an answer
  # that comes late is not ours. Only socket messages are ignored; anything else still fails.
  def handle_info({tag, _socket, _data}, state) when tag in [:ssl, :tcp, :ssl_error, :tcp_error],
    do: {:noreply, state}

  def handle_info({tag, _socket}, state) when tag in [:ssl_closed, :tcp_closed],
    do: {:noreply, state}

  defp attempt_connect(state) do
    metadata = %{url: state.url}

    :telemetry.span([:ultramoist, :web_socket, :connect_attempt], metadata, fn ->
      case state.transport.open(state.url, self()) do
        {:ok, conn} ->
          {%{state | conn: conn}, Map.put(metadata, :outcome, :ok)}

        {:error, reason} ->
          {schedule_reconnect(state), Map.merge(metadata, %{outcome: :error, reason: reason})}
      end
    end)
  end

  defp schedule_reconnect(state) do
    delay = state.backoff_delay.(state.reconnect_attempts)
    attempt = state.reconnect_attempts + 1
    Process.send_after(self(), :reconnect, delay)

    :telemetry.execute([:ultramoist, :web_socket, :reconnect_scheduled], %{}, %{
      url: state.url,
      delay_ms: delay,
      attempt: attempt
    })

    %{state | status: :reconnecting, reconnect_attempts: attempt}
  end

  defp has_subscription_content?(subscriptions, subscription) do
    Enum.any?(subscriptions, fn {_key, entry} -> entry.subscription == subscription end)
  end

  defp notify_subscribe(state, key, subscription, outcome) do
    :telemetry.execute([:ultramoist, :web_socket, :subscribe], %{}, %{
      url: state.url,
      key: key,
      subscription: subscription,
      outcome: outcome
    })
  end

  defp notify_unsubscribe(state, key, outcome) do
    :telemetry.execute([:ultramoist, :web_socket, :unsubscribe], %{}, %{
      url: state.url,
      key: key,
      outcome: outcome
    })
  end

  defp send_envelope(state, method, subscription) do
    frame = JSON.encode!(%{"method" => method, "subscription" => subscription})
    state.transport.send_frame(state.conn, frame)
  end

  # A candle frame names its coin and interval "s" and "i", where its subscription
  # calls them "coin" and "interval".
  @frame_fields %{"candle" => %{"coin" => "s", "interval" => "i"}}

  # @spec SUB-API-008
  # @spec SUB-API-009
  defp matches?(subscription, message) do
    data = routing_data(message["data"])

    subscription["type"] == message["channel"] and
      subscription
      |> Map.delete("type")
      |> Enum.all?(fn {key, value} ->
        data[get_in(@frame_fields, [message["channel"], key]) || key] == value
      end)
  end

  # A trades frame carries a list of trades, all for the subscribed coin.
  defp routing_data([first | _rest]), do: first
  defp routing_data(data), do: data
end
