# Pin group cases

Each case joins places near each other into groups at one zoom level of the map.

- `input.places` are the places, each with a `key`, a point, and the `count` of its recordings.
- `input.level` is the zoom level. The world is `256 * 2^level` points wide.
- `expected.groups` are the groups in order. `members` holds place keys, and `offset` is in points, with `y` down.
- `expected.split_level`, where present, is the lowest level that shows all the places as more than one group.

Compare numbers to 1e-6.
