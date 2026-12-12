defmodule Datumo.Erasure.Events.ErasureRequested do
  @moduledoc "A person asked to be forgotten for a purpose; it's due on `due_on`."
  @derive {Datumo.Event,
           type: "datumo.erasure.ErasureRequested",
           tags: ["datumo.erasure.subject": [:subject_id]]}
  defstruct [:subject_id, :purpose, :received_on, :due_on]
end

defmodule Datumo.Erasure.Events.ErasureDeferred do
  @moduledoc """
  A request for a purpose whose data must be kept: erased on `until`, the
  `ground` given to the person (GDPR Art. 17(3)(b)).
  """
  @derive {Datumo.Event,
           type: "datumo.erasure.ErasureDeferred", tags: ["datumo.erasure.subject": [:subject_id]]}
  defstruct [:subject_id, :purpose, :received_on, :until, :ground]
end

defmodule Datumo.Erasure.Events.ErasureExtended do
  @moduledoc "The deadline of a person's pending requests, moved (Art. 12(3))."
  @derive {Datumo.Event,
           type: "datumo.erasure.ErasureExtended", tags: ["datumo.erasure.subject": [:subject_id]]}
  defstruct [:subject_id, :due_on, :reason]
end

defmodule Datumo.Erasure.Events.ErasureRefused do
  @moduledoc "A pending request refused, with its `ground` (Art. 17(3))."
  @derive {Datumo.Event,
           type: "datumo.erasure.ErasureRefused", tags: ["datumo.erasure.subject": [:subject_id]]}
  defstruct [:subject_id, :purpose, :refused_on, :ground]
end

defmodule Datumo.Erasure.Events.ErasureCompleted do
  @moduledoc "The person's values for the purpose were erased."
  @derive {Datumo.Event,
           type: "datumo.erasure.ErasureCompleted",
           tags: ["datumo.erasure.subject": [:subject_id]]}
  defstruct [:subject_id, :purpose, :completed_on]
end

defmodule Datumo.Erasure.Events.ErasureRestricted do
  @moduledoc """
  A deferred purpose's values restricted (Art. 18): until they're erased,
  only the app's read models that declare the purpose read them.
  """
  @derive {Datumo.Event,
           type: "datumo.erasure.ErasureRestricted",
           tags: ["datumo.erasure.subject": [:subject_id]]}
  defstruct [:subject_id, :purpose, :restricted_on]
end
