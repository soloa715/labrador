# Community apps

Apps that people described in a JSON file, for everyone. Labrador lists them under Settings > Integrations > Browse community apps and downloads a file when someone adds it.

To add one:

1. Write `integrations/<id>.json` in the format of [docs/integrations.md](../docs/integrations.md), plus a one-line `"description"`.
2. Run `UPDATE_COMMUNITY_INDEX=1 flutter test test/community` in `app/` to refresh `index.json` (CI fails if it's out of date).
3. Open a pull request. Say which version of the app you tested against.

Files only describe HTTP calls to the service someone points them at; they can't run code. Popular, well-tested files may move into the app itself (`app/assets/integrations/`).
