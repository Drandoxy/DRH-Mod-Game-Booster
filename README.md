# Game Booster

<!-- drh:show -->
Boosts your FPS and stops memory build-up over long gaming sessions. No more restarts because hidden leftovers keep eating up your free RAM.

## What it does

- **Memory cleanup:** similar to Floor Sweep, done differently: it waits until a floor or the town has finished loading and cleans only when enough has piled up, so it never gets in the way of loading or fights. It works on its own, and it gets along well with Floor Sweep: if you use Floor Sweep, Game Booster happily leaves this part to it.
- **Leftover cleanup:** removes hidden leftovers and caches that keep piling up as you play, a nice extra next to Floor Sweep.
- **FPS Booster** (Settings > Mods, on by default): makes skill effects and ultimates much lighter to draw, so big fights stay smooth. In tests the heaviest fights went from about 20-30 FPS to about 100 FPS. Turn it off for the full glow effects.
- **Free old map graphics at** (Settings > Mods, on by default at 1.2 GB RAM): farm for hours without going back to town. The game keeps the graphics of every map you have played for the whole session; memory is kept under the limit you choose (1.0 to 2.0 GB, or Never). Graphics of maps you have not played for a while are freed first, then every map but the one you are on, and leftover memory is cleared. This only happens right after a map loads or on the victory screen or the 5 second exit countdown (while the game waits), never during a fight, so it doesn't cause stutters. Maps you return to simply load again, like the first time. Heroes, effects and menus are never freed, so a very low limit may not always be reachable.
- **Performance log** (Settings > Mods, off by default): one line a minute about how the game ran, handy for comparing or reporting lag. The README on GitHub explains how to read it.
<!-- /drh:show -->

![Without and with Game Booster FPS comparison](docs/fps-comparison.png)

*Without and with Game Booster FPS comparison (Benchmark mod's animation test, same PC).*

## Reading the logs

**Where:** `%LOCALAPPDATA%\Tutez\DRH Launcher\data\data\logs\game\` (paste it into the Explorer address bar). Each game start makes a new file named by its start time (UTC); the newest one is the current game. Older ones are packed as `.log.zst` (open them with 7-Zip). Open the file in any text editor and search for `game_booster`.

**The performance line** (only when Performance log is turned on in Settings > Mods > Game Booster), for example:

`mod game_booster: perf: 60 s, cpu 58% of a core, main loop 12% busy, 115 fps avg, 1% low 25.7 fps, worst 147 ms, 10 hitches >50 ms, 36 small hitches 20-50 ms, 724 MB in use, fps booster on (0 glows off on screen, 3 taken out of animation data), INFINITE_CASTLE 7`

| Part | What it means | Good / bad |
|---|---|---|
| `cpu 58% of a core` | CPU the game used over the minute (100% = one full core; it can go above 100). | Lower is better. Shows the real load even when FPS sits at the screen's cap. |
| `main loop 12% busy` | Share of the time the game's own frame work keeps it busy (the rest is drawing and waiting). | Lower is better; near 100% means the PC can't keep up. |
| `115 fps avg` | Average frames per second. | Higher is better; it can't go above your FPS cap. |
| `1% low 25.7 fps` | FPS of the slowest 1% of frames: how bad the worst moments feel. | Higher is better; this is the number that shows lag spikes. |
| `worst 147 ms` | The single slowest frame. | Loading screens can reach 1-2 s; during fights under 100 ms is fine. |
| `10 hitches >50 ms` | Frames that took over 50 ms (a visible stutter). | Fewer is better. |
| `36 small hitches 20-50 ms` | Frames that took 20 to 50 ms (a small, sometimes noticeable hitch). | Fewer is better. |
| `724 MB in use` | Memory the game uses right now. | It should stay about level over a long session; steady growth means a leak. |
| `fps booster on (...)` | FPS Booster's state; how many glows it took off on screen and out of the animation data this minute. | After the first minutes both counts are usually 0 or small: the glows are already gone. |
| `INFINITE_CASTLE 7` | Where you were when the minute ended (dungeon and floor, or `town`). | Compare minutes from the same kind of place. |

**Comparing settings:** play the same thing for a few minutes with FPS Booster turned on, then a few minutes with it turned off, and compare the lines from the same kind of place. The first line after a game start or a setting change includes loading, so skip it. On a strong PC FPS often stays at the cap either way; then compare `cpu`, `1% low` and the hitch counts instead.

**Other Game Booster lines:**

- `FPS Booster: checked 3 animation libraries in 5 bundles, 637 glow, blur and shadow entries taken out (...)`: FPS Booster is working. It appears soon after start and again when a floor loads new animations.
- `cleanup 1 after loading (0 skipped, little to free): 667 -> 641 MB in use, 72 ms`: the memory cleanup after a load: memory before and after, and how long it took.
- `memory limit 1200 MB (after loading, victory screen or floor countdown): 1290 -> 1007 MB in use, released 2 map libraries (nordic_temple), ...`: memory went above your "Free old map graphics at" limit and was brought back down; which old maps were freed.
- `memory limit: still above ...`: even with only the current map kept, the game holds more than the limit; choose a higher limit.
- `tooltip layer: removed 24 leftover tooltip(s)`: leftover tooltips cleared at a load.
- `cleanup skipped: the game kept loading for 15 s`: a very long load; the cleanup waits for the next one. Harmless.
- A line with `could not`, `failed` or `unreadable`: something went wrong; send that line (and the few lines around it) along with your report.

## License

GPL-3.0; see LICENSE.

## Planned

More optimisations in upcoming versions:

- removing or toning down effects and features that eat up resources;
- fixes for other leaks in the game itself.
