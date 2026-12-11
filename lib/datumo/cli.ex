defmodule Datumo.CLI do
  @moduledoc """
  `datumo`: a Datumo app from the terminal, over its HTTP API (`Datumo.Web`)
  and its MCP server (`Datumo.MCP.Plug`). It's a client: it calls the app
  as anyone else does, with the same checks, as the account of its token.

      mix escript.install hex datumo

      export DATUMO_URL=https://example.com/api
      export DATUMO_TOKEN=…            # the app's API key; never a flag

      datumo list                      # its commands and views, and who may call each
      datumo call borrow-book book_id=b1
      datumo call add-shelf books:='["b1","b2"]'
      datumo read my-loans
      datumo read loan loan_id=l1
      datumo mcp                       # a stdio MCP server, bridged to /mcp

  `key=value` sends a string; `key:=json` sends the JSON value (a number,
  `true`, a list…). Answers are printed as JSON on stdout.

  `datumo mcp` is for MCP clients that only start local servers: each
  JSON-RPC line read on stdin is posted to the app's MCP endpoint
  (`DATUMO_MCP_URL`, or `mcp` next to `DATUMO_URL`) with the token, and the
  answer is written on stdout.

  ## Exit status

  | | |
  |---|---|
  | 0 | done |
  | 1 | refused: the decider said no, bad params, or nothing found |
  | 2 | no token, or the token may not do it |
  | 3 | the app can't be reached, or failed |
  | 64 | the command line is wrong |
  """

  # Started when it runs (`:ssl`); not one of Datumo's applications.
  @compile {:no_warn_undefined, [:public_key]}

  @usage """
  usage: datumo list
         datumo call <command> [key=value | key:=json]…
         datumo read <view> [key=value | key:=json]…
         datumo mcp

  env:   DATUMO_URL      the app's API, e.g. https://example.com/api
         DATUMO_TOKEN    its API key
         DATUMO_MCP_URL  its MCP endpoint (default: mcp next to the API)
  """

  @doc false
  def main(argv) do
    # OTP's own reports (a refused TLS certificate…) would repeat, noisily,
    # what the exit status and the message already say.
    :logger.set_primary_config(:level, :warning)
    code = run(argv, System.get_env())
    System.halt(code)
  end

  @doc """
  Runs `argv` with `env` (the environment, as a map) and returns the exit
  status; prints on the group leader. `main/1` halts with it.
  """
  def run(argv, env) do
    with {:ok, command} <- parse(argv),
         {:ok, base} <- base(env) do
      start()
      execute(command, base, env)
    else
      {:usage, message} ->
        IO.puts(:stderr, message <> "\n\n" <> @usage)
        64
    end
  end

  defp parse(["list"]), do: {:ok, :list}
  defp parse(["mcp"]), do: {:ok, :mcp}
  defp parse([h]) when h in ["help", "-h", "--help"], do: {:usage, "datumo"}

  defp parse([verb, slug | pairs]) when verb in ["call", "read"] do
    case params(pairs) do
      {:ok, params} -> {:ok, {String.to_atom(verb), slug, params}}
      error -> error
    end
  end

  defp parse(_), do: {:usage, "datumo: what to do?"}

  defp params(pairs) do
    Enum.reduce_while(pairs, {:ok, %{}}, fn pair, {:ok, acc} ->
      case pair(pair) do
        {:ok, key, value} -> {:cont, {:ok, Map.put(acc, key, value)}}
        :error -> {:halt, {:usage, "datumo: #{inspect(pair)} isn't key=value or key:=json"}}
      end
    end)
  end

  defp pair(pair) do
    case Regex.run(~r/^([^=:]+)(:?=)(.*)$/s, pair) do
      [_, key, "=", value] ->
        {:ok, key, value}

      [_, key, ":=", json] ->
        case Jason.decode(json) do
          {:ok, value} -> {:ok, key, value}
          _ -> :error
        end

      _ ->
        :error
    end
  end

  defp base(env) do
    case env["DATUMO_URL"] do
      url when is_binary(url) and url != "" -> {:ok, String.trim_trailing(url, "/")}
      _ -> {:usage, "datumo: set DATUMO_URL to the app's API"}
    end
  end

  defp start do
    {:ok, _} = Application.ensure_all_started(:inets)
    {:ok, _} = Application.ensure_all_started(:ssl)
    :ok
  end

  defp execute(:list, base, env) do
    case request(:get, base <> "/", nil, env) do
      {:ok, 200, index} ->
        IO.puts(listing(index))
        0

      other ->
        failed(other)
    end
  end

  defp execute({:call, slug, params}, base, env),
    do: answer(request(:post, "#{base}/commands/#{slug}", params, env))

  defp execute({:read, slug, params}, base, env) do
    query = if params == %{}, do: "", else: "?" <> URI.encode_query(Map.new(params, &query/1))
    answer(request(:get, "#{base}/views/#{slug}#{query}", nil, env))
  end

  defp execute(:mcp, base, env) do
    url =
      case env["DATUMO_MCP_URL"] do
        url when is_binary(url) and url != "" -> url
        _ -> base |> URI.parse() |> URI.merge("mcp") |> URI.to_string()
      end

    bridge(url, env)
  end

  defp query({key, value}) when is_binary(value), do: {key, value}
  defp query({key, value}), do: {key, Jason.encode!(value)}

  defp answer({:ok, status, body}) do
    IO.puts(Jason.encode!(body, pretty: true))

    cond do
      status in 200..299 -> 0
      status in [401, 403] -> 2
      status in [404, 409, 422] -> 1
      true -> 3
    end
  end

  defp answer(other), do: failed(other)

  defp failed({:ok, status, body}) when status in [401, 403] do
    IO.puts(:stderr, "datumo: #{status} #{Jason.encode!(body)}")
    2
  end

  defp failed({:ok, status, body}) do
    IO.puts(:stderr, "datumo: #{status} #{Jason.encode!(body)}")
    3
  end

  defp failed({:error, reason}) do
    IO.puts(:stderr, "datumo: can't reach the app: #{inspect(reason)}")
    3
  end

  defp listing(%{"model" => model, "commands" => commands, "views" => views}) do
    command_lines =
      for %{"slug" => slug, "access" => access, "fields" => fields} <- commands do
        "  #{slug}  (#{access})  " <> Enum.join(Map.keys(fields), " ")
      end

    view_lines = for %{"slug" => slug, "access" => access} <- views, do: "  #{slug}  (#{access})"

    Enum.join(
      ["#{model}", "commands:" | command_lines] ++ ["views:" | view_lines],
      "\n"
    )
  end

  # The stdio side of MCP: one JSON-RPC message per line in, one per line
  # out. A notification gets no line back.
  defp bridge(url, env) do
    case IO.read(:stdio, :line) do
      :eof ->
        0

      {:error, _} ->
        0

      line ->
        line = String.trim(line)
        if line != "", do: relay(url, line, env)
        bridge(url, env)
    end
  end

  defp relay(url, line, env) do
    case Jason.decode(line) do
      {:ok, message} ->
        case request(:post, url, message, env, [{~c"accept", ~c"application/json"}]) do
          {:ok, 202, _} ->
            :ok

          {:ok, 200, %{"jsonrpc" => _} = response} ->
            IO.puts(Jason.encode!(response))

          {:ok, status, body} ->
            reply(message, -32000, "the app answered #{status}: #{Jason.encode!(body)}")

          {:error, reason} ->
            reply(message, -32000, "can't reach the app: #{inspect(reason)}")
        end

      {:error, _} ->
        IO.puts(Jason.encode!(error(nil, -32700, "parse error")))
    end
  end

  defp reply(%{"id" => id}, code, message) when is_binary(id) or is_integer(id),
    do: IO.puts(Jason.encode!(error(id, code, message)))

  defp reply(_notification, _code, message), do: IO.puts(:stderr, "datumo: " <> message)

  defp error(id, code, message),
    do: %{"jsonrpc" => "2.0", "id" => id, "error" => %{"code" => code, "message" => message}}

  defp request(method, url, body, env, extra \\ []) do
    headers =
      [{~c"accept", ~c"application/json"} | extra]
      |> Enum.uniq_by(&elem(&1, 0))
      |> then(fn headers ->
        case env["DATUMO_TOKEN"] do
          token when is_binary(token) and token != "" ->
            [{~c"authorization", String.to_charlist("Bearer " <> token)} | headers]

          _ ->
            headers
        end
      end)

    request =
      case body do
        nil -> {String.to_charlist(url), headers}
        body -> {String.to_charlist(url), headers, ~c"application/json", Jason.encode!(body)}
      end

    case :httpc.request(method, request, [ssl: ssl()], body_format: :binary) do
      {:ok, {{_, status, _}, _headers, ""}} ->
        {:ok, status, nil}

      {:ok, {{_, status, _}, _headers, body}} ->
        case Jason.decode(body) do
          {:ok, decoded} -> {:ok, status, decoded}
          {:error, _} -> {:ok, status, body}
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp ssl do
    [
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      depth: 3,
      customize_hostname_check: [
        match_fun: :public_key.pkix_verify_hostname_match_fun(:https)
      ]
    ]
  end
end
