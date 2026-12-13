defmodule Datumo.Ledger do
  @moduledoc """
  The record of erasures done, kept outside the backups (since 0.7.42).

  An event log or a vault restored from a backup can't know of the erasures
  done after that backup. The ledger can: `Datumo.Store.Personal.erase/3`
  writes an entry here before it forgets anything, and when the layer
  starts it erases every entry again, before `Datumo.App` starts anything
  else. A restore can't bring a forgotten person back.

      personal: [
        vault: {Datumo.Vault.Files, path: "/opt/library/data/vault"},
        ledger: {Datumo.Ledger.Files, path: "/opt/library/ledger/erasures.jsonl"},
        secret: {:env, "LIBRARY_VAULT_SECRET"}
      ]

  Keep it on a disk the backups of the store and the vault don't cover, and
  never restore it from an older copy. An entry holds no personal data: the
  keyed hash of the subject (the vault's), the purpose, and when. It only
  grows.

  An adapter implements this behaviour; `Datumo.Ledger.Files` and
  `Datumo.Ledger.Memory` come with Datumo, and `Datumo.Ledger.Mirror`
  keeps a copy off the machine (S3-compatible storage), so losing the
  machine doesn't lose the erasures.
  """

  @type entry :: %{String.t() => String.t()}

  @callback start_link(opts :: keyword()) :: {:ok, pid()} | {:error, term()}
  @doc "Writes `entry`, durably, before it returns."
  @callback append(term(), entry()) :: :ok
  @callback entries(term()) :: [entry()]

  def append({a, r}, entry), do: a.append(r, entry)
  def entries({a, r}), do: a.entries(r)
end
