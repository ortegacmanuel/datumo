# An S3 stand-in for Datumo.Ledger.S3 and Datumo.Ledger.Mirror's tests:
# objects in memory, served over HTTP by Bandit. It checks what a real one
# would refuse (no signature, a body that doesn't match its hash) and can be
# told to fail.
defmodule Datumo.FakeS3 do
  @behaviour Plug
  import Plug.Conn

  def start do
    {:ok, agent} = Agent.start_link(fn -> %{objects: %{}, failing: false, requests: 0} end)

    {:ok, server} =
      Bandit.start_link(
        plug: {__MODULE__, agent},
        port: 0,
        ip: {127, 0, 0, 1},
        startup_log: false
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    %{agent: agent, server: server, endpoint: "http://127.0.0.1:#{port}"}
  end

  def options(fake, more \\ []) do
    [
      endpoint: fake.endpoint,
      bucket: "ledger",
      access_key_id: "AKIDTEST",
      secret_access_key: "secret-for-tests"
    ] ++ more
  end

  def failing(fake, on?), do: Agent.update(fake.agent, &%{&1 | failing: on?})
  def object(fake, path), do: Agent.get(fake.agent, & &1.objects[path])
  def put_object(fake, path, body), do: Agent.update(fake.agent, &put_in(&1.objects[path], body))
  def requests(fake), do: Agent.get(fake.agent, & &1.requests)

  @impl true
  def init(agent), do: agent

  @impl true
  def call(conn, agent) do
    Agent.update(agent, &%{&1 | requests: &1.requests + 1})
    {:ok, body, conn} = read_body(conn)
    hash = Base.encode16(:crypto.hash(:sha256, body), case: :lower)
    [auth] = get_req_header(conn, "authorization") |> Enum.take(1) |> pad()

    cond do
      Agent.get(agent, & &1.failing) ->
        send_resp(conn, 503, "SlowDown")

      not String.starts_with?(auth, "AWS4-HMAC-SHA256 Credential=AKIDTEST/") ->
        send_resp(conn, 403, "AccessDenied")

      get_req_header(conn, "x-amz-content-sha256") != [hash] ->
        send_resp(conn, 400, "XAmzContentSHA256Mismatch")

      conn.method == "PUT" ->
        Agent.update(agent, &put_in(&1.objects[conn.request_path], body))
        send_resp(conn, 200, "")

      conn.method == "GET" ->
        case Agent.get(agent, & &1.objects[conn.request_path]) do
          nil -> send_resp(conn, 404, "NoSuchKey")
          object -> send_resp(conn, 200, object)
        end
    end
  end

  defp pad([]), do: [""]
  defp pad(list), do: list
end
