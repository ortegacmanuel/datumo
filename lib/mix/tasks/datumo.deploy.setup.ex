defmodule Mix.Tasks.Datumo.Deploy.Setup do
  @shortdoc "Prepares a server for the app (once; safe to run again)"
  @moduledoc """
  Prepares a Linux server (Ubuntu 24.04 or newer) for this app, over SSH:

      mix datumo.deploy.setup root@203.0.113.10 --domain shop.example.com

  On the server, as root (the script is `Datumo.Deploy.setup_script/1`):

    * a user and `/opt/<app>` (releases, data, ledger, state, backup);
    * `/opt/<app>/.env` with a free port and new secrets, the first time
      only (then kept); every run adds the variables it's missing that the
      app's capabilities and packs need (`Datumo.Deploy.env/2`): new
      secrets generated, the rest commented out for you to fill in;
    * the systemd service, the nightly backup timer (once
      `/opt/<app>/backup.env` is filled), `bin/activate` and `bin/backup`;
    * the proxy site: nginx (with certbot) when the server runs nginx,
      Caddy when nothing listens on ports 80 and 443 (`--proxy nginx|caddy|none`
      to choose);
    * a `deploy` user that may run only `bin/activate`, with a new key for CI.

  Here: `deploy/server.env` (the server, domain, port, proxy: commit it),
  and the GitHub secrets `DEPLOY_SSH_KEY` and `DEPLOY_KNOWN_HOSTS` through
  `gh` when it's installed (otherwise the key is left in `deploy/.ci_key`,
  ignored by git, and the commands are printed).

  It uses your `ssh` (your keys, agent and `~/.ssh/config`). Options:
  `--domain` (required the first time), `--proxy`, `--new-ci-key` (replace
  CI's key), `--yes` (don't ask before setting the GitHub secrets).
  """
  use Mix.Task

  @server_env "deploy/server.env"

  @impl true
  def run(args) do
    {opts, argv} =
      OptionParser.parse!(args,
        strict: [domain: :string, proxy: :string, new_ci_key: :boolean, yes: :boolean]
      )

    target =
      case argv do
        [target] -> target
        _ -> Mix.raise("mix datumo.deploy.setup USER@SERVER --domain DOMAIN")
      end

    known = read_server_env()
    domain = opts[:domain] || known["DOMAIN"] || Mix.raise("--domain is required the first time")
    proxy = opts[:proxy] || "auto"

    unless proxy in ~w(auto nginx caddy none),
      do: Mix.raise("--proxy is auto, nginx, caddy or none")

    unless domain =~ ~r/^[a-z0-9.-]+$/i, do: Mix.raise("#{inspect(domain)} isn't a domain")

    tmp = Path.join(System.tmp_dir!(), "datumo-setup-#{System.unique_integer([:positive])}")
    File.mkdir_p!(tmp)

    try do
      key = if opts[:new_ci_key] || known["CI_KEY"] != "installed", do: new_key(tmp)

      app = Mix.Project.config()[:app]
      a = Mix.Tasks.Datumo.Gen.Deploy.assigns(app)

      a = %{
        a
        | domain: domain,
          proxy: proxy,
          ci_key: if(key, do: String.trim(File.read!(key <> ".pub")), else: "")
      }

      script = Path.join(tmp, "setup.sh")
      File.write!(script, Datumo.Deploy.setup_script(a))
      out = Path.join(tmp, "out")

      Mix.shell().info([:green, "* running ", :reset, "the setup on #{target}"])

      {_, status} =
        System.cmd(
          "bash",
          [
            "-c",
            "set -o pipefail; ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new \"$1\" 'bash -s' < \"$2\" | tee \"$3\"",
            "setup",
            target,
            script,
            out
          ],
          into: IO.stream(:stdio, :line),
          stderr_to_stdout: true
        )

      if status != 0, do: Mix.raise("the setup failed on #{target} (exit #{status})")

      server = parse(File.read!(out))
      host = target |> String.split("@") |> List.last()

      write_server_env(%{
        "HOST" => host,
        "DOMAIN" => domain,
        "PORT" => server["PORT"],
        "PROXY" => server["PROXY"],
        "OS" => server["OS"],
        "CI_KEY" => if(key || known["CI_KEY"] == "installed", do: "installed", else: "")
      })

      if key, do: secrets(key, host, opts[:yes])

      for var <- server[:secrets] do
        why =
          if var == a.vault_secret_var,
            do: " (without it the vault can't be read)",
            else: ""

        Mix.shell().info("""

        #{var} was created on the server. Keep a copy in your password manager#{why}; read it with:

            ssh #{target} grep ^#{var}= #{a.base}/.env
        """)
      end

      if server[:unset] != [] do
        Mix.shell().info("\nTo fill in #{a.base}/.env on the server (then restart the app):")

        for var <- server[:unset] do
          for = Enum.find_value(a.env, "", &(&1.name == var && " (#{&1.for})"))
          Mix.shell().info("  * #{var}#{for}")
        end

        Mix.shell().info(
          "Then mix datumo.deploy.check #{target} runs each capability's checks on the server."
        )
      end

      if server["BACKUPS"] == "on", do: drill_secrets(target, a.base, opts[:yes])

      if server["BACKUPS"] == "off" do
        Mix.shell().info("""

        Backups are off until #{a.base}/backup.env is filled (restic, S3-compatible storage);
        then run this again.
        """)
      end

      Mix.shell().info("\nCommit #{@server_env} and push to main: CI deploys.")
    after
      File.rm_rf!(tmp)
    end
  end

  defp new_key(tmp) do
    path = Path.join(tmp, "ci_key")
    app = Mix.Project.config()[:app]

    {_, 0} =
      System.cmd("ssh-keygen", [
        "-q",
        "-t",
        "ed25519",
        "-N",
        "",
        "-C",
        "#{app} deploy (CI)",
        "-f",
        path
      ])

    path
  end

  defp secrets(key, host, yes) do
    known_hosts =
      case System.cmd("ssh-keygen", ["-F", host], stderr_to_stdout: true) do
        {out, 0} ->
          out
          |> String.split("\n")
          |> Enum.reject(&String.starts_with?(&1, "#"))
          |> Enum.join("\n")

        _ ->
          elem(System.cmd("ssh-keyscan", ["-q", host], stderr_to_stdout: true), 0)
      end

    gh? = System.find_executable("gh") != nil

    if gh? and
         (yes ||
            Mix.shell().yes?(
              "\nSet DEPLOY_SSH_KEY and DEPLOY_KNOWN_HOSTS in this repo's GitHub secrets with gh?"
            )) do
      gh_secret!("DEPLOY_SSH_KEY", File.read!(key))
      gh_secret!("DEPLOY_KNOWN_HOSTS", known_hosts)

      Mix.shell().info([
        :green,
        "* set ",
        :reset,
        "GitHub secrets DEPLOY_SSH_KEY and DEPLOY_KNOWN_HOSTS"
      ])
    else
      File.mkdir_p!("deploy")
      File.cp!(key, "deploy/.ci_key")
      File.chmod!("deploy/.ci_key", 0o600)
      File.write!("deploy/.ci_key.known_hosts", known_hosts)

      Mix.shell().info("""

      CI's key is in deploy/.ci_key (ignored by git). Set the GitHub secrets, then delete both files:

          gh secret set DEPLOY_SSH_KEY < deploy/.ci_key
          gh secret set DEPLOY_KNOWN_HOSTS < deploy/.ci_key.known_hosts
          rm deploy/.ci_key deploy/.ci_key.known_hosts
      """)
    end
  end

  defp gh_secret!(name, value) do
    case System.cmd("gh", ["secret", "set", name, "-R", gh_repo!(), "--body", value],
           stderr_to_stdout: true
         ) do
      {_, 0} -> :ok
      {out, _} -> Mix.raise("gh couldn't set #{name}: #{String.trim(out)}")
    end
  end

  # owner/repo from GH_REPO, or from the origin remote: gh can't tell it from
  # a remote that uses an ssh host alias (git@github-work:owner/repo.git).
  @doc false
  def gh_repo!(url \\ nil) do
    url = url || System.get_env("GH_REPO") || origin()

    case Regex.run(~r{([\w.-]+)/([\w.-]+?)(?:\.git)?/?$}, url || "") do
      [_, owner, repo] ->
        "#{owner}/#{repo}"

      _ ->
        Mix.raise(
          "can't tell this repo's GitHub owner/name from #{inspect(url)}: set GH_REPO=owner/repo"
        )
    end
  end

  defp origin do
    case System.cmd("git", ["remote", "get-url", "origin"], stderr_to_stdout: true) do
      {url, 0} -> String.trim(url)
      _ -> nil
    end
  end

  @drill_secrets ~w(RESTIC_REPOSITORY RESTIC_PASSWORD AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY)

  # The restore drill (drill.yml) reads the backups as the server writes
  # them: its secrets come from the server's backup.env, piped from ssh into
  # gh, so the values never pass through here or the terminal.
  defp drill_secrets(target, base, yes) do
    if System.find_executable("gh") != nil and
         (yes ||
            Mix.shell().yes?(
              "\nSet the restore drill's GitHub secrets (#{Enum.join(@drill_secrets, ", ")}) " <>
                "from #{base}/backup.env with gh?"
            )) do
      for var <- @drill_secrets do
        case System.cmd(
               "bash",
               [
                 "-c",
                 ~s(set -o pipefail; ssh -o BatchMode=yes "$1" "sed -n 's/^$2=//p' $3/backup.env" | gh secret set "$2" -R "$4"),
                 "drill",
                 target,
                 var,
                 base,
                 gh_repo!()
               ],
               stderr_to_stdout: true
             ) do
          {_, 0} -> :ok
          {out, _} -> Mix.raise("gh couldn't set #{var}: #{String.trim(out)}")
        end
      end

      Mix.shell().info([:green, "* set ", :reset, "the restore drill's GitHub secrets"])
    else
      Mix.shell().info("""

      The restore drill (.github/workflows/drill.yml) needs #{Enum.join(@drill_secrets, ", ")}
      in this repo's GitHub secrets, as in #{base}/backup.env; for each:

          ssh #{target} "sed -n 's/^VAR=//p' #{base}/backup.env" | gh secret set VAR
      """)
    end
  end

  @doc false
  def parse(output) do
    lines = String.split(output, "\n")

    server =
      for "DATUMO server " <> pair <- lines,
          [k, v] = String.split(pair, "=", parts: 2),
          into: %{},
          do: {k, String.trim(v)}

    server
    |> Map.put(:secrets, Enum.uniq(for("DATUMO secret " <> var <- lines, do: String.trim(var))))
    |> Map.put(:unset, Enum.uniq(for("DATUMO unset " <> var <- lines, do: String.trim(var))))
  end

  defp read_server_env do
    if File.exists?(@server_env) do
      for line <- File.read!(@server_env) |> String.split("\n"),
          [k, v] <- [String.split(line, "=", parts: 2)],
          not String.starts_with?(k, "#"),
          into: %{},
          do: {String.trim(k), String.trim(v)}
    else
      %{}
    end
  end

  defp write_server_env(values) do
    File.mkdir_p!("deploy")

    File.write!(
      @server_env,
      "# The server this app deploys to (mix datumo.deploy.setup). No secrets: commit it.\n" <>
        Enum.map_join(~w(HOST DOMAIN PORT PROXY OS CI_KEY), "", &"#{&1}=#{values[&1]}\n")
    )

    Mix.shell().info([:green, "* writing ", :reset, @server_env])
  end
end
