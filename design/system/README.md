# Labrador

A loyal remote for your homelab. One app on Android, iOS, Windows, macOS and Linux that joins your tailnet by itself and lets you run every self-hosted service you own.

## Who it is for

People who run a server at home: an arr stack, a media server, a router, Proxmox or Unraid, Home Assistant. They are technical, impatient on a phone, and want to fix things from the couch or a train without opening twelve web UIs.

## Content fundamentals

- **Plain verbs, short labels.** "Restart", "Search", "Grab", "Pause all". Never "Execute action".
- **Name things the way the service names them.** Sonarr calls it a *series*, Radarr a *movie*, qBittorrent a *torrent*. Labrador doesn't rename them.
- **Numbers carry units and age.** "42.1 MB/s", "3 min ago", "87% of 12 TB". Data older than a minute shows its age.
- **Errors say what to do.** "Sonarr didn't answer at sonarr.tail1234.ts.net:8989. Check it's running, or edit the address." Not "Request failed".
- **The dog is a voice, not a mascot.** A light touch in empty states ("Nothing to fetch yet") and the onboarding. Never in errors, never cute icons.

## Visual foundations

- **Dark first.** Most use is at night or in a rack closet. The `dark` theme is the primary, `light` is a full peer.
- **Gold for action, blue for the network.** `brand` (Lab gold) marks the one primary action on a screen and the current tab. `tailnet` blue is reserved for anything about the private network: the Connected chip, peer lists, MagicDNS names. Don't swap them.
- **Status is never colour alone.** `ok`, `warn` and `down` always come with an icon or a word (they differ in lightness as well as hue).
- **Borders, not shadows.** Cards are `surface` with a 1px `line` border and `radius-md`. Elevation is a step to `surface-raised`, not a drop shadow.
- **Density by platform.** Phone: one column, `space-4` margins, 44px minimum touch targets, bottom tab bar on a `radius-lg` sheet. Desktop: sidebar plus a fluid grid of tiles at `space-3` gaps, `space-6` content padding.
- **Numbers in mono.** IPs, ports, speeds, sizes and uptimes use the `mono` / `metric` styles so columns line up.

## Typography

- `display` / `title` / `heading`: Bricolage Grotesque. A grotesque with a bit of bark, for screen titles and the wordmark.
- `body` / `label` / `caption`: Inter, for everything you read.
- `mono` / `metric`: JetBrains Mono, for anything a machine produced.

All three are Google Fonts; the app bundles them so it works offline.

## Iconography

Outline icons at 1.5px stroke on a 24px grid, round caps (Lucide is the reference set, MIT). Each integration also shows its own service logo in its tile header, at 24px, on a `surface-raised` square with `radius-sm`; logos come from the open dashboard-icons set and are never recoloured.

## Components

- **ServiceTile**: the unit of the dashboard. Logo, name, status pill, one or two live numbers, one quick action.
- **StatusPill**: `ok` / `warn` / `down` / `unknown`, icon + word, `radius-pill`.
- **Button**: primary (brand fill, on-brand text), secondary (surface-raised), danger (down text on surface, confirmation required).
- **TailnetChip**: blue pill with the tunnel state and peer count, top of every screen.

## Logo

No final mark yet. Until there is one, the wordmark is "Labrador" in Bricolage Grotesque 700 in `ink`, with a gold dot (`brand`) as the tittle-free accent after it: **Labrador•**.
