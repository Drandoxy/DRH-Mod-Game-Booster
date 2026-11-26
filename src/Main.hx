package mods.game_booster;

import cpp.vm.Gc;
import mods.api.Context;
import mods.api.Mod;
import mods.api.Subscription;
import mods.api.dungeon.Floor;
import openfl.events.Event;

/**
 * Game Booster: keeps the game smooth in long sessions.
 *
 * Tooltip layer: tooltips are added to the game's tooltip layer (107) when hovered, and some are never removed
 * when their menu or HUD goes away (in testing about 20-30 more per run, never fewer until a full
 * reload). On the first frame after each floor or town load the layer is emptied, as the game's own world map
 * does when it opens. Removing only detaches the clips: an owner that is still alive shows its tooltip again on
 * the next hover, and its own hide still works.
 *
 * Safe cleanup: a forced full garbage collection while the game is still loading (right after a floor or town
 * load) broke the game's own loads: every uncaught Null Object Reference / Null Function in testing came within
 * half a second of one. This mod runs the collection only once loading has finished: game in the dungeon or town
 * state, no asset load pending, for one full second. If that does not happen within 15 s it skips the floor.
 * Floor Sweep collects right at the load; while it is active this cleanup stays off so the two never stack.
 */
class Main extends Mod {
	var ctx:Context;
	var subscriptions:Array<Subscription> = [];
	var due = false;
	var cleared = 0;
	var sweeps = 0;
	var sweepDue = false;
	var dueAt = 0;
	var idleSince = -1;
	var collections = 0;
	var booster:FpsBooster;
	var perf:PerfLog;
	/** The once-a-minute performance line: off unless switched on in the settings. */
	var perfOn = false;
	var perfAttached:openfl.display.Stage;
	/** Memory in use right after the last cleanup: the next one runs only once 150 MB more has piled up. */
	var cleanedAt = -1.;
	var skipped = 0;
	/** Releases the art of dungeon areas not used for a while when memory is high (see CacheTrim). */
	var trim:CacheTrim;

	override public function init(context:Context):Void {
		ctx = context;
		subscriptions.push(ctx.onFloorEnter(function(_:Floor) loaded()));
		subscriptions.push(ctx.onTownEnter(loaded));
		booster = new FpsBooster(ctx);
		var boost = ctx.settings.flag("fpsBooster", "FPS Booster",
			"Much more FPS in fights: skill effects and ultimates are drawn without their glow, blur and shadow layers. Text stays as it is.", true);
		perf = new PerfLog(ctx);
		perf.status = booster.status;
		var perfLog = ctx.settings.flag("perfLog", "Performance log",
			"Writes one line a minute to the game log (CPU, FPS, hitches, memory), to compare settings or send to a friend.", false);
		setPerf(perfLog.value);
		subscriptions.push(perfLog.onChange(setPerf));
		booster.set(boost.value);
		subscriptions.push(boost.onChange(booster.set));
		trim = new CacheTrim(ctx);
		var trimChoice = ctx.settings.choice("cacheTrim", "Free old map graphics when RAM use is",
			"Farm for hours without going back to town: once the game uses more memory than this, the stored graphics of maps you have not played for 5 floors are freed. Maps you return to simply load again.",
			CacheTrim.CHOICES, "1200");
		trim.set(trimChoice.value);
		subscriptions.push(trimChoice.onChange(trim.set));
		ctx.overlay.addEventListener(Event.ENTER_FRAME, frame);
	}

	/** Switching the log off removes its frame hooks; switching it on starts a fresh minute. */
	function setPerf(on:Bool):Void {
		if (on == perfOn)
			return;
		perfOn = on;
		if (!on && perfAttached != null) {
			perf.detach(perfAttached);
			perfAttached = null;
		}
		perf.restart();
	}

	function loaded():Void {
		due = true;
		sweepDue = true;
		dueAt = openfl.Lib.getTimer();
		idleSince = -1;
	}

