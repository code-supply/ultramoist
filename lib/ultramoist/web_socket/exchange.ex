defmodule Ultramoist.WebSocket.Exchange do
  @moduledoc false

  # Sends a signed exchange action over a WebSocket, as Hyperliquid's "post" requests allow, in
  # place of an HTTP POST to /exchange. It takes the same options as `Ultramoist.Http.exchange_request/2`
  # (the signature, nonce and vault address) and plugs in the same way, as
  # `http: {Ultramoist.WebSocket.Exchange, web_socket: pid}`. The action is signed before it gets here.
  @behaviour Ultramoist.Http.Client

  @default_timeout 10_000

  # Only exchange actions go over the socket; the rest are the HTTP client's.
  @impl true
  def info_request(body, opts), do: Ultramoist.Http.info_request(body, opts)

  @impl true
  def stats_request(type, opts), do: Ultramoist.Http.stats_request(type, opts)

  @impl true
  def exchange_request(action, opts) do
    web_socket = Keyword.fetch!(opts, :web_socket)

    payload = %{
      "action" => Ultramoist.Http.json_action(action),
      "signature" => Keyword.fetch!(opts, :signature),
      "nonce" => Keyword.fetch!(opts, :nonce),
      "vaultAddress" => Keyword.fetch!(opts, :vault_address)
    }

    request = %{"type" => "action", "payload" => payload}

    case Ultramoist.WebSocket.post(
           web_socket,
           request,
           Keyword.get(opts, :timeout, @default_timeout)
         ) do
      {:ok, %{"type" => "action", "payload" => body}} -> {:ok, body}
      {:ok, %{"type" => "error", "payload" => text}} -> {:error, text}
      {:ok, other} -> {:error, {:unexpected_response, other}}
      {:error, reason} -> {:error, reason}
    end
  end
end
