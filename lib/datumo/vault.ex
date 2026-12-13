defmodule Datumo.Vault do
  @moduledoc """
  Where personal values live, outside the events (since 0.7.40).
  `Datumo.Store.Personal` writes a declared personal field's value here and
  puts `%{"$personal" => ref}` in the event instead; erasing the subject
  deletes the value, and the event reads as the field's `forgotten:` value.

  A vault is `{adapter, ref}`, started by `Datumo.Store.Personal` from
  `{adapter, opts}`. Adapters: `Datumo.Vault.Memory` (tests) and
  `Datumo.Vault.Files` (a directory beside the event store).

  ## The contract

  Nothing here sees a subject id or a value in the clear except the values
  themselves: subjects are keyed hashes (`subject_key`), and a unique claim
  is filed under a keyed hash of its value (`digest`). A ref is
  `"<subject_key>.<purpose>.<random>"`, so an adapter files a value by its
  subject and purpose without an index.

    * `put/2` writes entries `%{ref:, value:}` as **pending**; `commit/2`
      marks them committed once the event that holds the refs is in the
      store. A value goes in and comes back as JSON gives it back.
    * `fetch/2` returns `%{ref => value}`, pending or committed: only an
      event in the store asks for a ref, and a subscriber may hear of it
      before the commit. An erased or unknown ref is absent.
    * `erase/3` deletes the subject's entries for a purpose (or `:all`) and
      releases its claims for that purpose. Idempotent.
    * `claim/5` files `subject` as the holder of `digest` in the namespace
      `ns` (`"usuario_id.correo"`), with the `ref` of the value: `{:ok,
      :new}`, `{:ok, :held}` when the subject already holds it, or
      `{:error, :taken}`. Atomic: two subjects never both get `:new`.
    * `release/3` drops a claim. `lookup/3`: `{:ok, subject}` or `:error`.
    * `sweep/2` deletes pending entries older than `older_than` ms and the
      claims whose value is gone: a crash between put and commit.
  """

  @type t :: {module(), term()}
  @type ref :: String.t()

  @callback start_link(opts :: keyword()) :: {:ok, pid()} | {:error, term()}
  @callback put(term(), [%{ref: ref(), value: term()}]) :: :ok
  @callback commit(term(), [ref()]) :: :ok
  @callback fetch(term(), [ref()]) :: %{ref() => term()}
  @callback erase(term(), subject_key :: String.t(), purpose :: String.t() | :all) :: :ok
  @callback claim(term(), ns :: String.t(), digest :: String.t(), subject :: String.t(), ref()) ::
              {:ok, :new | :held} | {:error, :taken}
  @callback release(term(), ns :: String.t(), digest :: String.t()) :: :ok
  @callback lookup(term(), ns :: String.t(), digest :: String.t()) :: {:ok, String.t()} | :error
  @callback sweep(term(), older_than :: non_neg_integer()) :: :ok
  @doc "Marks the subject's values for `purpose` restricted, until they're erased."
  @callback restrict(term(), subject_key :: String.t(), purpose :: String.t()) :: :ok
  @doc "Every restriction, as `{subject_key, purpose}`."
  @callback restrictions(term()) :: [{String.t(), String.t()}]

  # Every change goes through the fence (`Datumo.Store.Fence`): a backup
  # copies the vault with nothing changing it.
  def put({a, r}, entries),
    do: fenced(fn -> a.put(r, Enum.each(entries, &split_ref(&1.ref)) && entries) end)

  def commit({a, r}, refs), do: fenced(fn -> a.commit(r, check(refs)) end)
  def fetch({_a, _r}, []), do: %{}
  def fetch({a, r}, refs), do: a.fetch(r, check(refs))
  def erase({a, r}, subject_key, purpose), do: fenced(fn -> a.erase(r, subject_key, purpose) end)

  def claim({a, r}, ns, digest, subject, ref),
    do: fenced(fn -> a.claim(r, ns, digest, subject, hd(check([ref]))) end)

  def release({a, r}, ns, digest), do: fenced(fn -> a.release(r, ns, digest) end)
  def lookup({a, r}, ns, digest), do: a.lookup(r, ns, digest)
  def sweep({a, r}, older_than), do: fenced(fn -> a.sweep(r, older_than) end)

  def restrict({a, r}, subject_key, purpose),
    do: fenced(fn -> a.restrict(r, subject_key, purpose) end)

  def restrictions({a, r}), do: a.restrictions(r)

  defp fenced(fun), do: Datumo.Store.Fence.within(fun)

  @doc false
  def split_ref(ref) do
    case String.split(ref, ".", parts: 3) do
      [subject_key, purpose, random] when subject_key != "" and purpose != "" and random != "" ->
        if Enum.all?([subject_key, purpose, random], &(&1 =~ ~r/\A[A-Za-z0-9_\-]+\z/)),
          do: {subject_key, purpose},
          else: raise(ArgumentError, "not a vault ref: #{inspect(ref)}")

      _ ->
        raise ArgumentError, "not a vault ref: #{inspect(ref)}"
    end
  end

  defp check(refs), do: Enum.each(refs, &split_ref/1) && refs

  @doc false
  def json(value), do: value |> Jason.encode!() |> Jason.decode!()
end
