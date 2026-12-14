# Links need a secret; a test one (the development fallback warns).
System.put_env("DATUMO_AUTH_TOKEN_SECRET", String.duplicate("t", 32))
ExUnit.start()
