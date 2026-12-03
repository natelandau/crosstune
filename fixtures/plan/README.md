# Premium judgment cases

Each case judges one stored entitlements row against the device clock and checks the plan and the next instant it changes.

- `input.row` is the entitlements row as pull returns it, with the wire field names from `api/openapi.json`, or `null` when no row is stored yet. The trial and notice columns are always `null`.
- `input.now` is the device clock.
- `expected.plan` holds `kind` (`unknown`, `premium`, or `free`), `source` (the live grant's source), `premium_ends_at` (the reported expiry, before any leeway), `quota_bytes`, `recording_limit`, `auto_renews`, `paid_sources`, and `had_premium`.
- `expected.next_change` is the next instant the plan changes, or `null` when none is ahead.

Timestamps compare by instant.

The cases pin these rules:

- No row gives an unknown plan, which gates nothing.
- A grant counts until its expiry, plus seven days when it renews on its own. A grant with no expiry never lapses.
- A row that names the `trial` source is Premium until its expiry, like any other grant.
- A free plan keeps the expiry it lost. Its `had_premium` is `true` when the row names any grant source, a comp or a `trial` included. A row that names none, a Premium plan, and an unknown plan give `false`.
- A free plan takes `quota_bytes` from the row's `free_quota_bytes` and `recording_limit` from its `free_recording_limit`. A row without the two fields gives `100000000` and `5`.
- A Premium plan, a comp included, has a `recording_limit` of `null`. An unknown plan has a `quota_bytes` and a `recording_limit` of `null`.
- `paid_sources` lists every store whose grant still counts, `apple` before `stripe`, and includes the reported grant's store when it is a paid source. A comp is not a store. A row without `paid_grants` lists only the reported grant's store.
- The next change is the earliest future grant end.
