defmodule Datumo.DeployTest do
  use ExUnit.Case, async: true

  alias Datumo.Deploy

  defp bash_ok?(script) do
    path = Path.join(System.tmp_dir!(), "dd#{System.unique_integer([:positive])}.sh")
    File.write!(path, script)

    try do
      {_, status} = System.cmd("bash", ["-n", path], stderr_to_stdout: true)
      status == 0
    after
      File.rm(path)
    end
  end

  test "the setup script is valid bash, carries every server file and the app's settings" do
    for personal <- [true, false] do
      a =
        Deploy.assigns(:shop,
          domain: "shop.example.com",
          ci_key: "ssh-ed25519 AAAA ci",
          personal: personal
        )

      script = Deploy.setup_script(a)

      assert bash_ok?(script)
      assert script =~ "APP=shop"
      assert script =~ "DOMAIN=shop.example.com"
      assert script =~ ~s(CI_KEY='ssh-ed25519 AAAA ci')
      assert script =~ "ExecStartPre=/opt/shop/current/bin/shop eval"
      assert script =~ "shop-deploy ALL=(root) NOPASSWD: /opt/shop/bin/activate\n"
      assert script =~ ~s(runuser -u "$DEPLOY_USER" -- sudo -n "$BASE/bin/activate" --list)
      assert script =~ ~s(DEPLOY_USER="$APP-deploy")
      assert script =~ "proxy_set_header Upgrade $http_upgrade;"
      assert script =~ "reverse_proxy 127.0.0.1:__PORT__"
      assert script =~ "PERSONAL=#{if personal, do: "yes", else: "no"}"
      assert script =~ "VAULT_SECRET_VAR=SHOP_VAULT_SECRET"
    end
  end

  test "the scripts the setup installs are valid bash" do
    a = Deploy.assigns(:shop, domain: "shop.example.com")
    script = Deploy.setup_script(a)

    # Each heredoc's body, as installed.
    bodies =
      Regex.scan(~r/<<'DATUMO_EOF'\n(.*?)DATUMO_EOF/s, script, capture: :all_but_first)
      |> Enum.map(&hd/1)
      |> Enum.filter(&String.starts_with?(&1, "#!/usr/bin/env bash"))

    assert length(bodies) == 2
    assert Enum.all?(bodies, &bash_ok?/1)
  end

  test "the repo's files: the workflow parses as the deploy, env.sh keeps distribution on loopback" do
    a = Deploy.assigns(:shop, assets: false)
    files = Map.new(Deploy.repo_files(a))

    assert files["rel/env.sh.eex"] =~ "RELEASE_NODE=shop@127.0.0.1"
    assert files["rel/env.sh.eex"] =~ "inet_dist_use_interface {127,0,0,1}"
    workflow = files[".github/workflows/deploy.yml"]
    assert workflow =~ ~s(otp-version: "27.3.4.19")
    assert workflow =~ ~s("shop-deploy@$HOST" sudo /opt/shop/bin/activate)
    refute workflow =~ "assets.deploy"
    drill = files[".github/workflows/drill.yml"]
    assert drill =~ ~s|Datumo.Drill.run!(:shop, from: "/opt/shop/backup/cut")|
    assert drill =~ "http://127.0.0.1:4000/up"
    assert drill =~ "restic forget --host shop $KEEP --prune"

    personal = Deploy.assigns(:shop, personal: true) |> Deploy.repo_files() |> Map.new()
    refute personal[".github/workflows/drill.yml"] =~ "/up"
    assert personal[".github/workflows/drill.yml"] =~ "SHOP_VAULT_SECRET"

    assert Deploy.assigns(:shop)
           |> Deploy.repo_files()
           |> Map.new()
           |> Map.fetch!(".github/workflows/deploy.yml") =~ "mix assets.deploy"
  end

  test "the personal runtime block compiles as Elixir" do
    block = Deploy.personal_runtime(Deploy.assigns(:shop))
    assert {:ok, _} = Code.string_to_quoted("import Config\n" <> block)
    assert block =~ ~s(secret: {:env, "SHOP_VAULT_SECRET"})
  end

  test "what the setup reads back from the server" do
    out = """
    ==> Ubuntu 25.10
    DATUMO server PORT=4002
    DATUMO server PROXY=nginx
    DATUMO server OS=ubuntu-25.10
    DATUMO secret SHOP_VAULT_SECRET
    """

    assert Mix.Tasks.Datumo.Deploy.Setup.parse(out) == %{
             "PORT" => "4002",
             "PROXY" => "nginx",
             "OS" => "ubuntu-25.10",
             :secrets => ["SHOP_VAULT_SECRET"],
             :unset => []
           }

    assert %{unset: ["MAIL_API_KEY"]} =
             Mix.Tasks.Datumo.Deploy.Setup.parse("DATUMO unset MAIL_API_KEY\n")
  end

  test "the GitHub repo, from the remote, also through an ssh host alias" do
    alias Mix.Tasks.Datumo.Deploy.Setup
    assert Setup.gh_repo!("git@github-work:acme/shop.git") == "acme/shop"
    assert Setup.gh_repo!("git@github.com:acme/shop") == "acme/shop"
    assert Setup.gh_repo!("https://github.com/acme/my.app.git") == "acme/my.app"
    assert Setup.gh_repo!("acme/shop") == "acme/shop"
  end

  describe "capabilities and packs in the recipe" do
    setup do
      Datumo.Capability.register(Datumo.CapApp.PackHost)
      :ok
    end

    test "the variables: each used capability's env:, each pack's with the app's name" do
      env = Deploy.env(Datumo.CapApp.PackHost, :shop)

      assert [
               %{name: "TESTCAP_ADAPTER", kind: {:default, "none"}, for: "datumo.testcap"},
               %{name: "TESTCAP_KEY", kind: :secret, for: "datumo.testcap"},
               %{name: "SHOP_TOKEN_SECRET", kind: :generated_secret, for: "pack " <> _}
             ] = env

      assert Deploy.drill_env(Datumo.CapApp.PackHost, env) == [
               {"TESTCAP_ADAPTER", "none"},
               {"SHOP_TOKEN_SECRET", :random}
             ]
    end

    test "the setup adds what .env is missing, once, and never touches a line that's there" do
      env = [
        %{name: "MAIL_ADAPTER", kind: {:default, "none"}, for: "datumo.mail"},
        %{name: "MAIL_FROM", kind: {:default, "Shop <no-reply@x.example>"}, for: "datumo.mail"},
        %{name: "MAIL_API_KEY", kind: :secret, for: "datumo.mail"},
        %{name: "SHOP_TOKEN_SECRET", kind: :generated_secret, for: "pack datumo.auth"},
        %{name: "LEDGER_BUCKET", kind: :placeholder, for: "it's the ledger's"}
      ]

      script = Deploy.setup_script(Deploy.assigns(:shop, env: env))
      assert bash_ok?(script)

      [_, section] =
        String.split(script, "# A line that's there, set or commented out, is never touched.",
          parts: 2
        )

      [section, _] = String.split(section, "# --- Datumo's files", parts: 2)

      dir = Path.join(System.tmp_dir!(), "denv#{System.unique_integer([:positive])}")
      File.mkdir_p!(dir)
      File.write!(Path.join(dir, ".env"), "PORT=4000\nLEDGER_BUCKET=kept\n")
      run = Path.join(dir, "run.sh")
      File.write!(run, "set -euo pipefail\nBASE=#{dir}\nsay() { :; }\n" <> section)

      try do
        {out, 0} = System.cmd("bash", [run], stderr_to_stdout: true)
        assert out =~ "DATUMO secret SHOP_TOKEN_SECRET"
        assert out =~ "DATUMO unset MAIL_API_KEY"
        refute out =~ "DATUMO unset LEDGER_BUCKET"

        first = File.read!(Path.join(dir, ".env"))
        assert first =~ "LEDGER_BUCKET=kept\n"
        refute first =~ "#LEDGER_BUCKET="
        assert first =~ "\nMAIL_ADAPTER=none\n"
        assert first =~ ~s(\nMAIL_FROM="Shop <no-reply@x.example>"\n)
        assert first =~ "\n#MAIL_API_KEY=\n"
        assert first =~ ~r/\nSHOP_TOKEN_SECRET=[A-Za-z0-9+\/=]{64}\n/

        # The shell reads it as systemd does.
        {from, 0} = System.cmd("bash", ["-c", ". #{dir}/.env; printf %s \"$MAIL_FROM\""])
        assert from == "Shop <no-reply@x.example>"

        File.write!(Path.join(dir, ".env"), first <> "MAIL_API_KEY=\"k\"\n")
        {out, 0} = System.cmd("bash", [run], stderr_to_stdout: true)
        refute out =~ "DATUMO"
        assert File.read!(Path.join(dir, ".env")) == first <> "MAIL_API_KEY=\"k\"\n"
      after
        File.rm_rf!(dir)
      end
    end

    test "the drill sets each capability's drill: values and throwaway secrets" do
      drill = [{"MAIL_ADAPTER", "none"}, {"SHOP_TOKEN_SECRET", :random}]
      files = Deploy.assigns(:shop, drill: drill) |> Deploy.repo_files() |> Map.new()
      workflow = files[".github/workflows/drill.yml"]

      assert workflow =~ "mail: off"
      assert length(String.split(workflow, "export MAIL_ADAPTER='none'")) == 3
      assert workflow =~ "export SHOP_TOKEN_SECRET=$(openssl rand -base64 48 | tr -d '\\n')"

      plain = Deploy.assigns(:shop) |> Deploy.repo_files() |> Map.new()
      refute plain[".github/workflows/drill.yml"] =~ "mail: off"
    end

    test "deploy.check runs the checks in the running app and never halts it" do
      script =
        Mix.Tasks.Datumo.Deploy.Check.script(:shop, Shop.Model, "me@example.com")

      assert bash_ok?(script)

      assert script =~
               ~s|rpc 'IO.puts("DATUMO check " <> to_string(Datumo.Capability.check(Shop.Model, send_to: "me@example.com")))'|

      refute script =~ "halt"
    end
  end
end
