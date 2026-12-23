defmodule Ultramoist.Orders.Order do
  @moduledoc false

  require Logger

  # @spec ORD-DATA-001
  # @spec ORD-DATA-008
  # @spec ORD-DATA-015
  # @spec ORD-DATA-016
  def build_place_action(asset_index, is_buy, limit_px, sz, opts \\ []) do
    reduce_only = Keyword.get(opts, :reduce_only, false)
    time_in_force = Keyword.get(opts, :time_in_force)
    client_id = Keyword.get(opts, :client_id)

    [
      type: "order",
      orders: [
        order_spec(asset_index, is_buy, limit_px, sz, reduce_only, time_in_force, client_id)
      ],
      grouping: "na"
    ]
  end

  # @spec ORD-DATA-019
  # @spec ORD-DATA-020
  def build_place_stop_action(asset_index, is_buy, trigger_px, limit_px, sz) do
    [
      type: "order",
      orders: [
        [
          a: asset_index,
          b: is_buy,
          p: limit_px,
          s: sz,
          r: true,
          t: [trigger: [isMarket: true, triggerPx: trigger_px, tpsl: "sl"]]
        ]
      ],
      grouping: "na"
    ]
  end

  def build_trailing_stop_action(
        asset_index,
        is_buy,
        sz,
        reduce_only,
        {kind, distance},
        activation_px
      ) do
    [
      type: "trailingStop",
      asset: asset_index,
      isBuy: is_buy,
      sz: sz,
      reduceOnly: reduce_only,
      retracement: [{kind, distance}],
      activationPx: activation_px
    ]
  end

  # @spec ORD-DATA-010
  def build_batch_place_action(orders) do
    [
      type: "order",
      orders:
        Enum.map(orders, fn {asset_index, is_buy, limit_px, sz} ->
          order_spec(asset_index, is_buy, limit_px, sz, false, nil)
        end),
      grouping: "na"
    ]
  end

  # Replaces a resting order with the one described. `always_place: true` asks for the new order to be placed
  # even if the old one could not be cancelled; Hyperliquid wants the field left out, not false, when it is not.
  # @spec MOD-DATA-001
  # @spec MOD-DATA-002
  # @spec MOD-DATA-003
  def build_modify_action(order_id, asset_index, is_buy, limit_px, sz, opts \\ []) do
    spec =
      order_spec(
        asset_index,
        is_buy,
        limit_px,
        sz,
        Keyword.get(opts, :reduce_only, false),
        Keyword.get(opts, :time_in_force),
        Keyword.get(opts, :client_id)
      )

    action = [type: "modify", oid: order_id, order: spec]
    if Keyword.get(opts, :always_place), do: action ++ [a: true], else: action
  end

  defp order_spec(asset_index, is_buy, limit_px, sz, reduce_only, time_in_force, client_id \\ nil) do
    base = [
      a: asset_index,
      b: is_buy,
      p: limit_px,
      s: sz,
      r: reduce_only,
      t: [limit: [tif: tif(time_in_force)]]
    ]

    if client_id, do: base ++ [c: client_id], else: base
  end

  defp tif(:post_only), do: "Alo"
  defp tif(:ioc), do: "Ioc"
  defp tif(nil), do: "Gtc"

  # @spec ORD-DATA-002
  # @spec ORD-DATA-006
  def parse_place_response(%{"response" => %{"data" => %{"statuses" => [status]}}}) do
    parse_status(status)
  end

  # @spec ORD-DATA-009
  def parse_place_response(%{"status" => "err", "response" => reason}) do
    {:error, reason}
  end

  # @spec ORD-DATA-011
  def parse_batch_place_response(%{"response" => %{"data" => %{"statuses" => statuses}}}) do
    Enum.map(statuses, &parse_status/1)
  end

  # @spec ORD-DATA-012
  def parse_batch_place_response(%{"status" => "err", "response" => reason}) do
    {:error, reason}
  end

  defp parse_status(%{"resting" => %{"oid" => order_id}}), do: {:ok, order_id}
  defp parse_status(%{"filled" => %{"oid" => order_id}}), do: {:ok, order_id}
  defp parse_status(%{"error" => reason}), do: {:error, reason}

  # @spec LEV-DATA-001
  def build_update_leverage_action(opts) do
    [
      type: "updateLeverage",
      asset: Keyword.fetch!(opts, :asset_index),
      isCross: Keyword.fetch!(opts, :is_cross),
      leverage: Keyword.fetch!(opts, :leverage)
    ]
  end

  # @spec LEV-DATA-001
  def parse_update_leverage_response(%{"response" => %{"type" => "default"}}) do
    :ok
  end

  def parse_update_leverage_response(%{"status" => "err", "response" => reason}) do
    {:error, reason}
  end

  # @spec ORD-DATA-004
  def build_cancel_action(asset_index, order_id, opts \\ []) do
    build_batch_cancel_action([{asset_index, order_id}], opts)
  end

  # @spec ORD-DATA-013
  def build_batch_cancel_action(cancels, opts \\ []) do
    action = [
      type: "cancel",
      cancels: Enum.map(cancels, fn {asset_index, order_id} -> [a: asset_index, o: order_id] end)
    ]

    if Keyword.get(opts, :fast), do: action ++ [f: true], else: action
  end

  # @spec ORD-DATA-005
  def parse_cancel_response(%{"response" => %{"data" => %{"statuses" => ["success"]}}}) do
    :ok
  end

  # @spec ORD-DATA-007
  def parse_cancel_response(%{
        "response" => %{"data" => %{"statuses" => [%{"error" => reason}]}}
      }) do
    {:error, reason}
  end

  # @spec ORD-DATA-014
  def parse_batch_cancel_response(%{"response" => %{"data" => %{"statuses" => statuses}}}) do
    Enum.map(statuses, &parse_cancel_status/1)
  end

  # @spec ORD-DATA-022
  def parse_batch_cancel_response(%{"status" => "err", "response" => reason}) do
    {:error, reason}
  end

  defp parse_cancel_status("success"), do: :ok
  defp parse_cancel_status(%{"error" => reason}), do: {:error, reason}

  # @spec ORD-API-001
  # @spec ORD-API-004
  # @spec ORD-API-007
  # @spec ORD-API-008
  def place_limit(cache_pid, coin, is_buy, limit_px, sz, opts) do
    with {:ok, %{asset_index: asset_index, size_decimals: size_decimals}} <-
           Ultramoist.AssetCache.lookup(cache_pid, coin) do
      formatted_price = format_price(limit_px, size_decimals)
      formatted_size = format_size(sz, size_decimals)

      action =
        build_place_action(asset_index, is_buy, formatted_price, formatted_size,
          reduce_only: Keyword.get(opts, :reduce_only, false),
          time_in_force: Keyword.get(opts, :time_in_force),
          client_id: Keyword.get(opts, :client_id)
        )

      with {:ok, response} <- sign_and_submit(action, opts) do
        parse_place_response(response)
      end
    end
  end

  # @spec MOD-API-001
  def modify(cache_pid, coin, order_id, is_buy, limit_px, sz, opts) do
    with {:ok, %{asset_index: asset_index, size_decimals: size_decimals}} <-
           Ultramoist.AssetCache.lookup(cache_pid, coin) do
      action =
        build_modify_action(
          order_id,
          asset_index,
          is_buy,
          format_price(limit_px, size_decimals),
          format_size(sz, size_decimals),
          Keyword.take(opts, [:reduce_only, :time_in_force, :client_id, :always_place])
        )

      with {:ok, response} <- sign_and_submit(action, Keyword.drop(opts, [:always_place])) do
        parse_modify_response(response)
      end
    end
  end

  # What Hyperliquid answers, seen on testnet (its documentation shows no modify response): done is
  # `"status": "ok"` with a response of type "default" and no order id, because a modify is a cancel and a
  # new order, so the order has a new id (and the time of the modify); a refusal is `"status": "err"` with
  # the reason as the response. To keep hold of the order, give it a client id and modify by that.
  # @spec MOD-DATA-004
  def parse_modify_response(%{"status" => "ok", "response" => %{"type" => "default"}}), do: :ok
  def parse_modify_response(%{"status" => "err", "response" => reason}), do: {:error, reason}

  # @spec ORD-API-009
  def place_stop(cache_pid, coin, is_buy, trigger_px, limit_px, sz, opts) do
    with {:ok, %{asset_index: asset_index, size_decimals: size_decimals}} <-
           Ultramoist.AssetCache.lookup(cache_pid, coin) do
      formatted_trigger_price = format_price(trigger_px, size_decimals)
      formatted_limit_price = format_price(limit_px, size_decimals)
      formatted_size = format_size(sz, size_decimals)

      action =
        build_place_stop_action(
          asset_index,
          is_buy,
          formatted_trigger_price,
          formatted_limit_price,
          formatted_size
        )

      with {:ok, response} <- sign_and_submit(action, opts) do
        parse_place_response(response)
      end
    end
  end

  def place_trailing_stop(cache_pid, coin, is_buy, sz, retracement, opts) do
    with {:ok, %{asset_index: asset_index, size_decimals: size_decimals}} <-
           Ultramoist.AssetCache.lookup(cache_pid, coin) do
      action =
        build_trailing_stop_action(
          asset_index,
          is_buy,
          format_size(sz, size_decimals),
          Keyword.get(opts, :reduce_only, true),
          format_retracement(retracement, size_decimals),
          opts |> Keyword.get(:activation_px) |> format_activation_price(size_decimals)
        )

      with {:ok, response} <-
             sign_and_submit(action, Keyword.drop(opts, [:reduce_only, :activation_px])) do
        parse_trailing_stop_response(response)
      end
    end
  end

  defp format_retracement({:px, distance}, size_decimals),
    do: {:px, format_price(distance, size_decimals)}

  defp format_retracement({:pct, fraction}, _size_decimals) do
    percent =
      fraction
      |> to_decimal()
      |> Decimal.mult(100)
      |> Decimal.round(3, :down)
      |> Decimal.normalize()
      |> Decimal.to_string(:normal)

    {:pct, percent <> "%"}
  end

  defp format_activation_price(nil, _size_decimals), do: nil
  defp format_activation_price(price, size_decimals), do: format_price(price, size_decimals)

  def parse_trailing_stop_response(%{
        "response" => %{"type" => "trailingStop", "data" => %{"oid" => order_id}}
      }),
      do: {:ok, order_id}

  def parse_trailing_stop_response(%{"status" => "err", "response" => reason}),
    do: {:error, reason}

  # @spec ORD-API-005
  def place_limit_batch(cache_pid, orders, opts) do
    with {:ok, built_orders} <- resolve_batch_orders(cache_pid, orders) do
      action = build_batch_place_action(built_orders)

      with {:ok, response} <- sign_and_submit(action, opts) do
        parse_batch_place_response(response)
      end
    end
  end

  defp resolve_batch_orders(cache_pid, orders) do
    Enum.reduce_while(orders, {:ok, []}, fn {coin, is_buy, limit_px, sz}, {:ok, acc} ->
      case Ultramoist.AssetCache.lookup(cache_pid, coin) do
        {:ok, %{asset_index: asset_index, size_decimals: size_decimals}} ->
          built = {
            asset_index,
            is_buy,
            format_price(limit_px, size_decimals),
            format_size(sz, size_decimals)
          }

          {:cont, {:ok, [built | acc]}}

        {:error, _reason} = error ->
          {:halt, error}
      end
    end)
    |> case do
      {:ok, built_orders} -> {:ok, Enum.reverse(built_orders)}
      error -> error
    end
  end

  def format_price(price, size_decimals) do
    decimal = to_decimal(price)

    if Decimal.integer?(decimal) do
      decimal |> Decimal.normalize() |> Decimal.to_string(:normal)
    else
      max_decimals = max(6 - size_decimals, 0)

      decimal
      |> Decimal.round(max_decimals, :down)
      |> round_significant(5)
      |> Decimal.normalize()
      |> Decimal.to_string(:normal)
    end
  end

  def format_size(size, size_decimals) do
    size
    |> to_decimal()
    |> Decimal.round(size_decimals, :down)
    |> Decimal.normalize()
    |> Decimal.to_string(:normal)
  end

  # @spec LEV-DATA-002
  def update_leverage(cache_pid, coin, opts) do
    with {:ok, %{asset_index: asset_index}} <- Ultramoist.AssetCache.lookup(cache_pid, coin) do
      action =
        build_update_leverage_action(
          asset_index: asset_index,
          is_cross: Keyword.fetch!(opts, :is_cross),
          leverage: Keyword.fetch!(opts, :leverage)
        )

      submit_opts = Keyword.drop(opts, [:is_cross, :leverage])

      with {:ok, response} <- sign_and_submit(action, submit_opts) do
        parse_update_leverage_response(response)
      end
    end
  end

  defp to_decimal(%Decimal{} = value), do: value
  defp to_decimal(value), do: Decimal.new(to_string(value))

  defp round_significant(decimal, significant_figures) do
    if Decimal.eq?(decimal, 0) do
      decimal
    else
      decimal_places = significant_figures - 1 - order_of_magnitude(decimal)
      Decimal.round(decimal, decimal_places, :down)
    end
  end

  defp order_of_magnitude(%Decimal{coef: coefficient, exp: exponent}) do
    digit_count = coefficient |> Integer.to_string() |> String.length()
    digit_count - 1 + exponent
  end

  # @spec ORD-API-003
  def cancel(opts) do
    asset_index = Keyword.fetch!(opts, :asset_index)
    order_id = Keyword.fetch!(opts, :order_id)
    action = build_cancel_action(asset_index, order_id, Keyword.take(opts, [:fast]))
    http_opts = Keyword.drop(opts, [:asset_index, :order_id, :fast])

    with {:ok, response} <- sign_and_submit(action, http_opts) do
      parse_cancel_response(response)
    end
  end

  # @spec ORD-API-006
  def cancel_batch(cancels, opts) do
    action = build_batch_cancel_action(cancels, Keyword.take(opts, [:fast]))

    with {:ok, response} <- sign_and_submit(action, Keyword.delete(opts, :fast)) do
      parse_batch_cancel_response(response)
    end
  end

  defp sign_and_submit(action, opts) do
    priv_key = Keyword.fetch!(opts, :priv_key)
    source = Keyword.fetch!(opts, :source)
    # @spec ORD-API-010
    vault_address = opts |> Keyword.get(:vault_address) |> lowercase_address()
    {http, http_opts} = Keyword.get(opts, :http, {Ultramoist.Http, []})

    next_nonce =
      Keyword.get(opts, :nonce, &Ultramoist.NonceAllocator.next_from_default_allocator/0)

    nonce = next_nonce.()

    {signature_r, signature_s, recovery_v} =
      Ultramoist.Signer.sign_l1_action(action,
        nonce: nonce,
        source: source,
        priv_key: priv_key,
        vault_address: address_bytes(vault_address)
      )

    signature = %{
      "r" => "0x" <> Base.encode16(signature_r, case: :lower),
      "s" => "0x" <> Base.encode16(signature_s, case: :lower),
      "v" => recovery_v
    }

    agent_address = Ultramoist.Signer.agent_address(priv_key) |> Base.encode16(case: :lower)

    Logger.info(
      "Signing as agent 0x#{agent_address}, nonce #{nonce}, r=#{signature["r"]}, s=#{signature["s"]}, v=#{recovery_v}"
    )

    request_opts =
      opts
      |> Keyword.drop([:priv_key, :source, :vault_address, :http, :nonce])
      |> Keyword.merge(http_opts)
      |> Keyword.merge(signature: signature, nonce: nonce, vault_address: vault_address)

    http.exchange_request(action, request_opts)
  end

  defp lowercase_address(nil), do: nil
  defp lowercase_address(address), do: String.downcase(address)

  defp address_bytes(nil), do: nil
  defp address_bytes("0x" <> hex), do: Base.decode16!(hex, case: :lower)
end
