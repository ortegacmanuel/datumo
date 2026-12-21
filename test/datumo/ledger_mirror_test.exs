defmodule Datumo.Ledger.S3Test do
  use ExUnit.Case, async: true

  alias Datumo.Ledger.S3

  # AWS's own example, "GET Object", in the S3 Signature Version 4 docs.
  test "signs AWS's documented example the way AWS does" do
    headers =
      S3.sign(
        :get,
        "examplebucket.s3.amazonaws.com",
        "/test.txt",
        %{"Range" => "bytes=0-9"},
        "",
        ~U[2013-05-24 00:00:00Z],
        region: "us-east-1",
        access_key_id: "AKIAIOSFODNN7EXAMPLE",
        secret_access_key: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"
      )

    assert headers["authorization"] ==
             "AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request, " <>
               "SignedHeaders=host;range;x-amz-content-sha256;x-amz-date, " <>
               "Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41"
  end

  test "the request has no empty te header (Spaces' proxy refuses it)" do
    {:ok, listen} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listen)

    task =
      Task.async(fn ->
        {:ok, socket} = :gen_tcp.accept(listen, 5_000)
        {:ok, request} = :gen_tcp.recv(socket, 0, 5_000)
        :gen_tcp.send(socket, "HTTP/1.1 404 Not Found\r\ncontent-length: 0\r\n\r\n")
        :gen_tcp.close(socket)
        request
      end)

    opts = [
      endpoint: "http://127.0.0.1:#{port}",
      bucket: "b",
      access_key_id: "k",
      secret_access_key: "s"
    ]

    assert {:error, :not_found} = Datumo.Ledger.S3.get(opts)
    request = Task.await(task)
    assert request =~ "te: trailers\r\n"
    refute request =~ ~r/^te: *\r$/m
  end

  test "puts and gets one object; a missing one is :not_found; credentials from the env" do
    fake = Datumo.FakeS3.start()
    System.put_env("DATUMO_S3_TEST_SECRET", "secret-for-tests")
    opts = Datumo.FakeS3.options(fake, secret_access_key: {:env, "DATUMO_S3_TEST_SECRET"})

    assert S3.get(opts) == {:error, :not_found}
    assert S3.put(opts, "line 1\n") == :ok
    assert S3.get(opts) == {:ok, "line 1\n"}
    assert Datumo.FakeS3.object(fake, "/ledger/erasures.jsonl") == "line 1\n"

    Datumo.FakeS3.failing(fake, true)
    assert {:error, {:http, 503, _}} = S3.put(opts, "line 2\n")
  end
end

