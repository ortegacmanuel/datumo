defmodule Mix.Tasks.Datumo.Auth.InviteAdmin do
  @shortdoc "Invites the app's first admin (datumo_auth model version 2)"
  @moduledoc """
  Invites the app's first admin by email (`Datumo.Auth.invite_admin/2`)
  and prints the invitation's link; mail sends it too when it's on.

      mix datumo.auth.invite_admin you@example.com                # here (dev)
      mix datumo.auth.invite_admin root@203.0.113.10 you@example.com
      mix datumo.auth.invite_admin root@203.0.113.10 you@example.com --force

  With a server, it runs in the app running there, over SSH and
  `bin/<app> rpc`, as root (like `mix datumo.deploy.check`): nothing is
  restarted and the node is never stopped. Refused when an account
  already has the role, unless `--force`. `--role` (`admin`) and
  `--locale` are passed on. No password passes through a shell.
  """
  use Mix.Task

  @switches [force: :boolean, role: :string, locale: :string]

  @impl true
  def run(args) do
    {opts, argv} = OptionParser.parse!(args, strict: @switches)

    {target, email} =
      case argv do
        [email] -> {nil, email}
        [target, email] -> {target, email}
        _ -> Mix.raise("mix datumo.auth.invite_admin [USER@SERVER] EMAIL [--force]")
      end

    unless Regex.match?(~r/^[^\s"'\\`$<>@]+@[^\s"'\\`$<>@]+\.[^\s"'\\`$<>@]+$/, email),
      do: Mix.raise("#{inspect(email)} isn't an email")

    if opts[:role] && not Regex.match?(~r/^\w+$/, opts[:role]),
      do: Mix.raise("--role #{inspect(opts[:role])} isn't a role's name")

    if opts[:locale] && not Regex.match?(~r/^[\w-]+$/, opts[:locale]),
      do: Mix.raise("--locale #{inspect(opts[:locale])} isn't a locale")

    if target, do: remote(target, email, opts), else: local(email, opts)
  end

  defp local(email, opts) do
    Mix.Task.run("app.start")

    email
    |> Datumo.Auth.invite_admin(invite_opts(opts))
    |> report()
  end

  defp remote(target, email, opts) do
    app = Mix.Project.config()[:app]

    {out, status} =
      System.cmd("ssh", ["-o", "BatchMode=yes", target, "bash -s"],
        input: script(app, email, invite_opts(opts)),
        stderr_to_stdout: true
      )

    if status != 0, do: Mix.raise("couldn't run on #{target} (exit #{status}):\n#{out}")

    case Regex.run(~r/^DATUMO invite (ok|error) (\S+) ?(.*)$/m, out) do
      [_, "ok", mail, link] -> report({:ok, %{link: link, mail: String.to_existing_atom(mail)}})
      [_, "error", "admin_exists", _] -> report({:error, :admin_exists})
      [_, "error", reason, _] -> Mix.raise("not invited: #{reason}")
      _ -> Mix.raise("no answer from the app on #{target}: is it running?\n#{out}")
    end
  end

  @doc false
  # The result comes back as one line; the node is never halted.
  def script(app, email, opts) do
    expr =
      "case Datumo.Auth.invite_admin(#{inspect(email)}, #{inspect(opts)}) do " <>
        "{:ok, r} -> IO.puts(\"DATUMO invite ok \" <> to_string(r.mail) <> \" \" <> r.link); " <>
        "{:error, e} -> IO.puts(\"DATUMO invite error \" <> " <>
        "String.replace(inspect(e), ~r/\\s+/, \"_\")) end"

    """
    set -eu
    APP=#{app}
    BASE=/opt/$APP
    [ "$(id -u)" = 0 ] || { echo "run it as root (USER@SERVER as root)" >&2; exit 1; }
    [ -x "$BASE/current/bin/$APP" ] || { echo "no release in $BASE/current: deploy first" >&2; exit 1; }
    RELEASE_COOKIE=$(sed -n 's/^RELEASE_COOKIE=//p' "$BASE/.env")
    export RELEASE_COOKIE
    cd /
    runuser -u "$APP" -- "$BASE/current/bin/$APP" rpc '#{expr}'
    """
  end

  defp invite_opts(opts) do
    [force: opts[:force] || false]
    |> then(&if(opts[:role], do: Keyword.put(&1, :role, opts[:role]), else: &1))
    |> then(&if(opts[:locale], do: Keyword.put(&1, :locale, opts[:locale]), else: &1))
  end

  defp report({:ok, %{link: link, mail: mail}}) do
    Mix.shell().info("Invited. The link (valid 72 hours; keep it to yourself):\n\n    #{link}\n")

    Mix.shell().info(
      if mail == :on,
        do: "Mail is on: it's on its way to the address too.",
        else: "Mail is off: open the link yourself, or send it."
    )
  end

  defp report({:error, :admin_exists}),
    do: Mix.raise("an account already has the role: --force invites another")

  defp report({:error, reason}), do: Mix.raise("not invited: #{inspect(reason)}")
end
