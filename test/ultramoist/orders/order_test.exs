defmodule Ultramoist.Orders.OrderTest do
  use ExUnit.Case, async: true

  # @spec ORD-DATA-019
  # @spec ORD-DATA-020
  test "builds a reduce-only stop-market order action from an asset index, side, trigger price, limit price, and size" do
    assert Ultramoist.Orders.Order.build_place_stop_action(0, false, "95.0", "94.0", "0.1") == [
             type: "order",
             orders: [
               [
                 a: 0,
                 b: false,
                 p: "94.0",
                 s: "0.1",
                 r: true,
                 t: [trigger: [isMarket: true, triggerPx: "95.0", tpsl: "sl"]]
               ]
             ],
             grouping: "na"
           ]
  end

  test "builds a trailing stop action that retraces by a price distance, tracking from the start" do
    assert Ultramoist.Orders.Order.build_trailing_stop_action(
             0,
             false,
             "0.1",
             true,
             {:px, "250.5"},
             nil
           ) ==
             [
               type: "trailingStop",
               asset: 0,
               isBuy: false,
               sz: "0.1",
               reduceOnly: true,
               retracement: [px: "250.5"],
               activationPx: nil
             ]
  end

  # @spec ORD-DATA-001
  test "builds a GTC limit-order action from an asset index, side, price, and size" do
    assert Ultramoist.Orders.Order.build_place_action(0, true, "100.5", "0.1") == [
             type: "order",
             orders: [
               [a: 0, b: true, p: "100.5", s: "0.1", r: false, t: [limit: [tif: "Gtc"]]]
             ],
             grouping: "na"
           ]
  end

  # @spec ORD-DATA-008
  test "builds a reduce-only order action when closing a position" do
    assert Ultramoist.Orders.Order.build_place_action(0, true, "100.5", "0.1", reduce_only: true) ==
             [
               type: "order",
               orders: [
                 [a: 0, b: true, p: "100.5", s: "0.1", r: true, t: [limit: [tif: "Gtc"]]]
               ],
               grouping: "na"
             ]
  end

  # @spec ORD-DATA-015
  test "builds a post-only order action that the exchange rejects rather than lets cross" do
    assert Ultramoist.Orders.Order.build_place_action(0, true, "100.5", "0.1",
             time_in_force: :post_only
           ) == [
             type: "order",
             orders: [
               [a: 0, b: true, p: "100.5", s: "0.1", r: false, t: [limit: [tif: "Alo"]]]
             ],
             grouping: "na"
           ]
  end

  # @spec ORD-DATA-026
  test "builds an immediate-or-cancel order action that discards what does not fill at once" do
    assert Ultramoist.Orders.Order.build_place_action(0, true, "100.5", "0.1",
             time_in_force: :ioc,
             reduce_only: true
           ) == [
             type: "order",
             orders: [
               [a: 0, b: true, p: "100.5", s: "0.1", r: true, t: [limit: [tif: "Ioc"]]]
             ],
             grouping: "na"
           ]
  end

  # @spec ORD-DATA-016
  test "builds an order action carrying a client id when client_id is given" do
    assert Ultramoist.Orders.Order.build_place_action(0, true, "100.5", "0.1",
             client_id: "0x1234567890abcdef1234567890abcdef"
           ) == [
             type: "order",
             orders: [
               [
                 a: 0,
                 b: true,
                 p: "100.5",
                 s: "0.1",
                 r: false,
                 t: [limit: [tif: "Gtc"]],
                 c: "0x1234567890abcdef1234567890abcdef"
               ]
             ],
             grouping: "na"
           ]
  end

  # @spec ORD-DATA-010
  test "builds a GTC batch order action from multiple order specs" do
    orders = [
      {0, true, "100.5", "0.1"},
      {0, false, "101.5", "0.2"}
    ]

    assert Ultramoist.Orders.Order.build_batch_place_action(orders) == [
             type: "order",
             orders: [
               [a: 0, b: true, p: "100.5", s: "0.1", r: false, t: [limit: [tif: "Gtc"]]],
               [a: 0, b: false, p: "101.5", s: "0.2", r: false, t: [limit: [tif: "Gtc"]]]
             ],
             grouping: "na"
           ]
  end

  # @spec ORD-DATA-011
  test "parses a batch order-placement response into a list of per-order results" do
    response = %{
      "status" => "ok",
      "response" => %{
        "type" => "order",
        "data" => %{
          "statuses" => [
            %{"resting" => %{"oid" => 111}},
            %{"error" => "Price must be divisible by tick size."},
            %{"filled" => %{"totalSz" => "0.1", "avgPx" => "100.5", "oid" => 222}}
          ]
        }
      }
    }

    assert Ultramoist.Orders.Order.parse_batch_place_response(response) == [
             {:ok, 111},
             {:error, "Price must be divisible by tick size."},
             {:ok, 222}
           ]
  end

  # @spec ORD-DATA-012
  test "parses a batch request rejected before it reached order processing into a single overall error" do
    response = %{
      "status" => "err",
      "response" =>
        "User or API Wallet 0x1234567890123456789012345678901234567890 does not exist."
    }

    assert Ultramoist.Orders.Order.parse_batch_place_response(response) ==
             {:error,
              "User or API Wallet 0x1234567890123456789012345678901234567890 does not exist."}
  end

  # @spec ORD-DATA-002
  test "parses a successful order-placement response into the resulting order id" do
    response = %{
      "status" => "ok",
      "response" => %{
        "type" => "order",
        "data" => %{"statuses" => [%{"resting" => %{"oid" => 12345}}]}
      }
    }

    assert Ultramoist.Orders.Order.parse_place_response(response) == {:ok, 12345}
  end

  # @spec ORD-DATA-003
  test "parses a rejected order-placement response into the exchange's rejection reason" do
    response = %{
      "status" => "ok",
      "response" => %{
        "type" => "order",
        "data" => %{"statuses" => [%{"error" => "Price must be divisible by tick size."}]}
      }
    }

    assert Ultramoist.Orders.Order.parse_place_response(response) ==
             {:error, "Price must be divisible by tick size."}
  end

  # @spec ORD-DATA-006
  test "parses an order-placement response that filled immediately into the resulting order id" do
    response = %{
      "status" => "ok",
      "response" => %{
        "type" => "order",
        "data" => %{
          "statuses" => [%{"filled" => %{"totalSz" => "0.1", "avgPx" => "100.5", "oid" => 12345}}]
        }
      }
    }

    assert Ultramoist.Orders.Order.parse_place_response(response) == {:ok, 12345}
  end

  # @spec ORD-DATA-009
  test "parses a request rejected before it reached order processing into the exchange's rejection reason" do
    response = %{
      "status" => "err",
      "response" =>
        "User or API Wallet 0x1234567890123456789012345678901234567890 does not exist."
    }

    assert Ultramoist.Orders.Order.parse_place_response(response) ==
             {:error,
              "User or API Wallet 0x1234567890123456789012345678901234567890 does not exist."}
  end

  # @spec LEV-DATA-001
  test "builds an updateLeverage action from an asset index, cross-margin flag, and leverage value" do
    assert Ultramoist.Orders.Order.build_update_leverage_action(
             asset_index: 0,
             is_cross: true,
             leverage: 5
           ) == [
             type: "updateLeverage",
             asset: 0,
             isCross: true,
             leverage: 5
           ]
  end

  # @spec LEV-DATA-001
  test "parses a successful updateLeverage response into confirmation" do
    response = %{
      "status" => "ok",
      "response" => %{"type" => "default", "data" => %{}}
    }

    assert Ultramoist.Orders.Order.parse_update_leverage_response(response) == :ok
  end

  # @spec LEV-DATA-001
  test "parses a rejected updateLeverage response into the exchange's rejection reason" do
    response = %{"status" => "err", "response" => "Invalid leverage value"}

    assert Ultramoist.Orders.Order.parse_update_leverage_response(response) ==
             {:error, "Invalid leverage value"}
  end

  # @spec ORD-DATA-004
  test "builds a cancel action from an asset index and order id" do
    assert Ultramoist.Orders.Order.build_cancel_action(0, 12345) == [
             type: "cancel",
             cancels: [[a: 0, o: 12345]]
           ]
  end

  # @spec ORD-DATA-023
  test "marks a cancel action fast so the exchange prioritises it" do
    assert Ultramoist.Orders.Order.build_cancel_action(0, 12345, fast: true) == [
             type: "cancel",
             cancels: [[a: 0, o: 12345]],
             f: true
           ]
  end

  # @spec ORD-DATA-013
  test "builds a batch cancel action from multiple asset index and order id pairs" do
    cancels = [{0, 12345}, {1, 67890}]

    assert Ultramoist.Orders.Order.build_batch_cancel_action(cancels) == [
             type: "cancel",
             cancels: [[a: 0, o: 12345], [a: 1, o: 67890]]
           ]
  end

  # @spec ORD-DATA-024
  test "marks a batch cancel action fast so the exchange prioritises it" do
    cancels = [{0, 12345}, {1, 67890}]

    assert Ultramoist.Orders.Order.build_batch_cancel_action(cancels, fast: true) == [
             type: "cancel",
             cancels: [[a: 0, o: 12345], [a: 1, o: 67890]],
             f: true
           ]
  end

  # @spec ORD-DATA-025
  test "leaves the fast flag out entirely for a cancel that isn't fast, as the exchange rejects f: false" do
    cancels = [{0, 12345}, {1, 67890}]

    assert Ultramoist.Orders.Order.build_batch_cancel_action(cancels, fast: false) == [
             type: "cancel",
             cancels: [[a: 0, o: 12345], [a: 1, o: 67890]]
           ]

    assert Ultramoist.Orders.Order.build_cancel_action(0, 12345, fast: false) == [
             type: "cancel",
             cancels: [[a: 0, o: 12345]]
           ]
  end

  # @spec ORD-DATA-005
  test "parses a successful cancel response into confirmation" do
    response = %{
      "status" => "ok",
      "response" => %{"type" => "cancel", "data" => %{"statuses" => ["success"]}}
    }

    assert Ultramoist.Orders.Order.parse_cancel_response(response) == :ok
  end

  # @spec ORD-DATA-007
  test "parses a rejected cancel response into the exchange's rejection reason" do
    response = %{
      "status" => "ok",
      "response" => %{
        "type" => "cancel",
        "data" => %{
          "statuses" => [
            %{"error" => "Order was never placed, already canceled, or filled. asset=230"}
          ]
        }
      }
    }

    assert Ultramoist.Orders.Order.parse_cancel_response(response) ==
             {:error, "Order was never placed, already canceled, or filled. asset=230"}
  end

  # @spec ORD-DATA-014
  test "parses a batch cancel response into a list of per-cancel results" do
    response = %{
      "status" => "ok",
      "response" => %{
        "type" => "cancel",
        "data" => %{
          "statuses" => [
            "success",
            %{"error" => "Order was never placed, already canceled, or filled. asset=230"}
          ]
        }
      }
    }

    assert Ultramoist.Orders.Order.parse_batch_cancel_response(response) == [
             :ok,
             {:error, "Order was never placed, already canceled, or filled. asset=230"}
           ]
  end

  # @spec ORD-DATA-022
  test "parses a batch cancel rejected before it reached order processing into a single overall error" do
    response = %{
      "status" => "err",
      "response" =>
        "User or API Wallet 0x1234567890123456789012345678901234567890 does not exist."
    }

    assert Ultramoist.Orders.Order.parse_batch_cancel_response(response) ==
             {:error,
              "User or API Wallet 0x1234567890123456789012345678901234567890 does not exist."}
  end

  test "truncates price to Hyperliquid's tick-size and significant-figure rules" do
    assert Ultramoist.Orders.Order.format_price("50000.123456", 5) == "50000"
    assert Ultramoist.Orders.Order.format_price(50000, 5) == "50000"
  end

  test "strips trailing decimal zeros from a whole-number price, even when the input string carries them" do
    assert Ultramoist.Orders.Order.format_price("50.00", 2) == "50"
    assert Ultramoist.Orders.Order.format_price("2500.0", 4) == "2500"
  end

  test "truncates size to the asset's size decimals" do
    assert Ultramoist.Orders.Order.format_size("1.23456789", 5) == "1.23456"
    assert Ultramoist.Orders.Order.format_size(0.001, 3) == "0.001"
  end

  test "does not pad size with trailing zeros when it has fewer decimals than allowed" do
    assert Ultramoist.Orders.Order.format_size("0.001", 5) == "0.001"
  end

  # @spec ORD-API-001
  test "places a limit order for a known coin: resolves asset index, signs, submits, returns order id" do
    meta_stub = fn %{"type" => "meta"}, _opts ->
      {:ok, %{"universe" => [%{"name" => "BTC", "szDecimals" => 5}]}}
    end

    {:ok, cache_pid} =
      Ultramoist.AssetCache.start_link(
        base_url: "unused",
        http: {Ultramoist.FakeHttp, stub: meta_stub}
      )

    exchange_stub = fn _action, _opts ->
      {:ok,
       %{
         "status" => "ok",
         "response" => %{
           "type" => "order",
           "data" => %{"statuses" => [%{"resting" => %{"oid" => 99}}]}
         }
       }}
    end

    priv_key = :crypto.hash(:sha256, "order test private key")

    assert Ultramoist.Orders.Order.place_limit(cache_pid, "BTC", true, "1.0", "0.001",
             priv_key: priv_key,
             source: Ultramoist.Signer.testnet_source(),
             http: {Ultramoist.FakeHttp, stub: exchange_stub}
           ) == {:ok, 99}
  end

  # @spec ORD-API-009
  test "places a stop order for a known coin: resolves asset index, signs, submits, returns order id" do
    meta_stub = fn %{"type" => "meta"}, _opts ->
      {:ok, %{"universe" => [%{"name" => "BTC", "szDecimals" => 5}]}}
    end

    {:ok, cache_pid} =
      Ultramoist.AssetCache.start_link(
        base_url: "unused",
        http: {Ultramoist.FakeHttp, stub: meta_stub}
      )

    exchange_stub = fn _action, _opts ->
      {:ok,
       %{
         "status" => "ok",
         "response" => %{
           "type" => "order",
           "data" => %{"statuses" => [%{"resting" => %{"oid" => 100}}]}
         }
       }}
    end

    priv_key = :crypto.hash(:sha256, "order test private key")

    assert Ultramoist.Orders.Order.place_stop(cache_pid, "BTC", false, "95.0", "94.0", "0.001",
             priv_key: priv_key,
             source: Ultramoist.Signer.testnet_source(),
             http: {Ultramoist.FakeHttp, stub: exchange_stub}
           ) == {:ok, 100}
  end

  test "places a reduce-only trailing stop for a known coin, formatting its size and price distance, and returns its order id" do
    meta_stub = fn %{"type" => "meta"}, _opts ->
      {:ok, %{"universe" => [%{"name" => "BTC", "szDecimals" => 5}]}}
    end

    {:ok, cache_pid} =
      Ultramoist.AssetCache.start_link(
        base_url: "unused",
        http: {Ultramoist.FakeHttp, stub: meta_stub}
      )

    test_pid = self()

    exchange_stub = fn action, _opts ->
      send(test_pid, {:submitted, action})

      {:ok,
       %{
         "status" => "ok",
         "response" => %{"type" => "trailingStop", "data" => %{"oid" => 77_738_308}}
       }}
    end

    priv_key = :crypto.hash(:sha256, "order test private key")

    assert Ultramoist.Orders.Order.place_trailing_stop(
             cache_pid,
             "BTC",
             false,
             "0.0012345",
             {:px, "250.123456"},
             priv_key: priv_key,
             source: Ultramoist.Signer.testnet_source(),
             http: {Ultramoist.FakeHttp, stub: exchange_stub}
           ) == {:ok, 77_738_308}

    assert_received {:submitted,
                     [
                       type: "trailingStop",
                       asset: 0,
                       isBuy: false,
                       sz: "0.00123",
                       reduceOnly: true,
                       retracement: [px: "250.1"],
                       activationPx: nil
                     ]}
  end

  test "places a trailing stop that retraces by a fraction of price, sent as a percentage rounded down to three places" do
    meta_stub = fn %{"type" => "meta"}, _opts ->
      {:ok, %{"universe" => [%{"name" => "HMSTR", "szDecimals" => 0}]}}
    end

    {:ok, cache_pid} =
      Ultramoist.AssetCache.start_link(
        base_url: "unused",
        http: {Ultramoist.FakeHttp, stub: meta_stub}
      )

    test_pid = self()

    exchange_stub = fn action, _opts ->
      send(test_pid, {:submitted, action})

      {:ok,
       %{"status" => "ok", "response" => %{"type" => "trailingStop", "data" => %{"oid" => 7}}}}
    end

    opts = [
      priv_key: :crypto.hash(:sha256, "order test private key"),
      source: Ultramoist.Signer.testnet_source(),
      http: {Ultramoist.FakeHttp, stub: exchange_stub}
    ]

    assert Ultramoist.Orders.Order.place_trailing_stop(
             cache_pid,
             "HMSTR",
             true,
             "40124311",
             {:pct, Decimal.new("0.0067899")},
             opts
           ) == {:ok, 7}

    assert_received {:submitted, action}
    assert action[:retracement] == [pct: "0.678%"]

    {:ok, 7} =
      Ultramoist.Orders.Order.place_trailing_stop(
        cache_pid,
        "HMSTR",
        true,
        "40124311",
        {:pct, Decimal.new("0.02")},
        opts
      )

    assert_received {:submitted, action}
    assert action[:retracement] == [pct: "2%"]
  end

  # @spec ORD-API-005
  test "places a batch of limit orders in one request: resolves each asset index, signs once, submits once, returns per-order results" do
    meta_stub = fn %{"type" => "meta"}, _opts ->
      {:ok, %{"universe" => [%{"name" => "BTC", "szDecimals" => 5}]}}
    end

    {:ok, cache_pid} =
      Ultramoist.AssetCache.start_link(
        base_url: "unused",
        http: {Ultramoist.FakeHttp, stub: meta_stub}
      )

    exchange_stub = fn _action, _opts ->
      {:ok,
       %{
         "status" => "ok",
         "response" => %{
           "type" => "order",
           "data" => %{
             "statuses" => [
               %{"resting" => %{"oid" => 99}},
               %{"error" => "Price must be divisible by tick size."}
             ]
           }
         }
       }}
    end

    priv_key = :crypto.hash(:sha256, "order test private key")

    orders = [
      {"BTC", true, "1.0", "0.001"},
      {"BTC", false, "1.1", "0.002"}
    ]

    assert Ultramoist.Orders.Order.place_limit_batch(cache_pid, orders,
             priv_key: priv_key,
             source: Ultramoist.Signer.testnet_source(),
             http: {Ultramoist.FakeHttp, stub: exchange_stub}
           ) == [{:ok, 99}, {:error, "Price must be divisible by tick size."}]
  end

  # @spec ORD-API-004
  test "places a reduce-only limit order when reduce_only: true is given" do
    meta_stub = fn %{"type" => "meta"}, _opts ->
      {:ok, %{"universe" => [%{"name" => "BTC", "szDecimals" => 5}]}}
    end

    {:ok, cache_pid} =
      Ultramoist.AssetCache.start_link(
        base_url: "unused",
        http: {Ultramoist.FakeHttp, stub: meta_stub}
      )

    test_pid = self()

    exchange_stub = fn action, _opts ->
      send(test_pid, {:action, action})

      {:ok,
       %{
         "status" => "ok",
         "response" => %{
           "type" => "order",
           "data" => %{"statuses" => [%{"resting" => %{"oid" => 99}}]}
         }
       }}
    end

    priv_key = :crypto.hash(:sha256, "order test private key")

    assert Ultramoist.Orders.Order.place_limit(cache_pid, "BTC", true, "1.0", "0.001",
             priv_key: priv_key,
             source: Ultramoist.Signer.testnet_source(),
             http: {Ultramoist.FakeHttp, stub: exchange_stub},
             reduce_only: true
           ) == {:ok, 99}

    assert_received {:action, action}

    assert action[:orders] == [
             [a: 0, b: true, p: "1", s: "0.001", r: true, t: [limit: [tif: "Gtc"]]]
           ]
  end

  # @spec ORD-API-007
  test "places a post-only limit order when time_in_force: :post_only is given" do
    meta_stub = fn %{"type" => "meta"}, _opts ->
      {:ok, %{"universe" => [%{"name" => "BTC", "szDecimals" => 5}]}}
    end

    {:ok, cache_pid} =
      Ultramoist.AssetCache.start_link(
        base_url: "unused",
        http: {Ultramoist.FakeHttp, stub: meta_stub}
      )

    test_pid = self()

    exchange_stub = fn action, _opts ->
      send(test_pid, {:action, action})

      {:ok,
       %{
         "status" => "ok",
         "response" => %{
           "type" => "order",
           "data" => %{"statuses" => [%{"resting" => %{"oid" => 99}}]}
         }
       }}
    end

    priv_key = :crypto.hash(:sha256, "order test private key")

    assert Ultramoist.Orders.Order.place_limit(cache_pid, "BTC", true, "1.0", "0.001",
             priv_key: priv_key,
             source: Ultramoist.Signer.testnet_source(),
             http: {Ultramoist.FakeHttp, stub: exchange_stub},
             time_in_force: :post_only
           ) == {:ok, 99}

    assert_received {:action, action}

    assert action[:orders] == [
             [a: 0, b: true, p: "1", s: "0.001", r: false, t: [limit: [tif: "Alo"]]]
           ]
  end

  # @spec ORD-API-008
  test "places a limit order with a client id when client_id: is given" do
    meta_stub = fn %{"type" => "meta"}, _opts ->
      {:ok, %{"universe" => [%{"name" => "BTC", "szDecimals" => 5}]}}
    end

    {:ok, cache_pid} =
      Ultramoist.AssetCache.start_link(
        base_url: "unused",
        http: {Ultramoist.FakeHttp, stub: meta_stub}
      )

    test_pid = self()

    exchange_stub = fn action, _opts ->
      send(test_pid, {:action, action})

      {:ok,
       %{
         "status" => "ok",
         "response" => %{
           "type" => "order",
           "data" => %{"statuses" => [%{"resting" => %{"oid" => 99}}]}
         }
       }}
    end

    priv_key = :crypto.hash(:sha256, "order test private key")

    assert Ultramoist.Orders.Order.place_limit(cache_pid, "BTC", true, "1.0", "0.001",
             priv_key: priv_key,
             source: Ultramoist.Signer.testnet_source(),
             http: {Ultramoist.FakeHttp, stub: exchange_stub},
             client_id: "0x1234567890abcdef1234567890abcdef"
           ) == {:ok, 99}

    assert_received {:action, action}

    assert action[:orders] == [
             [
               a: 0,
               b: true,
               p: "1",
               s: "0.001",
               r: false,
               t: [limit: [tif: "Gtc"]],
               c: "0x1234567890abcdef1234567890abcdef"
             ]
           ]
  end

  test "logs the derived agent address before submitting, so a rejected signer can be cross-checked" do
    meta_stub = fn %{"type" => "meta"}, _opts ->
      {:ok, %{"universe" => [%{"name" => "BTC", "szDecimals" => 5}]}}
    end

    {:ok, cache_pid} =
      Ultramoist.AssetCache.start_link(
        base_url: "unused",
        http: {Ultramoist.FakeHttp, stub: meta_stub}
      )

    exchange_stub = fn _action, _opts ->
      {:ok,
       %{
         "status" => "ok",
         "response" => %{
           "type" => "order",
           "data" => %{"statuses" => [%{"resting" => %{"oid" => 99}}]}
         }
       }}
    end

    priv_key = :crypto.hash(:sha256, "log test private key")
    expected_address = Ultramoist.Signer.agent_address(priv_key) |> Base.encode16(case: :lower)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        Ultramoist.Orders.Order.place_limit(cache_pid, "BTC", true, "1.0", "0.001",
          priv_key: priv_key,
          source: Ultramoist.Signer.testnet_source(),
          http: {Ultramoist.FakeHttp, stub: exchange_stub}
        )
      end)

    assert log =~ expected_address
  end

  # @spec LEV-DATA-002
  test "sets leverage for a known coin: resolves asset index, signs, submits, returns confirmation" do
    meta_stub = fn %{"type" => "meta"}, _opts ->
      {:ok, %{"universe" => [%{"name" => "BTC", "szDecimals" => 5}]}}
    end

    {:ok, cache_pid} =
      Ultramoist.AssetCache.start_link(
        base_url: "unused",
        http: {Ultramoist.FakeHttp, stub: meta_stub}
      )

    exchange_stub = fn _action, _opts ->
      {:ok, %{"status" => "ok", "response" => %{"type" => "default", "data" => %{}}}}
    end

    priv_key = :crypto.hash(:sha256, "leverage test private key")

    assert Ultramoist.Orders.Order.update_leverage(cache_pid, "BTC",
             is_cross: true,
             leverage: 5,
             priv_key: priv_key,
             source: Ultramoist.Signer.testnet_source(),
             http: {Ultramoist.FakeHttp, stub: exchange_stub}
           ) == :ok
  end

  # @spec ORD-API-002
  test "returns a not-found error for an unknown coin without signing or submitting anything" do
    meta_stub = fn %{"type" => "meta"}, _opts ->
      {:ok, %{"universe" => [%{"name" => "BTC", "szDecimals" => 5}]}}
    end

    {:ok, cache_pid} =
      Ultramoist.AssetCache.start_link(
        base_url: "unused",
        http: {Ultramoist.FakeHttp, stub: meta_stub}
      )

    assert Ultramoist.Orders.Order.place_limit(cache_pid, "NOTACOIN", true, "1.0", "0.001", []) ==
             {:error, :not_found}
  end

  # @spec NONCE-API-004
  test "signs and submits using an injected nonce instead of the default allocator" do
    test_pid = self()

    exchange_stub = fn _action, opts ->
      send(test_pid, {:nonce_used, Keyword.fetch!(opts, :nonce)})

      {:ok,
       %{
         "status" => "ok",
         "response" => %{"type" => "cancel", "data" => %{"statuses" => ["success"]}}
       }}
    end

    priv_key = :crypto.hash(:sha256, "order test private key")

    assert Ultramoist.Orders.Order.cancel(
             asset_index: 0,
             order_id: 99,
             priv_key: priv_key,
             source: Ultramoist.Signer.testnet_source(),
             http: {Ultramoist.FakeHttp, stub: exchange_stub},
             nonce: fn -> 424_242 end
           ) == :ok

    assert_received {:nonce_used, 424_242}
  end

  # @spec ORD-API-003
  test "cancels an order: signs, submits, and returns confirmation" do
    exchange_stub = fn _action, _opts ->
      {:ok,
       %{
         "status" => "ok",
         "response" => %{"type" => "cancel", "data" => %{"statuses" => ["success"]}}
       }}
    end

    priv_key = :crypto.hash(:sha256, "order test private key")

    assert Ultramoist.Orders.Order.cancel(
             asset_index: 0,
             order_id: 99,
             priv_key: priv_key,
             source: Ultramoist.Signer.testnet_source(),
             http: {Ultramoist.FakeHttp, stub: exchange_stub}
           ) == :ok
  end

  # @spec ORD-API-011
  test "submits a cancel marked fast when asked to" do
    test_pid = self()

    exchange_stub = fn action, opts ->
      send(test_pid, {:submitted, action, opts})

      {:ok,
       %{
         "status" => "ok",
         "response" => %{"type" => "cancel", "data" => %{"statuses" => ["success"]}}
       }}
    end

    assert Ultramoist.Orders.Order.cancel(
             asset_index: 0,
             order_id: 99,
             fast: true,
             priv_key: :crypto.hash(:sha256, "order test private key"),
             source: Ultramoist.Signer.testnet_source(),
             http: {Ultramoist.FakeHttp, stub: exchange_stub}
           ) == :ok

    assert_received {:submitted, [type: "cancel", cancels: [[a: 0, o: 99]], f: true], opts}
    refute Keyword.has_key?(opts, :fast)
  end

  # @spec ORD-API-012
  test "submits a batch cancel marked fast when asked to" do
    test_pid = self()

    exchange_stub = fn action, opts ->
      send(test_pid, {:submitted, action, opts})

      {:ok,
       %{
         "status" => "ok",
         "response" => %{"type" => "cancel", "data" => %{"statuses" => ["success", "success"]}}
       }}
    end

    assert Ultramoist.Orders.Order.cancel_batch([{0, 98}, {1, 99}],
             fast: true,
             priv_key: :crypto.hash(:sha256, "order test private key"),
             source: Ultramoist.Signer.testnet_source(),
             http: {Ultramoist.FakeHttp, stub: exchange_stub}
           ) == [:ok, :ok]

    assert_received {:submitted,
                     [type: "cancel", cancels: [[a: 0, o: 98], [a: 1, o: 99]], f: true], opts}

    refute Keyword.has_key?(opts, :fast)
  end

  # @spec ORD-API-010
  test "acting for a sub-account signs over its address bytes and submits it as lowercase hex" do
    test_pid = self()

    exchange_stub = fn action, opts ->
      send(test_pid, {:submitted, action, opts})

      {:ok,
       %{
         "status" => "ok",
         "response" => %{"type" => "cancel", "data" => %{"statuses" => ["success"]}}
       }}
    end

    priv_key = :crypto.hash(:sha256, "order test private key")
    sub_account_hex = "0xAbCdEf0123456789aBcDeF0123456789AbCdEf01"

    {:ok, sub_account_bytes} =
      Base.decode16("AbCdEf0123456789aBcDeF0123456789AbCdEf01", case: :mixed)

    assert Ultramoist.Orders.Order.cancel(
             asset_index: 0,
             order_id: 99,
             priv_key: priv_key,
             source: Ultramoist.Signer.testnet_source(),
             vault_address: sub_account_hex,
             http: {Ultramoist.FakeHttp, stub: exchange_stub},
             nonce: fn -> 1_700_000_000_000 end
           ) == :ok

    assert_received {:submitted, action, opts}
    assert Keyword.fetch!(opts, :vault_address) == "0xabcdef0123456789abcdef0123456789abcdef01"

    %{"r" => "0x" <> hex_r, "s" => "0x" <> hex_s} = Keyword.fetch!(opts, :signature)

    der =
      :public_key.der_encode(
        :"ECDSA-Sig-Value",
        {:"ECDSA-Sig-Value", String.to_integer(hex_r, 16), String.to_integer(hex_s, 16)}
      )

    {pub_key, _priv} = :crypto.generate_key(:ecdh, :secp256k1, priv_key)

    connection_id =
      Ultramoist.Keccak.hash256(
        Ultramoist.Msgpack.encode(action) <>
          <<1_700_000_000_000::64>> <> <<1>> <> sub_account_bytes
      )

    struct_hash =
      Ultramoist.Eip712.agent_struct_hash(Ultramoist.Signer.testnet_source(), connection_id)

    digest = Ultramoist.Eip712.signing_digest(Ultramoist.Eip712.domain_separator(), struct_hash)

    assert :crypto.verify(:ecdsa, :sha256, {:digest, digest}, der, [pub_key, :secp256k1])
  end

  # @spec ORD-API-006
  test "cancels a batch of orders in one request: signs once, submits once, returns per-cancel results" do
    exchange_stub = fn _action, _opts ->
      {:ok,
       %{
         "status" => "ok",
         "response" => %{"type" => "cancel", "data" => %{"statuses" => ["success", "success"]}}
       }}
    end

    priv_key = :crypto.hash(:sha256, "order test private key")

    assert Ultramoist.Orders.Order.cancel_batch(
             [{0, 99}, {0, 100}],
             priv_key: priv_key,
             source: Ultramoist.Signer.testnet_source(),
             http: {Ultramoist.FakeHttp, stub: exchange_stub}
           ) == [:ok, :ok]
  end

  # @spec MOD-DATA-001
  test "builds a modify action from the order's id and the order it is to become" do
    assert Ultramoist.Orders.Order.build_modify_action(1234, 3, true, "100.5", "0.1") == [
             type: "modify",
             oid: 1234,
             order: [a: 3, b: true, p: "100.5", s: "0.1", r: false, t: [limit: [tif: "Gtc"]]]
           ]
  end

  # @spec MOD-DATA-002
  test "keeps the time in force, reduce-only and client id of the order it is to become" do
    assert Ultramoist.Orders.Order.build_modify_action(1234, 3, false, "100.5", "0.1",
             time_in_force: :post_only,
             reduce_only: true,
             client_id: "0xabc"
           ) == [
             type: "modify",
             oid: 1234,
             order: [
               a: 3,
               b: false,
               p: "100.5",
               s: "0.1",
               r: true,
               t: [limit: [tif: "Alo"]],
               c: "0xabc"
             ]
           ]
  end

  # @spec MOD-DATA-003
  test "asks for the new order to be placed whether or not the old one could be cancelled only when told to, and says nothing otherwise" do
    action =
      Ultramoist.Orders.Order.build_modify_action(1234, 3, true, "100.5", "0.1",
        always_place: true
      )

    assert Keyword.get(action, :a) == true

    refute Keyword.has_key?(
             Ultramoist.Orders.Order.build_modify_action(1234, 3, true, "100.5", "0.1",
               always_place: false
             ),
             :a
           )
  end

  # @spec MOD-DATA-004
  test "reads Hyperliquid's modify response, which names no order id, as done, and a refusal as its reason" do
    assert :ok =
             Ultramoist.Orders.Order.parse_modify_response(%{
               "status" => "ok",
               "response" => %{"type" => "default"}
             })

    assert {:error, "Cannot modify canceled or filled order"} =
             Ultramoist.Orders.Order.parse_modify_response(%{
               "status" => "err",
               "response" => "Cannot modify canceled or filled order"
             })
  end

  defp modify_cache do
    meta_stub = fn %{"type" => "meta"}, _opts ->
      {:ok, %{"universe" => [%{"name" => "BTC", "szDecimals" => 5}]}}
    end

    {:ok, cache_pid} =
      Ultramoist.AssetCache.start_link(
        base_url: "unused",
        http: {Ultramoist.FakeHttp, stub: meta_stub}
      )

    cache_pid
  end

  # @spec MOD-API-001
  test "modifies an order by its id: resolves the asset, formats price and size, signs, submits, and says whether it took" do
    test_pid = self()

    exchange_stub = fn action, _opts ->
      send(test_pid, {:submitted, action})
      {:ok, %{"status" => "ok", "response" => %{"type" => "default"}}}
    end

    assert :ok =
             Ultramoist.Orders.Order.modify(modify_cache(), "BTC", 4321, true, "1.0", "0.001",
               priv_key: :crypto.hash(:sha256, "order test private key"),
               source: Ultramoist.Signer.testnet_source(),
               time_in_force: :post_only,
               http: {Ultramoist.FakeHttp, stub: exchange_stub}
             )

    assert_receive {:submitted, action}

    assert action == [
             type: "modify",
             oid: 4321,
             order: [a: 0, b: true, p: "1", s: "0.001", r: false, t: [limit: [tif: "Alo"]]]
           ]
  end

  # @spec MOD-API-002
  test "modifies an order by its client id, which the order keeps when its id changes" do
    test_pid = self()
    cloid = "0x152b46aa501692da584b6096ed03779e"

    exchange_stub = fn action, _opts ->
      send(test_pid, {:submitted, action})
      {:ok, %{"status" => "ok", "response" => %{"type" => "default"}}}
    end

    assert :ok =
             Ultramoist.Orders.Order.modify(modify_cache(), "BTC", cloid, true, "1.0", "0.001",
               priv_key: :crypto.hash(:sha256, "order test private key"),
               source: Ultramoist.Signer.testnet_source(),
               client_id: cloid,
               http: {Ultramoist.FakeHttp, stub: exchange_stub}
             )

    assert_receive {:submitted, action}
    assert action[:oid] == cloid
    assert action[:order][:c] == cloid
  end

  # @spec MOD-API-003
  test "returns the reason when the exchange will not modify the order" do
    exchange_stub = fn _action, _opts ->
      {:ok, %{"status" => "err", "response" => "Cannot modify canceled or filled order"}}
    end

    assert {:error, "Cannot modify canceled or filled order"} =
             Ultramoist.Orders.Order.modify(modify_cache(), "BTC", 1, true, "1.0", "0.001",
               priv_key: :crypto.hash(:sha256, "order test private key"),
               source: Ultramoist.Signer.testnet_source(),
               http: {Ultramoist.FakeHttp, stub: exchange_stub}
             )
  end
end
