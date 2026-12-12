# Events with personal fields, for Datumo.ModelPersonalTest. Here, not in
# the test, so the protocols consolidate with them.
defmodule Datumo.Personal.Test.UserRegistered do
  @moduledoc false
  @derive {Datumo.Event, type: "UserRegistered", tags: [:user_id], personal: [:name, :email]}
  defstruct [:user_id, :name, :email, :born_on]
end

defmodule Datumo.Personal.Test.NoDerive do
  @moduledoc false
  @derive {Datumo.Event, type: "NoDerive", tags: [:user_id]}
  defstruct [:user_id, :email]
end
