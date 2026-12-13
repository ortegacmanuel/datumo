# Changelog

## 0.2.1 (2026-12-13)

Model version 3, what an app needs for a self-service erasure screen.
Versions 1 and 2 are unchanged, except the record's scope below.

  * "Personal data held": for one person, each purpose holding their data,
    what asking to be forgotten would do to it (erased within the month,
    or kept until a date, on the app's ground) and where it stands.
  * "Record erasure request": staff record a request that came by email,
    letter or call on the day it was received, so the month runs from
    then (Art. 12(3)). Never in the future.
  * Hook `notify_subject/1`: called before a purpose's values are erased,
    while the app can still reach the person; the values wait until `:ok`.
  * "Erasure record" (every version) and "Personal data held" read `nil`
    for anyone the app's `may_request?/2` doesn't let ask for the person,
    so the views can be served to people for their own.

Needs Datumo 0.7.47 (per-version hooks came in 0.7.44; built and tested on
0.7.47). To move: raise `version: 3`, write `notify_subject/1`, and give
the new slices `access:`.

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
