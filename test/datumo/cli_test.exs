defmodule Datumo.CLITest.Model do
  use Datumo.Model,
    name: "Entry, over HTTP",
    store: {:persistent_term, :get, [{Datumo.CLITest, :store}]},
    identity: Datumo.CLITest.Identity

  alias Datumo.EntryTest
  alias Datumo.Lending

  produced_elsewhere [Lending.BookAdded]

  chapter "Lending" do
    state_change "Borrow book" do
      command EntryTest.Borrow
      decider EntryTest.Decider
      produces Lending.BookLent
      scenarios EntryTest.BorrowScenarios
      access :member
    end

    state_view "My loans" do
      read_model EntryTest.MyLoans
      reads [Lending.BookLent]
      access :member
    end

    state_view "Loan" do
      read_model EntryTest.Loan
      reads [Lending.BookLent]
      access :member
    end

    state_view "Shelf's books" do
      read_model EntryTest.Shelf
      reads [Lending.BookAdded]
      access :public
    end
  end
end

defmodule Datumo.CLITest.Identity do
  @behaviour Datumo.Identity

  @impl true
  def allowed?(%{member_id: id}, :member), do: is_binary(id)
  def allowed?(_actor, _access), do: false

  @impl true
  def audit(%{member_id: id}), do: %{"member_id" => id}

  # A bearer token is the member's name, for the test.
  @impl true
  def identify(conn) do
    case Plug.Conn.get_req_header(conn, "authorization") do
      ["Bearer " <> member] -> %{member_id: member}
      _ -> nil
    end
  end
end

defmodule Datumo.CLITest.Router do
  use Plug.Router

  plug(:match)
  plug(:dispatch)

  forward("/api", to: Datumo.Web, init_opts: [model: Datumo.CLITest.Model])

  forward("/mcp",
    to: Datumo.MCP.Plug,
    init_opts: [model: Datumo.CLITest.Model, require_actor: true]
  )
end

defmodule Datumo.CLITest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias Datumo.Lending.BookAdded

  setup_all do
    {:ok, server} = Bandit.start_link(plug: Datumo.CLITest.Router, port: 0, ip: :loopback)
    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    on_exit(fn -> :persistent_term.erase({__MODULE__, :store}) end)
    %{url: "http://127.0.0.1:#{port}/api"}
  end

  setup do
    {:ok, store} = Datumo.Store.Memory.start_link()
    :persistent_term.put({__MODULE__, :store}, store)

    for book <- ["b1", "b2"] do
      {:ok, _} =
        Datumo.Store.append(store, [Datumo.Event.to_event(%BookAdded{book_id: book})], {:none, 0})
    end

    :ok
  end

  defp datumo(argv, env, input \\ "") do
    parent = self()

    stdout =
      capture_io(input, fn ->
        stderr = capture_io(:stderr, fn -> send(parent, {:code, Datumo.CLI.run(argv, env)}) end)
        send(parent, {:stderr, stderr})
      end)

    assert_received {:code, code}
    assert_received {:stderr, stderr}
    {code, stdout, stderr}
  end

  defp as(url, member), do: %{"DATUMO_URL" => url, "DATUMO_TOKEN" => member}

  test "list: the commands and views, and who may call each", %{url: url} do
    {0, out, _} = datumo(["list"], as(url, "ana"))
    assert out =~ "Entry, over HTTP"
    assert out =~ "borrow-book  (member)  book_id"
    assert out =~ "my-loans  (member)"
  end

  test "call and read, as the token's account", %{url: url} do
    {0, out, _} = datumo(["call", "borrow-book", "book_id=b1"], as(url, "ana"))
    assert %{"events" => [%{"type" => "BookLent", "data" => data}]} = Jason.decode!(out)
    assert data["member_id"] == "ana"

    {0, out, _} = datumo(["read", "my-loans"], as(url, "ana"))
    assert [%{"book_id" => "b1"}] = Jason.decode!(out)

    {0, out, _} = datumo(["read", "loan", "loan_id=#{data["loan_id"]}"], as(url, "ana"))
    assert %{"book_id" => "b1"} = Jason.decode!(out)

    # Not hers: as if it didn't exist.
    {1, out, _} = datumo(["read", "loan", "loan_id=#{data["loan_id"]}"], as(url, "bea"))
    assert Jason.decode!(out) == %{"error" => "not_found"}
  end

  test "exit status: refused 1, no token 2, unreachable 3, bad line 64", %{url: url} do
    {0, _, _} = datumo(["call", "borrow-book", "book_id=b1"], as(url, "ana"))

    {1, out, _} = datumo(["call", "borrow-book", "book_id=b1"], as(url, "bea"))

    assert Jason.decode!(out) == %{
             "error" => "book_already_lent",
             "message" => "Book already lent"
           }

    {1, out, _} = datumo(["call", "borrow-book"], as(url, "ana"))
    assert Jason.decode!(out)["errors"]["book_id"] == ["can't be blank"]

    {2, _, _} = datumo(["call", "borrow-book", "book_id=b2"], %{"DATUMO_URL" => url})
    {0, _, _} = datumo(["read", "shelfs-books"], %{"DATUMO_URL" => url})

    {3, _, err} = datumo(["list"], as("http://127.0.0.1:1/api", "ana"))
    assert err =~ "can't reach"

    {64, _, err} = datumo(["list"], %{})
    assert err =~ "DATUMO_URL"
    {64, _, _} = datumo(["call"], as(url, "ana"))
    {64, _, _} = datumo(["call", "borrow-book", "nope"], as(url, "ana"))
    {64, _, _} = datumo(["call", "borrow-book", "n:={"], as(url, "ana"))
  end

  test "key:=json sends the JSON value", %{url: url} do
    {1, out, _} = datumo(["call", "borrow-book", "book_id:=7"], as(url, "ana"))
    assert Jason.decode!(out)["errors"]["book_id"] == ["is invalid"]
  end

  test "mcp: stdio lines bridged to the app's /mcp, with the token", %{url: url} do
    input =
      [
        %{"jsonrpc" => "2.0", "id" => 1, "method" => "initialize", "params" => %{}},
        %{"jsonrpc" => "2.0", "method" => "notifications/initialized"},
        %{"jsonrpc" => "2.0", "id" => 2, "method" => "tools/list"},
        %{
          "jsonrpc" => "2.0",
          "id" => 3,
          "method" => "tools/call",
          "params" => %{"name" => "borrow-book", "arguments" => %{"book_id" => "b1"}}
        }
      ]
      |> Enum.map_join("\n", &Jason.encode!/1)
      |> Kernel.<>("\nnot json\n")

    {0, out, _} = datumo(["mcp"], as(url, "ana"), input)

    [init, list, call, parse] =
      out |> String.split("\n", trim: true) |> Enum.map(&Jason.decode!/1)

    assert init["result"]["serverInfo"]["name"] == "Entry, over HTTP"
    assert "borrow-book" in Enum.map(list["result"]["tools"], & &1["name"])

    assert [%{"data" => %{"member_id" => "ana"}}] =
             call["result"]["structuredContent"]["events"]

    assert parse["error"]["code"] == -32700

    # Without a token the app wants one: the bridge says so as an error.
    {0, out, _} =
      datumo(
        ["mcp"],
        %{"DATUMO_URL" => url},
        Jason.encode!(%{"jsonrpc" => "2.0", "id" => 9, "method" => "ping"}) <> "\n"
      )

    assert %{"id" => 9, "error" => %{"message" => message}} = Jason.decode!(out)
    assert message =~ "401"
  end
end
