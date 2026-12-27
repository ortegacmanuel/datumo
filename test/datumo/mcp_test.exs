defmodule Datumo.MCPTest do
  use ExUnit.Case, async: true

  import Plug.Test
  import Plug.Conn

  alias Datumo.EntryTest.Model
  alias Datumo.Lending.BookAdded

  setup do
    {:ok, store} = Datumo.Store.Memory.start_link()
    Process.put(:entry_store, store)

    for book <- ["b1", "b2"] do
      {:ok, _} =
        Datumo.Store.append(store, [Datumo.Event.to_event(%BookAdded{book_id: book})], {:none, 0})
    end

    :ok
  end

  defp rpc(method, params \\ %{}, actor \\ %{member_id: "ana"}) do
    message = %{"jsonrpc" => "2.0", "id" => 1, "method" => method, "params" => params}
    {:reply, %{"id" => 1} = response} = Datumo.MCP.handle(Model, message, actor)
    response
  end

  defp call_tool(name, arguments, actor \\ %{member_id: "ana"}) do
    %{"result" => result} = rpc("tools/call", %{"name" => name, "arguments" => arguments}, actor)
    result
  end

  describe "the protocol" do
    test "initialize: the version the client asks for, when spoken; tools" do
      %{"result" => result} = rpc("initialize", %{"protocolVersion" => "2025-06-18"})
      assert result["protocolVersion"] == "2025-06-18"
      assert result["capabilities"] == %{"tools" => %{"listChanged" => false}}
      assert result["serverInfo"]["name"] == "Entry"

      %{"result" => result} = rpc("initialize", %{"protocolVersion" => "1999-01-01"})
      assert result["protocolVersion"] == hd(Datumo.MCP.protocol_versions())
    end

    test "ping, notifications, unknown methods, malformed messages" do
      assert %{"result" => %{}} = rpc("ping")

      assert Datumo.MCP.handle(
               Model,
               %{"jsonrpc" => "2.0", "method" => "notifications/initialized"},
               nil
             ) == :noreply

      assert %{"error" => %{"code" => -32601}} = rpc("resources/list")

      assert {:reply, %{"id" => nil, "error" => %{"code" => -32600}}} =
               Datumo.MCP.handle(Model, [%{"jsonrpc" => "2.0"}], nil)

      assert {:reply, %{"id" => 7, "error" => %{"code" => -32600}}} =
               Datumo.MCP.handle(Model, %{"id" => 7, "method" => "ping"}, nil)
    end

    test "an MCP client is never :system" do
      assert_raise ArgumentError, fn -> rpc("ping", %{}, :system) end
    end
  end

  describe "tools" do
    test "the list: only what the caller may call, never slices without access" do
      %{"result" => %{"tools" => tools}} = rpc("tools/list")

      # In the model's order (since 0.7.103).
      assert Enum.map(tools, & &1["name"]) ==
               ["borrow-book", "my-loans", "my-loans-by-id", "loan", "shelfs-books"]

      borrow = Enum.find(tools, &(&1["name"] == "borrow-book"))
      assert borrow["title"] == "Borrow book"
      assert borrow["inputSchema"]["properties"] |> Map.keys() == ["book_id"]
      assert borrow["inputSchema"]["required"] == ["book_id"]
      assert borrow["description"] =~ "unknown_book"
      assert borrow["annotations"]["readOnlyHint"] == false

      assert Enum.find(tools, &(&1["name"] == "loan"))["annotations"]["readOnlyHint"]

      %{"result" => %{"tools" => tools}} = rpc("tools/list", %{}, nil)
      assert Enum.map(tools, & &1["name"]) == ["shelfs-books"]
    end

    test "a command: the actor from the transport, the events back" do
      result = call_tool("borrow-book", %{"book_id" => "b1", "member_id" => "forged"})
      refute result["isError"]

      assert [%{"type" => "BookLent", "data" => %{"member_id" => "ana"}}] =
               result["structuredContent"]["events"]

      assert Jason.decode!(hd(result["content"])["text"])["events"] |> length() == 1
    end

    test "refusals are tool errors the agent can read" do
      call_tool("borrow-book", %{"book_id" => "b1"})

      result = call_tool("borrow-book", %{"book_id" => "b1"}, %{member_id: "bea"})
      assert result["isError"]

      assert result["structuredContent"] == %{
               "error" => "book_already_lent",
               "message" => "Book already lent"
             }

      result = call_tool("borrow-book", %{})
      assert result["isError"]
      assert result["structuredContent"]["errors"] == %{"book_id" => ["can't be blank"]}

      result = call_tool("borrow-book", %{"book_id" => "b2"}, nil)
      assert result["isError"]

      assert result["structuredContent"] == %{
               "error" => "unauthorized",
               "message" => "You aren't allowed to do this."
             }
    end

    test "unknown tools and slices without access are protocol errors" do
      for name <- ["nope", "borrow-book-undeclared"] do
        assert %{"error" => %{"code" => -32602}} =
                 rpc("tools/call", %{"name" => name, "arguments" => %{}})
      end
    end

    test "a view: its args as the read model takes them, scoped to the caller" do
      call_tool("borrow-book", %{"book_id" => "b1"})

      result = call_tool("my-loans", %{})
      refute result["isError"]
      assert [%{"book_id" => "b1", "member_id" => "ana"}] = result["structuredContent"]["view"]

      assert call_tool("my-loans", %{}, %{member_id: "bea"})["structuredContent"]["view"] == []

      assert [_, _] = call_tool("shelfs-books", %{}, nil)["structuredContent"]["view"]
    end
  end

  describe "over HTTP" do
    @opts Datumo.MCP.Plug.init(model: Model)

    defp post_rpc(body, headers \\ [], opts \\ @opts) do
      headers
      |> Enum.reduce(
        conn(:post, "/", Jason.encode!(body))
        |> put_req_header("content-type", "application/json"),
        fn {k, v}, conn -> put_req_header(conn, k, v) end
      )
      |> Datumo.MCP.Plug.call(opts)
    end

    test "a request gets its answer as JSON; the actor comes from identify/1" do
      conn =
        post_rpc(
          %{
            "jsonrpc" => "2.0",
            "id" => "a",
            "method" => "tools/call",
            "params" => %{"name" => "borrow-book", "arguments" => %{"book_id" => "b1"}}
          },
          [{"x-member", "ana"}]
        )

      assert conn.status == 200
      body = Jason.decode!(conn.resp_body)
      assert body["id"] == "a"

      assert [%{"data" => %{"member_id" => "ana"}}] =
               body["result"]["structuredContent"]["events"]
    end

    test "notifications get 202; GET gets 405; bad JSON gets 400" do
      assert post_rpc(%{"jsonrpc" => "2.0", "method" => "notifications/initialized"}).status ==
               202

      conn = Datumo.MCP.Plug.call(conn(:get, "/"), @opts)
      assert conn.status == 405

      conn =
        conn(:post, "/", "{nope")
        |> put_req_header("content-type", "application/json")
        |> Datumo.MCP.Plug.call(@opts)

      assert conn.status == 400
      assert Jason.decode!(conn.resp_body)["error"]["code"] == -32700
    end

    test "origin and protocol version" do
      ping = %{"jsonrpc" => "2.0", "id" => 1, "method" => "ping"}
      assert post_rpc(ping, [{"origin", "https://evil.example"}]).status == 403
      assert post_rpc(ping, [{"origin", "http://www.example.com"}]).status == 200

      opts = Datumo.MCP.Plug.init(model: Model, origins: ["https://app.example"])
      assert post_rpc(ping, [{"origin", "https://app.example"}], opts).status == 200

      assert post_rpc(ping, [{"mcp-protocol-version", "1999-01-01"}]).status == 400
      assert post_rpc(ping, [{"mcp-protocol-version", "2025-06-18"}]).status == 200
    end

    test "require_actor: 401 with WWW-Authenticate when no one is calling" do
      opts = Datumo.MCP.Plug.init(model: Model, require_actor: true)
      ping = %{"jsonrpc" => "2.0", "id" => 1, "method" => "ping"}

      conn = post_rpc(ping, [], opts)
      assert conn.status == 401
      assert get_resp_header(conn, "www-authenticate") == ["Bearer"]

      assert post_rpc(ping, [{"x-member", "ana"}], opts).status == 200
    end
  end
end
