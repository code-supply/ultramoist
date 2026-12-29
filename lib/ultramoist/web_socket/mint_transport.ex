defmodule Ultramoist.WebSocket.MintTransport do
  @moduledoc false

  require Mint.HTTP

  @behaviour Ultramoist.WebSocket.Transport

  alias Ultramoist.WebSocket.MintTransport.Loop

  @default_upgrade_timeout 5_000

  # The options exist so a test can point this at a local server with its own certificate
  # and a short wait; nothing in normal use passes them.
  @impl true
  def open(url, owner, opts \\ []) do
    uri = URI.parse(url)
    transport_opts = Keyword.get(opts, :transport_opts, [])
    upgrade_timeout = Keyword.get(opts, :upgrade_timeout, @default_upgrade_timeout)

    case Mint.HTTP.connect(:https, uri.host, uri.port, transport_opts: transport_opts) do
      {:ok, conn} -> upgrade(conn, uri.path, owner, upgrade_timeout)
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def send_frame(conn, frame), do: GenServer.cast(conn, {:send_frame, frame})

  @impl true
  def close(conn), do: GenServer.stop(conn)

  defp upgrade(conn, path, owner, upgrade_timeout) do
    case Mint.WebSocket.upgrade(:wss, conn, path, []) do
      {:ok, conn, ref} -> await_and_start_loop(conn, ref, owner, upgrade_timeout)
      {:error, conn, reason} -> give_up(conn, reason)
    end
  end

  defp await_and_start_loop(conn, ref, owner, upgrade_timeout) do
    case await_upgrade(conn, ref, upgrade_timeout) do
      {:ok, conn, websocket} ->
        {:ok, loop_pid} =
          Loop.start_link(conn: conn, ref: ref, websocket: websocket, owner: owner)

        # The socket can close between the upgrade and this hand-over, which is an ordinary
        # reconnect, not a crash of the client that is opening it.
        case Mint.HTTP.controlling_process(conn, loop_pid) do
          {:ok, ^conn} ->
            send(owner, {:ws, loop_pid, :connected})
            {:ok, loop_pid}

          {:error, reason} ->
            GenServer.stop(loop_pid)
            {:error, reason}
        end

      {:error, conn, reason} ->
        give_up(conn, reason)
    end
  end

  # A connection abandoned while still open keeps delivering to this process, and an answer
  # that comes late, as an exchange's does when it is busy, would reach the client's mailbox
  # as a raw socket message it has no clause for.
  defp give_up(conn, reason) do
    {:ok, _closed} = Mint.HTTP.close(conn)
    {:error, reason}
  end

  defp await_upgrade(conn, ref, upgrade_timeout, acc \\ %{}) do
    receive do
      message when Mint.HTTP.is_connection_message(conn, message) ->
        case Mint.WebSocket.stream(conn, message) do
          {:ok, conn, responses} ->
            acc = collect_upgrade_responses(acc, ref, responses)

            if acc[:done] do
              Mint.WebSocket.new(conn, ref, acc[:status], acc[:headers] || [])
            else
              await_upgrade(conn, ref, upgrade_timeout, acc)
            end

          {:error, conn, reason, _responses} ->
            {:error, conn, reason}

          :unknown ->
            await_upgrade(conn, ref, upgrade_timeout, acc)
        end
    after
      upgrade_timeout -> {:error, conn, :timeout}
    end
  end

  defp collect_upgrade_responses(acc, ref, responses) do
    Enum.reduce(responses, acc, fn
      {:status, ^ref, status}, acc -> Map.put(acc, :status, status)
      {:headers, ^ref, headers}, acc -> Map.put(acc, :headers, headers)
      {:done, ^ref}, acc -> Map.put(acc, :done, true)
      _other, acc -> acc
    end)
  end
end
