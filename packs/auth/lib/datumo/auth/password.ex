defmodule Datumo.Auth.Password do
  @moduledoc """
  Passwords: Argon2id (`argon2_elixir`, its defaults above OWASP's minimum),
  and the rule a new one must meet.

  A bcrypt hash (`$2…`, an account imported from an app that used it) still
  verifies when `bcrypt_elixir` is a dependency of the app, and answers
  `{:ok, :rehash}`: sign-in then records the Argon2id hash
  (`PasswordRehashed`).

  **The rule** (NIST SP 800-63B rev. 4): length, no composition. At least
  `min_password` characters (15: the password is the only factor), at most
  `max_password` (64) and 256 bytes; the app's `weak_password?/2` hook says
  which are too common for it (its lists, its own words).
  """

  @max_bytes 256

  @doc "The Argon2id hash of `password`."
  def hash(password) when is_binary(password), do: Argon2.hash_pwd_salt(password)

  @doc """
  Whether `password` is the one of `hash`: `{:ok, :current}`, `{:ok,
  :rehash}` (right, but not Argon2id) or `:error`. A missing hash (an
  account erased, or none) costs what a real comparison does: the time
  doesn't tell which accounts exist.
  """
  def verify(password, "$argon2" <> _ = hash) when is_binary(password) do
    if Argon2.verify_pass(password, hash), do: {:ok, :current}, else: :error
  rescue
    # A hash Argon2 can't read (damaged) matches no password.
    ArgumentError -> :error
  end

  def verify(password, "$2" <> _ = hash) when is_binary(password) do
    if Code.ensure_loaded?(Bcrypt) and apply(Bcrypt, :verify_pass, [password, hash]),
      do: {:ok, :rehash},
      else: :error
  end

  def verify(_password, _hash) do
    no_account()
    :error
  end

  @doc "The work of a comparison, for an email without an account."
  def no_account, do: Argon2.no_user_verify()

  @doc """
  `:ok`, or the error a new password gets: `:password_too_short`,
  `:password_too_long` or `:password_too_common`. `context` is the account's
  own text (its email), passed to the app's `weak_password?/2`.
  """
  def check(password, %{min_password: min, max_password: max}, weak?)
      when is_binary(password) and is_function(weak?, 1) do
    cond do
      String.length(password) < min ->
        {:error, :password_too_short}

      String.length(password) > max or byte_size(password) > @max_bytes ->
        {:error, :password_too_long}

      weak?.(password) ->
        {:error, :password_too_common}

      true ->
        :ok
    end
  end

  def check(_password, _rules, _weak?), do: {:error, :password_too_short}

  @doc "Whether `hash` is one this pack can verify (an import's)."
  def known?("$argon2id$" <> _), do: true
  def known?("$2" <> _), do: true
  def known?(_), do: false
end
