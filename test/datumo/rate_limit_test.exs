defmodule Datumo.RateLimitTest do
  # One table per node, so not async: these tests own it.
  use ExUnit.Case, async: false

  import Plug.Test
  import Plug.Conn

  alias Datumo.RateLimit

  setup do
    # Counts are per minute: don't start a test in the last 3 s of one.
    left = 60_000 - rem(System.system_time(:millisecond), 60_000)
    if left < 3_000, do: Process.sleep(left + 50)

    start_supervised!(RateLimit)
    {:ok, store} = Datumo.Store.Memory.start_link()
    Process.put(:entry_store, store)
    :ok
  end

  defp web(opts), do: Datumo.Web.init([model: Datumo.EntryTest.Model] ++ opts)

  defp get(opts, member \\ nil, ip \\ {10, 0, 0, 1}) do
    conn(:get, "/")
    |> Map.put(:remote_ip, ip)
    |> then(&if(member, do: put_req_header(&1, "x-member", member), else: &1))
    |> Datumo.Web.call(opts)
  end

  test "without rate_limit nothing is counted" do
    opts = web([])
    assert Enum.all?(1..50, fn _ -> get(opts).status == 200 end)
  end

  test "an anonymous caller is limited by address, with Retry-After" do
    opts = web(rate_limit: [per_minute: 10, anonymous_per_minute: 2])

    assert get(opts).status == 200
    assert get(opts).status == 200

    conn = get(opts)
    assert conn.status == 429
    assert Jason.decode!(conn.resp_body) == %{"error" => "rate_limited"}
    assert [seconds] = get_resp_header(conn, "retry-after")
    assert String.to_integer(seconds) in 1..60

    # another address has its own count
    assert get(opts, nil, {10, 0, 0, 2}).status == 200
  end

  test "an actor is counted by who it is (its audit), wherever it calls from" do
    opts = web(rate_limit: [per_minute: 2, anonymous_per_minute: 100])

    assert get(opts, "ana", {10, 0, 1, 1}).status == 200
    assert get(opts, "ana", {10, 0, 1, 2}).status == 200
    assert get(opts, "ana", {10, 0, 1, 3}).status == 429

    # another actor, and anonymous callers from the same address, are apart
    assert get(opts, "bea", {10, 0, 1, 3}).status == 200
    assert get(opts, nil, {10, 0, 1, 3}).status == 200
  end

  test "the anonymous limit defaults to per_minute; nil means no limit for that kind" do
    assert %{per_minute: 5, anonymous_per_minute: 5} = RateLimit.options(per_minute: 5)

    opts = web(rate_limit: [per_minute: 1, anonymous_per_minute: nil])
    assert Enum.all?(1..5, fn _ -> get(opts, nil, {10, 0, 2, 1}).status == 200 end)
    assert get(opts, "cai").status == 200
    assert get(opts, "cai").status == 429
  end

  test "a bad option fails at init" do
    assert_raise ArgumentError, ~r/per_minute must be a positive integer/, fn ->
      RateLimit.options(per_minute: 0)
    end
  end

  test "MCP: over the limit is 429 with a JSON-RPC error, counted before the 401" do
    opts =
      Datumo.MCP.Plug.init(
        model: Datumo.EntryTest.Model,
        require_actor: true,
        rate_limit: [anonymous_per_minute: 1]
      )

    post = fn ->
      conn(:post, "/", Jason.encode!(%{jsonrpc: "2.0", id: 1, method: "tools/list"}))
      |> Map.put(:remote_ip, {10, 0, 3, 1})
      |> put_req_header("content-type", "application/json")
      |> Datumo.MCP.Plug.call(opts)
    end

    assert post.().status == 401
    conn = post.()
    assert conn.status == 429
    assert %{"error" => %{"code" => -32002}} = Jason.decode!(conn.resp_body)
    assert get_resp_header(conn, "retry-after") != []
  end

  test "a limit with no table running says how to start it" do
    stop_supervised!(RateLimit)
    opts = web(rate_limit: [per_minute: 1])
    assert_raise RuntimeError, ~r/Datumo.App starts it/, fn -> get(opts) end
  end

  test "starting it twice is harmless (two Datumo.App on one node)" do
    assert RateLimit.start_link() == :ignore
  end
end
