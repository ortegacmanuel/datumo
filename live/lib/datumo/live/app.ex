defmodule Datumo.Live.App do
  @moduledoc false
  # Where things are in the app the tasks run in.

  def info do
    rules = Mix.Tasks.Datumo.Validate.config()
    model = rules.model || Mix.raise("no model: set `model:` in the app's `Datumo.Rules` config")
    Code.ensure_loaded!(model)
    app = to_string(rules.app)
    web = Macro.camelize(app) <> "Web"

    %{
      app: app,
      model: model,
      web: web,
      web_dir: "lib/#{app}_web",
      router: "lib/#{app}_web/router.ex"
    }
  end

  @doc "A page's module for a slice title: \"Enroll student\" → Web.Pages.EnrollStudent."
  def page_module(web, title) do
    parts =
      title
      |> String.split("/")
      |> Enum.map(fn part ->
        part |> Datumo.Live.slug() |> String.replace("-", "_") |> Macro.camelize()
      end)

    Enum.join([web, "Pages" | parts], ".")
  end

  @doc "A page's file."
  def page_file(info, title) do
    parts =
      title
      |> String.split("/")
      |> Enum.map(&(&1 |> Datumo.Live.slug() |> String.replace("-", "_")))

    Path.join([info.web_dir, "pages" | parts]) <> ".ex"
  end

  @doc "Writes `path` unless it exists. Says what it did."
  def write_new(path, content) do
    if File.exists?(path) do
      Mix.shell().info([:yellow, "* exists ", :reset, path, " (kept: it's yours)"])
      :kept
    else
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, content)
      Mix.shell().info([:green, "* creating ", :reset, path])
      :created
    end
  end

  @doc "Rewrites `path` with `fun` when it changes it."
  def update(path, fun) do
    content = File.read!(path)

    case fun.(content) do
      ^content ->
        :same

      new ->
        File.write!(path, new)
        Mix.shell().info([:green, "* updating ", :reset, path])
        :updated
    end
  end
end
