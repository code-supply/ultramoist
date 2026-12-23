defmodule Ultramoist.Http do
  @moduledoc false

  @behaviour Ultramoist.Http.Client

  # doubles Req's own 15_000ms default - real testnet latency has been observed
  # exceeding that default under load
  @receive_timeout 30_000

  @impl true
  def info_request(body, opts) do
    base_url = Keyword.fetch!(opts, :base_url)
    metadata = %{base_url: base_url, type: body["type"]}
    ensure_real_network_enabled!(opts, metadata)

    :telemetry.span([:ultramoist, :http, :info_request], metadata, fn ->
      result =
        unwrap(
          Req.post(base_url <> "/info",
            json: body,
            receive_timeout: @receive_timeout,
            retry: :transient
          )
        )

      {result, metadata}
    end)
  end

  @impl true
  def stats_request(type, opts) do
    base_url = Keyword.fetch!(opts, :base_url)
    metadata = %{base_url: base_url, type: type}
    ensure_real_network_enabled!(opts, metadata)

    :telemetry.span([:ultramoist, :http, :stats_request], metadata, fn ->
      {unwrap(Req.get(base_url <> "/" <> type, receive_timeout: @receive_timeout)), metadata}
    end)
  end

  @impl true
  def exchange_request(action, opts) do
    base_url = Keyword.fetch!(opts, :base_url)
    signature = Keyword.fetch!(opts, :signature)
    nonce = Keyword.fetch!(opts, :nonce)
    vault_address = Keyword.fetch!(opts, :vault_address)
    json_action = to_json(action)

    body = %{
      "action" => json_action,
      "signature" => signature,
      "nonce" => nonce,
      "vaultAddress" => vault_address
    }

    metadata = %{base_url: base_url, type: json_action["type"]}
    ensure_real_network_enabled!(opts, metadata)

    :telemetry.span([:ultramoist, :http, :exchange_request], metadata, fn ->
      result =
        unwrap(Req.post(base_url <> "/exchange", json: body, receive_timeout: @receive_timeout))

      {result, metadata}
    end)
  end

  # A test suite turns this off so a request that should have gone to a fake
  # fails at the call that made it, instead of reaching Hyperliquid.
  defp ensure_real_network_enabled!(opts, metadata) do
    enabled? =
      Keyword.get_lazy(opts, :real_network, fn ->
        Application.get_env(:ultramoist, :real_network, true)
      end)

    unless enabled?, do: raise("real network requests are disabled: #{inspect(metadata)}")
  end

  # The action as the JSON object Hyperliquid takes, for the HTTP client and the WebSocket one alike.
  def json_action(action), do: to_json(action)

  defp to_json(keyword_list) when is_list(keyword_list) do
    if Keyword.keyword?(keyword_list) do
      Map.new(keyword_list, fn {key, value} -> {to_string(key), to_json(value)} end)
    else
      Enum.map(keyword_list, &to_json/1)
    end
  end

  defp to_json(value), do: value

  defp unwrap({:ok, %Req.Response{status: status, body: response_body}})
       when status in 200..299 do
    {:ok, response_body}
  end

  defp unwrap({:ok, %Req.Response{status: status, body: response_body}}) do
    {:error, {status, response_body}}
  end

  defp unwrap({:error, reason}), do: {:error, reason}
end
