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

  A closed list or a format the field's description states goes in an
  override that keeps the default:

      def changeset(params, generated) do
        super(params, generated) |> validate_inclusion(:unit, ~w(kg t))
      end
  """

  import Ecto.Changeset

  defmacro __using__(opts) do
    optional = Keyword.get(opts, :optional, [])
    generated = Keyword.get(opts, :generated, [])

    quote do
      use Ecto.Schema
      import Ecto.Changeset

      @primary_key false

      def new(params, generated \\ %{}),
        do: params |> changeset(generated) |> apply_action(:new)

      def changeset(params, generated \\ %{}),
        do: Datumo.Command.changeset(struct(__MODULE__), params, generated, unquote(optional))

      @doc false
      def __datumo_generated__, do: unquote(generated)

      @doc false
      def __datumo_optional__, do: unquote(optional)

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
end
