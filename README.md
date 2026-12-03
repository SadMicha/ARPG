# Shardfall

A colorful low-poly co-op ARPG for Roblox. The design lives in [`docs/concept/GDD.md`](docs/concept/GDD.md) and the code contract in [`docs/tech/ARCHITECTURE.md`](docs/tech/ARCHITECTURE.md).

## 1. One-time setup (your computer)

1. Install **Roblox Studio** and sign in.
2. Install **Aftman** (the toolchain manager): https://github.com/LPGhatguy/aftman/releases. Run `aftman self-install` once.
3. Clone the repo and install the pinned tools (Rojo, Selene, StyLua from `aftman.toml`):
   ```sh
   git clone https://github.com/SadMicha/ARPG.git
   cd ARPG
   aftman install
   ```
4. Install the **Rojo Studio plugin** with the same version as the CLI:
   ```sh
   rojo plugin install
   ```
   You can also get "Rojo" from the Creator Store plugins.
5. Optional, for editor support: VS Code with the **Rojo**, **Luau Language Server** (luau-lsp), **Selene** and **StyLua** extensions.

## 2. Play it in Studio (Dev place: the whole game in one place)

`default.project.json` is the **Dev** place. The prologue, the hub and the Glimmerwood runs are all in one place, and travel moves your character instead of teleporting. Use this place for day-to-day work.

**Option A: live sync (recommended while developing)**
1. Run `rojo serve` in the repo folder.
2. In Studio, open a new **Baseplate** and delete the Baseplate part and the SpawnLocation.
3. Open the **Rojo** plugin and click **Connect**. Code changes now sync into Studio as you save.

**Option B: build a place file**
1. Run `rojo build default.project.json -o Shardfall.rbxlx`.
2. Open `Shardfall.rbxlx` in Studio.

**Then:**
- **Saves:** go to **Game Settings → Security** and turn on **Enable Studio Access to API Services**. This needs a published place, see section 3. Without it, the game uses in-memory saves that are lost when the test stops.
- **Test:** press **Play** for one player, or use **Test → Clients and Servers** with 2–4 players to test parties.

## 3. Publish the real game (3 places)

The live game has three places in one experience. Each place has its own project file:

| Place | Project file | Max players |
|---|---|---|
| Prologue (start place) | `prologue.project.json` | **1** |
| Hub (Lumen Square) | `hub.project.json` | 24 |
| Run (private server per party) | `run.project.json` | 4 |

1. **Create the experience:** in Studio, open a build of `prologue.project.json` and use **File → Publish to Roblox** to create a new experience. This becomes the start place.
2. **Add the other places:** in the Creator Dashboard (create.roblox.com), open the experience, go to **Places**, and add two places, Hub and Run. Copy all three **place IDs**.
3. **Enter the IDs:** put them in `src/shared/Config/Places.luau` under `PlaceIds = { Prologue = ..., Hub = ..., Run = ... }`. While an ID is still `0`, travel to that place falls back to moving the character in place.
4. **Publish each place:** build each one (`rojo build hub.project.json -o hub.rbxlx`, and the same for the others), open it in Studio and publish it to its place. Alternatively, use `rojo upload` with a Roblox API key.
5. **Experience settings:**
   - Set **Max Players** per place as in the table. The Prologue must be **1**; the code only warns about it.
   - Under Security, turn on **API Services** (DataStores, MemoryStore).
   - Turn on **Allow Third Party Teleports** only if you add other experiences later. It is not needed for the three places of one experience.

## 4. Checks before every push

One command runs everything CI runs (`.github/workflows/ci.yml`): StyLua, Selene, `rojo build` of all four places,
the Logic/Config tests (Lune locally, the official Luau CLI in CI), the no-debug-remotes check and the luau-lsp strict
type check.

```sh
bash scripts/check.sh          # check
bash scripts/check.sh --fix    # format with StyLua first, then check
```

On Windows run it from Git Bash. Line endings are LF everywhere (`.gitattributes`); StyLua fails on CRLF files.

## 5. Project layout

```
src/server   -> ServerScriptService.Server       (services, one bootstrap)
src/client   -> StarterPlayerScripts.Client      (controllers, UI)
src/shared   -> ReplicatedStorage.Shared         (Config, Logic, Net, Types, Util)
tests/       -> Logic/Config specs (plain Luau)
docs/        -> concept (game design) and tech (architecture)
.claude/workflows/ -> reusable subagent workflows (game-concept, build-milestone)
```

All tuning numbers live in `src/shared/Config`. Change numbers there, not in the services.

## 6. Publish from the command line

`scripts/publish.sh` builds a place and uploads it with Roblox's Open Cloud Place Publishing API. The place must already exist, and the API key needs the **universe-places** API with **Write** access for the experience.

```sh
export ROBLOX_API_KEY=...                             # your own machine; cloud sessions use a network secret instead
UNIVERSE_ID=123 PLACE_ID=456 bash scripts/publish.sh  # the one-place Dev build
UNIVERSE_ID=123 PLACE_ID=789 bash scripts/publish.sh hub
```
