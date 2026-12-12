# Changelog

## 0.2.0 (2026-12-12)

Model version 2, for Datumo 0.7.43: each deferral is restricted until it's
erased ("Restrictions to apply", "Restrict", `ErasureRestricted`); the
record shows it. Version 1 is unchanged. To move: raise `version: 2`, and
declare `reads_purposes:` on the app's read models that must still read a
deferred purpose's data.

## 0.1.0 (2026-12-12)

The first release, model version 1, for Datumo 0.7.42: Request erasure,
Extend erasure deadline, Refuse erasure, Erasures to do, Erase, Erasure
record. Hooks `may_request?/2` and `notify_recipients/1`; setting
`subject:`.
