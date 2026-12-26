defmodule Datumo.Command do
  @moduledoc """
  A command is an `embedded_schema` with the board's fields. `use Datumo.Command`
  gives it `new/2` and `changeset/2`: every field is required unless it's named
  in `optional:` (the fields with `optional: true` on the board).

      defmodule MyApp.Slices.RegisterPlot.RegisterPlot do
        use Datumo.Command, optional: [:note]

        embedded_schema do
          field :plot_id, :string
          field :name, :string
          field :note, :string
        end
      end

  `new(params, generated)` returns `{:ok, cmd}` or `{:error, changeset}`.
  `generated` carries what `context.ex` creates (ids, instants). A missing field
  is an error *key* — `{field, {"can't be blank", [validation: :required]}}` —
  and the screen turns it into words (`translate_error/1`, Gettext).

  The fields the server fills — ids, instants, and whatever comes from who is
  calling (`generated: true` on the board) — are declared `generated:`, and
  the command says how to fill them for an actor:

      use Datumo.Command, generated: [:loan_id, :member_id, :lent_at]

      def generated(member),
        do: %{loan_id: Ecto.UUID.generate(), member_id: member.member_id,
              lent_at: DateTime.utc_now() |> DateTime.to_iso8601()}

  Through the model's entry point (`Datumo.Entry`) those fields are never
  read from the caller's params, and a transport leaves them out of the
  schema it publishes. `new/2` itself still takes them in `generated`, as
  before.

  `one_of: [unit: ["kg", "t"]]` (since 0.7.95) is a closed list: any other
  value is refused, and a transport publishes the list. `input: Module`
  passes the changeset through its `validate/1` last (a derived command's
  `validates_input`, `Datumo.Model`).

  A command the model derives (since 0.7.95) is written this way too, from
  its line; `mix datumo.inspect` prints it.

  A format the field's description states goes in an override that keeps
  the default:

      def changeset(params, generated) do
        super(params, generated) |> validate_inclusion(:unit, ~w(kg t))
      end
  """

  import Ecto.Changeset

  defmacro __using__(opts) do
    optional = Keyword.get(opts, :optional, [])
    generated = Keyword.get(opts, :generated, [])
    one_of = Keyword.get(opts, :one_of, [])
    input = Keyword.get(opts, :input)

    quote do
      use Ecto.Schema
      import Ecto.Changeset

      @primary_key false

      def new(params, generated \\ %{}),
        do: params |> changeset(generated) |> apply_action(:new)

      def changeset(params, generated \\ %{}),
        do:
          struct(__MODULE__)
          |> Datumo.Command.changeset(params, generated, unquote(optional))
          |> Datumo.Command.one_of(unquote(one_of))
          |> Datumo.Command.input(unquote(input))

      @doc false
      def __datumo_generated__, do: unquote(generated)

      @doc false
      def __datumo_optional__, do: unquote(optional)

      @doc false
      def __datumo_one_of__, do: unquote(one_of)

      defoverridable changeset: 2
    end
  end

  @doc false
  def changeset(%mod{} = cmd, params, generated, optional) do
    fields = mod.__schema__(:fields)

    cmd
    |> cast(params, fields)
    |> change(generated)
    |> validate_required(fields -- optional)
  end

  @doc false
  def one_of(changeset, lists) do
    Enum.reduce(lists, changeset, fn {field, values}, acc ->
      validate_inclusion(acc, field, values)
    end)
  end

  @doc false
  def input(changeset, nil), do: changeset
  def input(changeset, module), do: module.validate(changeset)

  @doc """
  What a derived command's `generated/1` returns (since 0.7.95): each field
  by its source, as the line's `generated(v, …)` says. `:id` a new UUID,
  `{:now, type}` the time in the field's type, `{:actor, key}` the caller's
  value (left out when the caller has none: the field is then missing),
  `{:leaf, module}` `module.generated(field, actor)`, the app's.
  """
  def generated(actor, sources) do
    Enum.reduce(sources, %{}, fn {field, source}, acc ->
      case value(source, field, actor) do
        {:ok, value} -> Map.put(acc, field, value)
        :none -> acc
      end
    end)
  end

  defp value(:id, _field, _actor), do: {:ok, Ecto.UUID.generate()}
  defp value({:now, type}, _field, _actor), do: {:ok, now(type)}

  defp value({:actor, key}, _field, actor) when is_map(actor) do
    case Map.fetch(actor, key) do
      {:ok, value} when value != nil -> {:ok, value}
      _ -> :none
    end
  end

  defp value({:actor, _key}, _field, _actor), do: :none
  defp value({:leaf, module}, field, actor), do: {:ok, module.generated(field, actor)}

  defp now(:utc_datetime), do: DateTime.utc_now() |> DateTime.truncate(:second)
  defp now(:utc_datetime_usec), do: DateTime.utc_now()
  defp now(:naive_datetime), do: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)
  defp now(:naive_datetime_usec), do: NaiveDateTime.utc_now()
  defp now(:date), do: Date.utc_today()
  defp now(:time), do: Time.utc_now() |> Time.truncate(:second)
  defp now(_string), do: DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()
end
