# `mix test --include integration` makes whole apps, fetches their
# dependencies and runs their tests (minutes; needs the network).
ExUnit.start(exclude: [:integration])
