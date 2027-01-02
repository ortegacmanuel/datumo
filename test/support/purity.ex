# What `Datumo.Purity` must catch: one decider each, with the reason.
defmodule Datumo.PurityCases do
  defmodule Helper do
    @compile {:no_warn_undefined, Timex.Slug}
    def today, do: Date.utc_today()
    def next(x), do: x + 1
    def slug(text), do: Timex.Slug.of(text)
    def even?(0), do: true
    def even?(n), do: odd?(n - 1)
    def odd?(0), do: false
    def odd?(n), do: even?(n - 1)
  end

  @impure [
    Clock: {:clock, quote(do: DateTime.utc_now())},
    ViaHelper: {:clock, quote(do: Datumo.PurityCases.Helper.today())},
    Captured: {:clock, quote(do: Enum.map([1], fn _ -> (&Date.utc_today/0).() end))},
    Imported:
      {:clock,
       quote do
         import Date, only: [utc_today: 0]
         utc_today()
       end},
    Monotonic: {:clock, quote(do: System.monotonic_time())},
    Uuid: {:random, quote(do: Ecto.UUID.generate())},
    EnumRandom: {:random, quote(do: Enum.random([1, 2]))},
    Ref: {:random, quote(do: make_ref())},
    Applied: {:dynamic, quote(do: apply(Date, :utc_today, []))},
    Chosen: {:dynamic, quote(do: Map.get(var!(state), :clock).now())},
    Env: {:config, quote(do: Application.get_env(:datumo, :x))},
    Dictionary: {:process, quote(do: Process.get(:x))},
    Table: {:process, quote(do: :ets.lookup(:x, 1))},
    Sent: {:process, quote(do: send(var!(state).pid, :x))},
    Received:
      {:process,
       quote do
         receive do
           x -> x
         after
           0 -> nil
         end
       end},
    Logged:
      {:output,
       quote do
         require Logger
         Logger.info("x")
       end},
    FileRead: {:files, quote(do: File.read!("x"))},
    Http: {:network, quote(do: Req.get!("http://x"))},
    Store: {:store, quote(do: Datumo.Store.read(:db, []))},
    Capability: {:capability, quote(do: Datumo.TestCap.status(%{}))},
    Library: {:unknown, quote(do: Timex.now())},
    Gone: {:unknown, quote(do: Datumo.PurityCases.Missing.fun())},
    RecordedAt: {:recorded_time, quote(do: var!(state)["event_metadata"]["recorded_at"])}
  ]

  @pure [
    PlainHelper: quote(do: Datumo.PurityCases.Helper.next(1)),
    Recursive: quote(do: Datumo.PurityCases.Helper.even?(4)),
    Hash: quote(do: Base.encode16(:crypto.hash(:sha256, "a"))),
    Days: quote(do: Date.add(~D[2026-01-01], 1)),
    Raises: quote(do: if(var!(state) == 1, do: raise("no #{inspect(var!(state))}"), else: 1)),
    Fields: quote(do: "#{var!(state).a} #{map_size(var!(state))} #{String.upcase("a")}"),
    Json: quote(do: Jason.encode!(%{a: IO.iodata_to_binary(["a"])}))
  ]

  for {name, body} <- Enum.map(@impure, fn {n, {_, b}} -> {n, b} end) ++ @pure do
    defmodule Module.concat(__MODULE__, name) do
      @compile {:no_warn_undefined, [Timex, Req, Datumo.PurityCases.Missing]}
      def query(_cmd), do: :none
      def execute(_cmd, state), do: {:ok, [{state, unquote(body)}]}
    end
  end

  def impure,
    do: unquote(for {n, {r, _}} <- @impure, do: {Module.concat(__MODULE__, n), r})

  def pure, do: unquote(for {n, _} <- @pure, do: Module.concat(__MODULE__, n))
end

# An app whose view reads the clock while projecting, whose other view has it
# filled, and whose decider calls a library Datumo doesn't know.
defmodule Datumo.PurityApp do
  defmodule Lend do
    use Datumo.Command

    embedded_schema do
      field(:book_id, :string)
    end
  end

  defmodule Decider do
    use Datumo.StateChange
    def query(_cmd), do: Datumo.Query.types(["BookLent"])
    def initial_state, do: nil
    def apply_event(state, _event), do: state
    def execute(cmd, _state), do: {:error, Datumo.PurityCases.Helper.slug(cmd.book_id)}
  end

  defmodule Overdue do
    @behaviour Datumo.StateView
    def query(_args), do: Datumo.Query.types(["BookLent"])
    def initial_state, do: []
    def apply_event(loans, %{"event_data" => d}), do: loans ++ [d]
    def project(loans, args), do: {args[:today] || Datumo.PurityCases.Helper.today(), loans}
  end

  defmodule DueToday do
    @behaviour Datumo.StateView
    def query(_args), do: Datumo.Query.types(["BookLent"])
    def initial_state, do: []
    def apply_event(loans, %{"event_data" => d}), do: loans ++ [d["book_id"]]
    def project(loans, args), do: Map.put(args, :books, loans)
    def generated(_actor), do: %{today: Date.utc_today()}
  end

  defmodule Model do
    use Datumo.Model, name: "Purity", store: {Process, :get, [:purity_store]}

    chapter "Lending" do
      state_change "Lend" do
        command Lend
        decider Decider
        produces Datumo.Lending.BookLent
      end

      state_view "Overdue" do
        read_model Overdue
        reads [Datumo.Lending.BookLent]
        access :public
      end

      state_view "Due today" do
        read_model DueToday,
          args: [shelf: :string, today: :date],
          returns: :one,
          fields: [today: :date, books: {:array, :string}]

        reads [Datumo.Lending.BookLent]
        access :public
      end
    end
  end
end
