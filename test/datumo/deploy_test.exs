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
             :secrets => ["SHOP_VAULT_SECRET"]
           }
  end

  test "the GitHub repo, from the remote, also through an ssh host alias" do
    alias Mix.Tasks.Datumo.Deploy.Setup
    assert Setup.gh_repo!("git@github-work:acme/shop.git") == "acme/shop"
    assert Setup.gh_repo!("git@github.com:acme/shop") == "acme/shop"
    assert Setup.gh_repo!("https://github.com/acme/my.app.git") == "acme/my.app"
    assert Setup.gh_repo!("acme/shop") == "acme/shop"
  end
end
