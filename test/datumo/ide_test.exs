defmodule Datumo.IDETest do
  # One Datumo.IDE.State per node: not async.
  use ExUnit.Case, async: false
  import Plug.Test
  import Plug.Conn

  @token "t0k3n"
  @opts Datumo.IDE.init(token: @token)

  setup do
    compile = start_supervised!({Agent, fn -> :noop end})

    start_supervised!(
      {Datumo.IDE.State,
       model: fn -> Datumo.VerifyTest.Model.__datumo_model__() end,
       compile: fn -> Agent.get(compile, & &1) end}
    )

    %{compile: compile}
  end

  defp get(path, cookie \\ @token) do
    conn = conn(:get, "http://localhost" <> path)
    conn = if cookie, do: put_req_cookie(conn, "datumo_ide", cookie), else: conn
    Datumo.IDE.call(conn, @opts)
  end

  test "the token in the URL becomes a cookie, and the URL loses it" do
    conn = Datumo.IDE.call(conn(:get, "http://127.0.0.1/?token=#{@token}"), @opts)
    assert conn.status == 303
    assert get_resp_header(conn, "location") == ["/"]
    assert conn.resp_cookies["datumo_ide"].value == @token
    assert conn.resp_cookies["datumo_ide"].http_only
  end

  test "without the token, or with another, nothing" do
    assert get("/", nil).status == 401
    assert get("/", "wrong").status == 401
    assert Datumo.IDE.call(conn(:get, "http://localhost/?token=wrong"), @opts).status == 401
  end

  test "only requests addressed to localhost" do
    conn = conn(:get, "http://evil.example/") |> put_req_cookie("datumo_ide", @token)
    assert Datumo.IDE.call(conn, @opts).status == 403
  end

  test "the page is the model as a canvas, with its verification, and its stamp" do
    conn = get("/")
    assert conn.status == 200
    body = conn.resp_body
    stamp = get("/stamp").resp_body

    assert body =~ ~s(<body class="lens-model" data-stamp="#{stamp}">)
    assert body =~ ~s(<svg class="chapter" data-chapter="1")
    assert body =~ ~s(<li class="ch" data-chapter="1">)
    assert body =~ ~s(<nav class="rail">)
    assert body =~ "✗ 0 step(s) · 1 scenario(s) failing"
    assert body =~ ~s(<template id="card-s1-1">)
    assert body =~ ~s(<template id="verify-summary">)
    assert body =~ ~s(<script src="/assets/ide.js)
    # it views; nothing on it edits the model
    refute body =~ ~r/<form|method="post"/i
  end

  test "Live: not attached without --node, and asks for a type" do
    Datumo.IDE.Live.detach()
    assert %{status: 200, resp_body: body} = get("/live.json")
    assert Jason.decode!(body) == %{"attached" => false}
    assert get("/live/events.json").status == 400

    assert Jason.decode!(get("/live/events.json?type=X").resp_body) == %{
             "error" => "not attached"
           }

    assert get("/").resp_body =~ ~s(data-lens="live")
    assert get("/").resp_body =~ ~s(data-lens="inspect")
    assert get("/").resp_body =~ ~s(data-view="Loans")
    assert get("/live/view.json").status == 400

    assert Jason.decode!(get("/live/view.json?name=Loans").resp_body) == %{
             "error" => "not attached"
           }
  end

  test "serves its own JS and CSS, and nothing else from priv" do
    assert %{status: 200, resp_body: js} = get("/assets/ide.js")
    assert js =~ "Datumo IDE"
    assert get("/assets/ide.css").status == 200
    assert get("/assets/other.js").status == 404
    assert get("/assets/ide.js", nil).status == 401
  end

  test "model.json and verify.json" do
    assert %{"datumo_model" => 1, "name" => "Verify"} =
             Jason.decode!(get("/model.json").resp_body)

    assert %{"ok" => false} = Jason.decode!(get("/verify.json").resp_body)
    assert get("/nope").status == 404
  end

  test "a compile error replaces the page until it's fixed, and the stamp changes", %{
    compile: compile
  } do
    stamp = get("/stamp").resp_body

    Agent.update(compile, fn _ -> {:error, ["lib/x.ex: syntax error"]} end)
    broken = get("/")

    assert broken.resp_body =~ "The project doesn't compile"

    assert broken.resp_body =~ "lib/x.ex: syntax error"
    assert get("/stamp").resp_body != stamp

    assert Jason.decode!(get("/verify.json").resp_body) == %{
             "error" => "the project doesn't compile"
           }

    Agent.update(compile, fn _ -> :ok end)
    assert get("/stamp").resp_body == stamp
  end
end
