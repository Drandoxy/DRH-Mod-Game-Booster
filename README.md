# Game Booster

<!-- drh:show -->
Boosts your FPS and stops memory build-up over long gaming sessions. No more restarts because hidden leftovers keep eating up your free RAM.

## What it does

- **Memory cleanup:** similar to Floor Sweep, done differently: in dungeons it cleans on the victory screen or the exit countdown (while the game waits), in town once loading has finished, and only when enough has piled up, so it never gets in the way of loading or fights. It works on its own, and it gets along well with Floor Sweep: if you use Floor Sweep, Game Booster happily leaves this part to it.
- **Leftover cleanup:** removes hidden leftovers and caches that keep piling up as you play, a nice extra next to Floor Sweep.
- **Memory leak fixes** (always on): stops four of the game's own leaks that made memory climb in long farming sessions: the pickup pop of the XP bar and profile box (about 1 GB per hour in testing; the pop is turned off), pieces piling up on the hidden town screen and fade layer during dungeon runs (about 15 MB per minute), attacks cut off by a floor ending, which kept the whole old floor alive, and old icons piling up in the inventory's hidden weapon tooltips each time a chest is opened (about 1 GB per 100 chests). Nothing you see changes.
- **Memory release in town** (always on): opening many chests makes the game rebuild your inventory again and again. In town, whenever memory has grown by 300 MB, the unused part is handed back to Windows, so RAM stays low through long chest runs. The hand-back waits until the game has been quiet for 10 seconds, never in the middle of a chest run.
- **FPS Booster** (Settings > Mods, on by default): makes skill effects and ultimates much lighter to draw, so big fights stay smooth. Turn it off for the full glow effects.
- **Lighter scenery** (Settings > Mods, on by default): more FPS by turning off animations that are only decoration: the town animations and the ultimate background fade. Map pictures that don't move (grass, rocks, ice patches, spiked pits) always stay, as they cost little and some show where you can walk. Rarity backgrounds stay. Damage numbers, health bars and skills stay as they are. Turn it off to see the full animations.
- **Freeze background animations** (Settings > Mods, on by default): stops looping background animations in dungeons, such as arena crowds, torches and banners, on their current frame, so they don't have to be redrawn every frame. Mostly helps PCs with a weaker graphics card. Characters, monsters and skills keep moving.
- **Hide shadows** (Settings > Mods, on by default): hides shadows drawn as separate pieces in dungeons, mostly under props; each one costs an extra pass of pixels. The shadows of heroes and monsters are part of their own art and stay. Turn it off to see them.
- **Lighter ultimates** (Settings > Mods, on by default): ultimates play without their big full-screen effects, the heaviest animations in the game. The ultimate itself, its damage and its sound stay. Turn it off to see the full effects.
- **Free old map graphics at** (Settings > Mods, on by default at 1.2 GB): farm for hours without going back to town. The game keeps the graphics of every map you have played; this keeps its Haxe heap under the limit you choose (1.0 to 2.0 GB, or Never). The Haxe heap is about half of what Task Manager shows, so 1.2 GB means about 2-2.5 GB there. Leftover memory is cleared first; only if the heap is still above the limit are graphics freed, least recently played maps first. It only happens right after a map loads, on the victory screen or the exit countdown, never during a fight, and only when at least 100 MB has piled up. Maps you return to load again, like the first time.
- **Performance log** (Settings > Mods, off by default): one line a minute about how the game ran, handy for comparing or reporting lag. The README on GitHub explains how to read it.
<!-- /drh:show -->

![Without and with Game Booster FPS comparison](docs/fps-comparison.png)

