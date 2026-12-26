# Recording place cases

Each case groups recordings into the places they were made at. The stats page and the recordings map both use the result.

- `input.recordings` are live recordings. A caller leaves out deleted ones first.
- `input.places` are the saved locations, deleted ones included.
- `expected.places` are the places in order: most recordings first, then by name with no name last, then by key.
- `recordingIds` keeps the order of `input.recordings`.
- `address` is the saved location's address, and null for every other place.

Compare coordinates to 1e-6.
