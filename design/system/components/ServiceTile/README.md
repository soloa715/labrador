# ServiceTile

The dashboard's unit: one self-hosted service with its live state and one quick action.

## Anatomy
- Header row: 24px service logo on a `surface-raised` square (`radius-sm`), service name (`label`, ink), StatusPill on the right.
- Body: one or two live numbers in `metric` mono with a `caption` label in `ink-muted` under each.
- Footer: one quick action as a small secondary button (e.g. "Search", "Pause all", "Restart").

## Rules
- `surface` fill, 1px `line` border, `radius-md`, `space-4` padding. Hover/press: `surface-raised`.
- Tapping the tile opens the service's native screen; long-press (or right-click) offers "Open web UI", "Edit", "Hide".
- When the service is unreachable the numbers are replaced by the last-seen age and the pill shows Down.
- The consumer provides the logo, the numbers and the action.