*Without and with Game Booster FPS comparison (Benchmark mod's animation test, same PC).*

## Reading the logs

**Where:** `%LOCALAPPDATA%\Tutez\DRH Launcher\data\data\logs\game\` (paste it into the Explorer address bar). Each game start makes a new file named by its start time (UTC); the newest one is the current game. Older ones are packed as `.log.zst` (open them with 7-Zip). Open the file in any text editor and search for `game_booster`.

**The performance line** (only when Performance log is turned on in Settings > Mods > Game Booster), for example:

`mod game_booster: perf: 60 s, cpu 58% of a core, main loop 12% busy, 115 fps avg, 1% low 25.7 fps, worst 147 ms, 10 hitches >50 ms, 36 small hitches 20-50 ms, 724 MB heap, loading 12 s (9 long frames), fps booster on (0 glows off on screen, 3 taken out of animation data), INFINITE_CASTLE 7`

| Part | What it means | Good / bad |
|---|---|---|
| `cpu 58% of a core` | CPU the game used over the minute (100% = one full core; it can go above 100). | Lower is better. Shows the real load even when FPS sits at the screen's cap. |
| `main loop 12% busy` | Share of the time the game's own frame work keeps it busy (the rest is drawing and waiting). | Lower is better; near 100% means the PC can't keep up. |
| `115 fps avg` | Average frames per second. | Higher is better; it can't go above your FPS cap. |
| `1% low 25.7 fps` | FPS of the slowest 1% of frames: how bad the worst moments feel. | Higher is better; this is the number that shows lag spikes. |
| `worst 147 ms` | The single slowest frame played (loading screens are not counted). | During fights under 100 ms is fine. |
| `10 hitches >50 ms` | Frames that took over 50 ms (a visible stutter). | Fewer is better. |
| `36 small hitches 20-50 ms` | Frames that took 20 to 50 ms (a small, sometimes noticeable hitch). | Fewer is better. |
| `724 MB heap` | The Haxe heap right now: the memory of the game's code (about half of what Task Manager shows; it includes garbage not yet collected). | It should stay about level over a long session; steady growth means a leak. |
| `loading 12 s (9 long frames)` | Time spent on loading screens this minute, and its frames over 50 ms. FPS, 1% low and hitches leave these out. | Shorter loading is better; long frames while loading are normal. |
| `fps booster on (...)` | FPS Booster's state; how many glows it took off on screen and out of the animation data this minute. | After the first minutes both counts are usually 0 or small: the glows are already gone. |
| `INFINITE_CASTLE 7` | Where you were when the minute ended (dungeon and floor, or `town`). | Compare minutes from the same kind of place. |

**Comparing settings:** play the same thing for a few minutes with FPS Booster turned on, then a few minutes with it turned off, and compare the lines from the same kind of place. On a strong PC FPS often stays at the cap either way; then compare `cpu`, `1% low` and the hitch counts instead.

**Other Game Booster lines:**

- `FPS Booster: checked 3 animation libraries in 5 bundles, 637 glow, blur and shadow entries taken out (...)`: FPS Booster is working. It appears soon after start and again when a floor loads new animations.
- `cleanup 1 after loading (0 skipped, little to free): 667 -> 641 MB heap, 72 ms`: the memory cleanup after a load: memory before and after, and how long it took.
- `memory limit 1200 MB (after loading, victory screen or floor countdown): 1290 -> 1007 MB heap, released 2 map libraries (nordic_temple), ...`: memory went above your "Free old map graphics at" limit and was brought back down; which old maps were freed.
- `memory limit: victory screen, 1003 MB heap, 4 MB more than after the last collection, skipped (...)`: above the limit, but less than 100 MB to free, so no pause; old maps are still released.
- `memory limit: still above ...`: even with only the current map kept, the game holds more than the limit; choose a higher limit.
- `tooltip layer: removed 24 leftover tooltip(s)`: leftover tooltips cleared at a load.
- `removed pictures: freed 5096 from 71 hidden or undrawn places (...)`: old icons cleared from hidden screens and tooltips (mostly while opening chests).
- `memory release 1 (town): heap 768 MB, live 517 MB, reserved 1004 -> 943 MB, 184 ms`: memory handed back to Windows in town: the heap before, what was still in use, and the memory reserved before and after.
- `scenery: froze 28 background animations (...)`: Freeze background animations is working on this floor.
- `lighter ultimates: 53 effect steps left out of 10 ultimates`: Lighter ultimates is working.
- `Hide shadows: 1 shadow layers taken out of animation data`: Hide shadows is working on animated pieces too.
- `cleanup skipped: the game kept loading for 15 s`: a very long load; the cleanup waits for the next one. Harmless.
- A line with `could not`, `failed` or `unreadable`: something went wrong; send that line (and the few lines around it) along with your report.

## License

GPL-3.0; see LICENSE.

## Planned

More optimisations in upcoming versions:

- removing or toning down effects and features that eat up resources;
- fixes for other leaks in the game itself.
