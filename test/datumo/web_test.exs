defmodule Datumo.WebTest do
  use ExUnit.Case, async: true

  import Plug.Test
  import Plug.Conn

  alias Datumo.Lending.BookAdded

  @opts Datumo.Web.init(model: Datumo.EntryTest.Model)

  setup do
    {:ok, store} = Datumo.Store.Memory.start_link()
    Process.put(:entry_store, store)

    for book <- ["b1", "b2"] do
      {:ok, _} =
        Datumo.Store.append(store, [Datumo.Event.to_event(%BookAdded{book_id: book})], {:none, 0})
    end

    :ok
  end

  defp call(conn), do: Datumo.Web.call(conn, @opts)
  defp body(conn), do: Jason.decode!(conn.resp_body)

  defp post_json(path, params, member) do
    conn(:post, path, Jason.encode!(params))
    |> put_req_header("content-type", "application/json")
    |> then(&if(member, do: put_req_header(&1, "x-member", member), else: &1))
    |> call()
  end

  test "slugs: lower case, ASCII, apostrophes dropped" do
    assert Datumo.Web.slug("Member's loans") == "members-loans"

    assert Datumo.Web.slug("Añadir un productor a mi cartera") ==
             "anadir-un-productor-a-mi-cartera"
  end

  test "the index lists what can be called, without the fields the server fills" do
    conn = call(conn(:get, "/"))
    assert conn.status == 200
    index = body(conn)

    assert [%{"slug" => "borrow-book", "access" => "member", "fields" => fields}] =
             index["commands"]

    assert Map.keys(fields) == ["book_id"]

    # In the model's order (since 0.7.103).
    assert Enum.map(index["views"], & &1["slug"]) == [
             "my-loans",
             "my-loans-by-id",
             "loan",
             "shelfs-books"
           ]
  end

  test "a command: the actor from the request, the events back" do
    conn = post_json("/commands/borrow-book", %{book_id: "b1", member_id: "forged"}, "ana")

    assert conn.status == 200
    assert [%{"type" => "BookLent", "data" => %{"member_id" => "ana"}}] = body(conn)["events"]
  end

  test "status codes" do
    assert post_json("/commands/borrow-book", %{book_id: "b1"}, nil).status == 401
    assert post_json("/commands/nope", %{}, "ana").status == 404
    assert post_json("/commands/my-loans", %{}, "ana").status == 404
    assert post_json("/commands/borrow-book-undeclared", %{}, "ana").status == 404

    conn = post_json("/commands/borrow-book", %{}, "ana")
    assert conn.status == 422
    assert body(conn)["errors"]["book_id"] == ["can't be blank"]

    assert post_json("/commands/borrow-book", %{book_id: "b1"}, "ana").status == 200
    conn = post_json("/commands/borrow-book", %{book_id: "b1"}, "bea")
    assert conn.status == 409
    assert body(conn) == %{"error" => "book_already_lent", "message" => "Book already lent"}
  end

  test "a view: scoped by the actor; args from the query string" do
    post_json("/commands/borrow-book", %{book_id: "b1"}, "ana")
    post_json("/commands/borrow-book", %{book_id: "b2"}, "bea")

    conn =
      conn(:get, "/views/my-loans?member_id=bea") |> put_req_header("x-member", "ana") |> call()

    assert conn.status == 200
    assert [%{"book_id" => "b1"}] = body(conn)

    assert call(conn(:get, "/views/my-loans")).status == 401

    conn = call(conn(:get, "/views/shelfs-books?limit=1"))
    assert conn.status == 200
    assert body(conn) == ["b1"]
  end

  test "the OpenAPI: bodies without the server's fields, the scenarios' errors, the security" do
    opts =
      Datumo.Web.init(
        model: Datumo.EntryTest.Model,
        openapi: [
          version: "1",
          security_schemes: %{
            "member" => %{"type" => "apiKey", "in" => "header", "name" => "x-member"}
          }
        ]
      )

    conn = Datumo.Web.call(%{conn(:get, "/openapi.json") | script_name: ["api"]}, opts)
    assert conn.status == 200
    spec = body(conn)

    assert spec["openapi"] == "3.1.0"
    assert spec["info"] == %{"title" => "Entry", "version" => "1"}
    assert spec["servers"] == [%{"url" => "/api"}]

    assert Map.keys(spec["paths"]) ==
             [
               "/commands/borrow-book",
               "/views/loan",
               "/views/my-loans",
               "/views/my-loans-by-id",
               "/views/shelfs-books"
             ]

    borrow = spec["paths"]["/commands/borrow-book"]["post"]
    schema = borrow["requestBody"]["content"]["application/json"]["schema"]
    assert schema["properties"] == %{"book_id" => %{"type" => "string"}}
    assert schema["required"] == ["book_id"]
    assert borrow["security"] == [%{"member" => []}]
    assert borrow["x-datumo-access"] == "member"

    events = borrow["responses"]["200"]["content"]["application/json"]["schema"]

    assert events["properties"]["events"]["items"]["properties"]["type"] == %{
             "const" => "BookLent"
           }

    shelf = spec["paths"]["/views/shelfs-books"]["get"]
    refute Map.has_key?(shelf, "security")
    refute Map.has_key?(shelf["responses"], "401")
  end

  test "the OpenAPI of a model with scenarios lists their errors" do
    spec = Datumo.Web.OpenAPI.spec(Datumo.EntryTest.Model)
    assert get_in(spec, ["components", "securitySchemes"]) == nil
    assert spec["servers"] == [%{"url" => "/"}]

    conflict = spec["paths"]["/commands/borrow-book"]["post"]["responses"]["409"]

    assert conflict["content"]["application/json"]["schema"]["properties"]["error"]["enum"] ==
             ["unknown_book"]
  end

  test "/docs: only when asked for; the page reads the spec where the API is mounted" do
    assert call(conn(:get, "/docs")).status == 404

    opts = Datumo.Web.init(model: Datumo.EntryTest.Model, docs: true)
    conn = Datumo.Web.call(%{conn(:get, "/docs") | script_name: ["api"]}, opts)

    assert conn.status == 200
    assert [content_type] = get_resp_header(conn, "content-type")
    assert content_type =~ "text/html"
    assert conn.resp_body =~ ~s("url":"/api/openapi.json")
    assert conn.resp_body =~ ~s("proxyUrl":"")
    assert conn.resp_body =~ ~s("telemetry":false)
    assert conn.resp_body =~ ~s(integrity="sha384-)
    assert conn.resp_body =~ "<title>Entry · API</title>"
  end

  test "a view of one record: 404 for one the actor may not see, as for a missing one" do
    conn = post_json("/commands/borrow-book", %{book_id: "b1"}, "ana")
    [%{"data" => %{"loan_id" => loan}}] = body(conn)["events"]

    get = fn member, id ->
      conn(:get, "/views/loan?loan_id=#{id}") |> put_req_header("x-member", member) |> call()
    end

    assert get.("ana", loan).status == 200
    assert get.("bea", loan).status == 404
    assert get.("ana", "nope").status == 404
  end
end