	function frame(_:Event):Void {
		if (perfOn) {
			if (perfAttached == null && ctx.overlay.stage != null) {
				perfAttached = ctx.overlay.stage;
				perf.attach(perfAttached);
			}
			perf.frame();
		}
		booster.tick();
		if (sweepDue)
			safeCollect();
		if (!due)
			return;
		due = false;
		try {
			var facade = ctx.core.facade;
			var layer = facade == null || facade.sceneGraphManager == null ? null : facade.sceneGraphManager.getLayer(107);
			if (layer == null)
				return;
			var removed = 0;
			while (layer.numChildren > 0) {
				layer.removeChildAt(0);
				removed++;
			}
			cleared += removed;
			sweeps++;
			// A short line now and then keeps the log readable: every 20 loads, or when many were left behind.
			if (removed >= 10 || sweeps % 20 == 0)
				ctx.log("tooltip layer: removed " + removed + " leftover tooltip(s) this load, " + cleared + " in total");
		} catch (error:Dynamic) {
			ctx.log("tooltip layer cleanup failed: " + Std.string(error));
		}
	}

	/** True while the game loads anything: a loading state, or asset loads still in flight. */
	function loading():Bool {
		var facade = ctx.core.facade;
		if (facade == null || facade.mainStateMachine == null)
			return true;
		var state = facade.mainStateMachine.currentStateName;
		if (state != "RunState" && state != "TownState")
			return true;
		if ((@:privateAccess brain.assetRepository.AssetLoader.mloadersets).length > 0)
			return true;
		return facade.assetRepository != null && (@:privateAccess facade.assetRepository.mPendingLoads).size > 0;
	}

	function safeCollect():Void {
		var now = openfl.Lib.getTimer();
		// With Floor Sweep on it does the memory cleanup; only the cache trim (if on) still waits for idle here.
		var sweep = ctx.isActive("floor_sweep");
		if (sweep && (trim == null || !trim.wanted(Gc.memInfo64(Gc.MEM_INFO_CURRENT)))) {
			sweepDue = false;
			return;
		}
		if (now - dueAt > 15000) {
			sweepDue = false;
			ctx.log("cleanup skipped: the game kept loading for 15 s");
			return;
		}
		try {
			if (loading()) {
				idleSince = -1;
				return;
			}
		} catch (error:Dynamic) {
			sweepDue = false;
			ctx.log("cleanup skipped: loading state unreadable: " + Std.string(error));
			return;
		}
		if (idleSince < 0)
			idleSince = now;
		if (now - idleSince < 1000)
			return;
		sweepDue = false;
		var before = Gc.memInfo64(Gc.MEM_INFO_CURRENT);
		var trimmed = trim != null && trim.wanted(before) ? trim.trim() : 0;
		if (sweep && trimmed == 0)
			return;
		// Little piled up since the last cleanup: skip it (it costs a short pause); the game's own minor
		// collections keep up. After a trim the collection always runs, to actually free the released art.
		if (trimmed == 0 && cleanedAt >= 0 && before - cleanedAt < 150 * 1048576) {
			skipped++;
			return;
		}
		var start = haxe.Timer.stamp();
		Gc.run(true);
		collections++;
		cleanedAt = Gc.memInfo64(Gc.MEM_INFO_USAGE);
		if (trimmed > 0)
			ctx.log("cache trim freed: " + Math.round(before / 1048576) + " -> " + Math.round(cleanedAt / 1048576) + " MB in use");
		if (collections <= 3 || collections % 20 == 0)
			ctx.log("cleanup " + collections + " after loading (" + skipped + " skipped, little to free): " + Math.round(before / 1048576) + " -> " + Math.round(Gc.memInfo64(Gc.MEM_INFO_USAGE) / 1048576)
				+ " MB in use, " + Math.round((haxe.Timer.stamp() - start) * 1000) + " ms");
	}

	override public function dispose():Void {
		if (booster != null)
			booster.dispose();
		if (perfAttached != null) {
			perf.detach(perfAttached);
		}
		for (subscription in subscriptions)
			subscription.cancel();
		subscriptions = [];
		if (ctx != null)
			ctx.overlay.removeEventListener(Event.ENTER_FRAME, frame);
	}
}
