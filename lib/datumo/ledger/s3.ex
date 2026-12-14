defmodule Datumo.Ledger.S3 do
  @moduledoc """
  The little of S3 the ledger mirror needs (`Datumo.Ledger.Mirror`): put
  and get one object, signed with AWS Signature Version 4. Any
  S3-compatible storage: Hetzner Object Storage, DigitalOcean Spaces,
  MinIO, AWS. Built on OTP (`:httpc`, `:crypto`), no dependency.

  Options:

    * `endpoint:` — `"https://fsn1.your-objectstorage.com"` (path-style
      addressing: `<endpoint>/<bucket>/<key>`).
    * `bucket:`, `key:` (the object, default `"erasures.jsonl"`).
    * `region:` — default `"us-east-1"` (what most compatible storages
      accept when they don't care).
    * `access_key_id:`, `secret_access_key:` — a string, or `{:env, NAME}`
      read when used.
  """

  @doc "Puts `body` as the object. `:ok` or `{:error, reason}`."
  def put(opts, body) do
    case request(:put, opts, body) do
      {:ok, status, _body} when status in 200..299 -> :ok
      {:ok, status, body} -> {:error, {:http, status, String.slice(body, 0, 200)}}
      {:error, _} = error -> error
    end
  end

  @doc "Gets the object: `{:ok, body}`, `{:error, :not_found}` or `{:error, reason}`."
  def get(opts) do
    case request(:get, opts, "") do
      {:ok, status, body} when status in 200..299 -> {:ok, body}
      {:ok, 404, _body} -> {:error, :not_found}
      {:ok, status, body} -> {:error, {:http, status, String.slice(body, 0, 200)}}
      {:error, _} = error -> error
    end
  end

  defp request(method, opts, body) do
    {:ok, _} = Application.ensure_all_started([:inets, :ssl])
    uri = URI.parse(Keyword.fetch!(opts, :endpoint))

    path =
      "/" <> Keyword.fetch!(opts, :bucket) <> "/" <> Keyword.get(opts, :key, "erasures.jsonl")

    host = if uri.port in [80, 443, nil], do: uri.host, else: "#{uri.host}:#{uri.port}"
    now = DateTime.utc_now()

    headers =
      sign(method, host, path, %{}, body, now,
        region: Keyword.get(opts, :region, "us-east-1"),
        access_key_id: value(Keyword.fetch!(opts, :access_key_id)),
        secret_access_key: value(Keyword.fetch!(opts, :secret_access_key))
      )

    url = String.to_charlist("#{uri.scheme}://#{host}#{encode_path(path)}")

    # :httpc sends an empty `te:` unless told otherwise, and some storages'
    # proxies refuse it (DigitalOcean Spaces answers 503).
    http_headers =
      [{~c"te", ~c"trailers"}] ++
        for {k, v} <- headers, k != "host", do: {String.to_charlist(k), String.to_charlist(v)}

    http_request =
      case method do
        :get -> {url, http_headers}
        :put -> {url, http_headers, ~c"application/octet-stream", body}
      end

    ssl = [
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
    ]

    case :httpc.request(method, http_request, [timeout: 15_000, connect_timeout: 5_000, ssl: ssl],
           body_format: :binary
         ) do
      {:ok, {{_, status, _}, _headers, response}} -> {:ok, status, response}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc false
  # The headers of a request signed with SigV4 (S3), `host` included:
  # https://docs.aws.amazon.com/AmazonS3/latest/API/sig-v4-header-based-auth.html
  def sign(method, host, path, extra_headers, body, now, creds) do
    amz_date = Calendar.strftime(now, "%Y%m%dT%H%M%SZ")
    date = Calendar.strftime(now, "%Y%m%d")
    region = Keyword.fetch!(creds, :region)
    payload = hex(:crypto.hash(:sha256, body))

    headers =
      extra_headers
      |> Map.new(fn {k, v} -> {String.downcase(k), String.trim(v)} end)
      |> Map.merge(%{"host" => host, "x-amz-content-sha256" => payload, "x-amz-date" => amz_date})

    names = headers |> Map.keys() |> Enum.sort()
    signed = Enum.join(names, ";")

    canonical =
      Enum.join(
        [
          method |> to_string() |> String.upcase(),
          encode_path(path),
          "",
          Enum.map_join(names, "", &"#{&1}:#{headers[&1]}\n"),
          signed,
          payload
        ],
        "\n"
      )

    scope = "#{date}/#{region}/s3/aws4_request"

    to_sign =
      Enum.join(
        ["AWS4-HMAC-SHA256", amz_date, scope, hex(:crypto.hash(:sha256, canonical))],
        "\n"
      )

    key =
      Enum.reduce(
        [date, region, "s3", "aws4_request"],
        "AWS4" <> creds[:secret_access_key],
        fn part, k ->
          :crypto.mac(:hmac, :sha256, k, part)
        end
      )

    signature = hex(:crypto.mac(:hmac, :sha256, key, to_sign))

    Map.put(
      headers,
      "authorization",
      "AWS4-HMAC-SHA256 Credential=#{creds[:access_key_id]}/#{scope}, " <>
        "SignedHeaders=#{signed}, Signature=#{signature}"
    )
  end

  defp encode_path(path),
    do: URI.encode(path, &(URI.char_unreserved?(&1) or &1 == ?/))

  defp hex(bin), do: Base.encode16(bin, case: :lower)

  defp value({:env, name}), do: System.fetch_env!(name)
  defp value(value) when is_binary(value), do: value
end
