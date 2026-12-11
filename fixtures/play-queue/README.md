# Play queue cases

Each case runs steps against a queue and checks the state after every step.

- `input.source` is `list` or `tune`. A tune source has no shuffle and keeps repeat off.
- `input.items` are the item keys in the source's order.
- `input.repeat` is the starting repeat mode: `off`, `list`, or `one`.
- `input.steps` run in order. `op` is one of:
  - `start`: begin playing. `at` names the first item and defaults to the first in order.
  - `next`: the user goes to the next item.
  - `ended`: the item ended by itself.
  - `previous`: the user goes back. `elapsedMs` is how long the current item has played.
  - `jump`: go to the item named in `to`.
  - `follow`: the source changed. `items` is its new order.
  - `cycleRepeat`: the user changes repeat: off, list, one, off.
  - `endedByEmbed`: an embedded player ended. The queue does not move.
- `expected.after` has one state per step, with `current` (an item key), `position` (counting from 1), `count`, and `ended`. `restart` is `true` only where previous restarts the current item.

The cases pin these rules:

- Previous restarts the current item when `elapsedMs` is above 3000, and when the current item is first. Otherwise it goes back one. It never wraps.
- With repeat off, the last item ending, or next at it, gives `ended: true` and keeps it as current.
- With repeat list, the last item wraps to the first.
- With repeat one, an item that ends by itself plays again. A manual next still moves on.
- After `follow`, the current item keeps its key. A removed current item keeps playing, in its old place and still counted, until it moves on. Next then goes to the first key after the removed current item in the old order that still exists.

Shuffle cases stay in each client's tests, which use different random sources.