defmodule Datumo.Ledger.MirrorTest do
  use ExUnit.Case, async: false
  import ExUnit.CaptureLog

  alias Datumo.FakeS3
  alias Datumo.Ledger.Mirror

  setup do
    root = Path.join(System.tmp_dir!(), "lm" <> Base.encode32(:crypto.strong_rand_bytes(5)))
    on_exit(fn -> File.rm_rf!(root) end)
    fake = FakeS3.start()
    path = Path.join(root, "erasures.jsonl")
    opts = [local: {Datumo.Ledger.Files, path: path}, remote: FakeS3.options(fake)]
    {:ok, fake: fake, opts: opts, path: path}
  end

  defp entry(n), do: %{"kind" => "erase", "key" => "k#{n}", "purpose" => "all"}

  defp eventually(fun, tries \\ 200) do
    cond do
      fun.() -> true
      tries == 0 -> flunk("not within 2 s")
      true -> Process.sleep(10) && eventually(fun, tries - 1)
    end
  end

  defp remote(fake),
    do:
      (FakeS3.object(fake, "/ledger/erasures.jsonl") || "")
      |> String.split("\n", trim: true)
      |> Enum.map(&Jason.decode!/1)

  test "an entry is written here first, then the whole ledger goes up", %{fake: fake} = ctx do
    {:ok, pid} = Mirror.start_link(ctx.opts)
    for n <- 1..5, do: :ok = Datumo.Ledger.append({Mirror, pid}, entry(n))

    assert Datumo.Ledger.entries({Mirror, pid}) == Enum.map(1..5, &entry/1)
    eventually(fn -> remote(fake) == Enum.map(1..5, &entry/1) end)
    # The file is up before the mirror counts it: wait for its own count.
    eventually(fn -> match?(%{local: 5, mirrored: 5, lag: 0}, Mirror.status(pid)) end)
    assert %{last_error: nil} = Mirror.status(pid)
  end

  test "with the remote down, erasing doesn't wait or fail; it catches up later",
       %{fake: fake} = ctx do
    {:ok, pid} = Mirror.start_link(ctx.opts)
    FakeS3.failing(fake, true)

    log =
      capture_log(fn ->
        {time, :ok} = :timer.tc(fn -> Datumo.Ledger.append({Mirror, pid}, entry(1)) end)
        assert time < 100_000
        eventually(fn -> Mirror.status(pid).last_error != nil end)
      end)

    assert log =~ "upload failed"
    assert %{local: 1, mirrored: 0, lag: 1} = Mirror.status(pid)
    assert File.read!(ctx.path) =~ "k1"

    FakeS3.failing(fake, false)
    :ok = Datumo.Ledger.append({Mirror, pid}, entry(2))

    # The retry (after a second) takes both.
    eventually(fn -> remote(fake) == [entry(1), entry(2)] end, 300)
    eventually(fn -> Mirror.status(pid).lag == 0 end)
    assert %{last_error: nil} = Mirror.status(pid)
  end

  test "a lost local ledger: it refuses to start until fetched back", %{fake: fake} = ctx do
    {:ok, pid} = Mirror.start_link(ctx.opts)
    for n <- 1..3, do: :ok = Datumo.Ledger.append({Mirror, pid}, entry(n))
    eventually(fn -> length(remote(fake)) == 3 end)
    GenServer.stop(pid)

    File.rm!(ctx.path)
    Process.flag(:trap_exit, true)

    assert {:error, {:ledger_behind_mirror, message}} = Mirror.start_link(ctx.opts)
    assert message =~ "has 0 entries and its mirror 3"
    # Nothing was overwritten.
    assert length(remote(fake)) == 3

    assert Mirror.fetch(ctx.opts) == {:ok, 3}
    assert Mirror.fetch(ctx.opts) == {:ok, 0}
    {:ok, pid} = Mirror.start_link(ctx.opts)
    assert Datumo.Ledger.entries({Mirror, pid}) == Enum.map(1..3, &entry/1)
  end

  test "a restore refuses a local ledger behind its mirror", %{fake: fake} = ctx do
    {:ok, pid} = Mirror.start_link(ctx.opts)
    for n <- 1..2, do: :ok = Datumo.Ledger.append({Mirror, pid}, entry(n))
    eventually(fn -> length(remote(fake)) == 2 end)
    GenServer.stop(pid)
    File.write!(ctx.path, "")

    manifest = %{"erasures" => 0}
    settings = %{ledger: {Mirror, ctx.opts}}
    assert Datumo.Restore.ledger_problem(settings, manifest) =~ "its mirror 2"
    assert Process.alive?(self())
    {:ok, 2} = Mirror.fetch(ctx.opts)
    assert Datumo.Restore.ledger_problem(settings, manifest) == nil
  end

  test "fetch refuses a local ledger that isn't the start of the remote's", %{fake: fake} = ctx do
    FakeS3.put_object(
      fake,
      "/ledger/erasures.jsonl",
      Jason.encode!(entry(1)) <> "\n" <> Jason.encode!(entry(2)) <> "\n"
    )

    File.mkdir_p!(Path.dirname(ctx.path))
    File.write!(ctx.path, Jason.encode!(entry(9)) <> "\n")
    assert Mirror.fetch(ctx.opts) == {:error, :diverged}
  end

  test "a remote unreachable at start doesn't stop it", ctx do
    opts =
      Keyword.put(ctx.opts, :remote,
        endpoint: "http://127.0.0.1:1",
        bucket: "b",
        access_key_id: "x",
        secret_access_key: "y"
      )

    capture_log(fn ->
      assert {:ok, pid} = Mirror.start_link(opts)
      assert :ok = Datumo.Ledger.append({Mirror, pid}, entry(1))
      assert Mirror.status(pid).last_error != nil
    end)
  end

  test "through the personal layer: an erasure reaches the mirror; Health shows the lag",
       %{fake: fake} = ctx do
    alias Datumo.Personal.Test, as: T
    {:ok, inner} = Datumo.Store.Memory.start_link()

    start_supervised!(
      {Datumo.Store.Personal,
       model: T.Model,
       inner: inner,
       vault: {Datumo.Vault.Memory, []},
       ledger: {Mirror, ctx.opts},
       secret: String.duplicate("k", 32)}
    )

    :ok = Datumo.Store.Personal.erase(T.Model, "u1", :all)
    eventually(fn -> match?([%{"purpose" => "all"}], remote(fake)) end)

    assert %{ledger_mirror: %{lag: 0}} = Datumo.Health.status(model: T.Model, database: "x")
  end
end
