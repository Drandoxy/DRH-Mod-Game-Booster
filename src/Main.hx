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
	var memoryRelease:MemoryRelease;
	var due = false;
	var cleared = 0;
	var sweeps = 0;
	var sweepDue = false;
	var dueAt = 0;
	var idleSince = -1;
	/** The rest of the frame work runs ten times a second: each call costs a little in every frame otherwise. */
	var nextWork = 0;
	var collections = 0;
	var booster:FpsBooster;
	var perf:PerfLog;
	/** The once-a-minute performance line: off unless switched on in the settings. */
	var perfOn = false;
	var perfAttached:openfl.display.Stage;
	/** Memory in use right after the last cleanup: the next one runs only once 150 MB more has piled up. */
	var cleanedAt = -1.;
	var skipped = 0;
	/** Keeps memory under the chosen limit by releasing the art of dungeon areas not played for a while (see CacheTrim). */
	var trim:CacheTrim;
	/** The floor being played, to see its victory screen; null in town and while loading. */
	var floor:Floor;
	/** Whether this floor's victory screen was already used for the memory limit (once per floor). */
	var victoryDone = false;
	var victoryReported = false;
	/** A cleanup is owed and waits for this floor's victory screen or exit countdown (never in the fight). */
	var cleanupPending = false;
	/** How many ending screens were seen, for an occasional log line. */
	var endings = 0;
	/** Switches off the game's optional CPU-heavy extras (see PotatoMode). */
	var potato:PotatoMode;
	/** Keeps the pickup pop off: it leaks HUD icon bakes (see PickupPopFix). */
	var pickupPop:PickupPopFix;
	var removedChildren:RemovedChildrenFix;
	var orphanAttacks:OrphanAttackFix;
	var nextRemovedCheck = 0;
	/** Memory-limit moments skipped because less than 100 MB had piled up since the last collection. */
	var limitSkipped = 0;
	/** A collection must be able to free at least this much to be worth its pause. */
	static inline final MIN_TO_FREE = 100 * 1048576.0;

	override public function init(context:Context):Void {
		ctx = context;
		subscriptions.push(ctx.onFloorEnter(function(entered:Floor) {
			floor = entered;
			loaded();
		}));
		subscriptions.push(ctx.onFloorExit(function(_:Floor) floor = null));
		subscriptions.push(ctx.onTownEnter(function() {
			floor = null;
			loaded();
		}));
		pickupPop = new PickupPopFix(ctx);
		removedChildren = new RemovedChildrenFix(ctx);
		orphanAttacks = new OrphanAttackFix(ctx);
		pickupPop.apply();
		booster = new FpsBooster(ctx);
		var boost = ctx.settings.flag("fpsBooster", "FPS Booster",
			"Skill effects drawn without glow, blur and shadow.", true);
		perf = new PerfLog(ctx);
		perf.status = booster.status;
		var perfLog = ctx.settings.flag("perfLog", "Performance log",
			"Writes FPS, CPU and memory to the log each minute.", false);
		setPerf(perfLog.value);
		subscriptions.push(perfLog.onChange(setPerf));
		booster.set(boost.value);
		subscriptions.push(boost.onChange(booster.set));
		trim = new CacheTrim(ctx);
		var trimChoice = ctx.settings.choice("cacheTrim", "Free old map graphics at",
			"Frees old map graphics when Haxe heap passes this.",
			CacheTrim.CHOICES, "1200");
		trim.set(trimChoice.value);
		subscriptions.push(trimChoice.onChange(trim.set));
		potato = new PotatoMode(ctx);
		var potatoFlag = ctx.settings.flag("potatoMode", "Lighter scenery",
			"Turns off decorative town and UI animations.",
			true);
		var freezeFlag = ctx.settings.flag("freezeAnimations", "Freeze background animations",
			"Stops crowds, torches and banners in dungeons.",
			true);
		potato.setFreeze(freezeFlag.value);
		var shadowsFlag = ctx.settings.flag("hideShadows", "Hide shadows",
			"Hides separate shadows, mostly under props.",
			true);
		potato.setShadows(shadowsFlag.value);
		subscriptions.push(shadowsFlag.onChange(potato.setShadows));
		var ultimatesFlag = ctx.settings.flag("lighterUltimates", "Lighter ultimates",
			"Ultimates skip full-screen effects; damage stays.",
			true);
		potato.setUltimates(ultimatesFlag.value);
		subscriptions.push(ultimatesFlag.onChange(potato.setUltimates));
		subscriptions.push(freezeFlag.onChange(potato.setFreeze));
		potato.set(potatoFlag.value);
		subscriptions.push(potatoFlag.onChange(potato.set));
		memoryRelease = new MemoryRelease(ctx);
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
		victoryDone = false;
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
		var now = openfl.Lib.getTimer();
		if (now < nextWork)
			return;
		nextWork = now + 100;
		memoryRelease.tick(now / 1000);
		pickupPop.apply();
		if (now >= nextRemovedCheck) {
			nextRemovedCheck = now + 5000;
			removedChildren.tick();
			orphanAttacks.tick();
		}
		booster.tick();
		potato.tick();
		if (sweepDue)
			safeCollect();
		else
			checkVictory();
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

	/**
	 * The memory limit never collects during play (a collection is a short pause, felt as a stutter). Besides right
	 * after loading, the only other moment is the floor's ending: the victory screen (while it plays the game waits
	 * for the server) or the 5 second countdown after the exit door. Checked ten times a second (a few field reads),
	 * so the collection starts as soon as it appears; used once per floor.
	 */
	function checkVictory():Void {
		if (floor == null || victoryDone)
			return;
		var limitOn = trim != null && trim.limit() > 0;
		if (!limitOn && !cleanupPending)
			return;
		var screen = endingScreen();
		if (screen == null)
			return;
		victoryDone = true;
		endings++;
		var usage = Gc.memInfo64(Gc.MEM_INFO_USAGE);
		var over = limitOn && trim.wanted(usage);
		if (limitOn && !over && (endings <= 3 || endings % 50 == 0))
			ctx.log("memory limit: " + screen + " seen (" + endings + " so far), " + Math.round(usage / 1048576) + " MB heap, under the limit");
		if (over) {
			cleanupPending = false;
			fitLimit(usage, screen);
			return;
		}
		if (cleanupPending) {
			cleanupPending = false;
			cleanup(usage, screen);
		}
	}

	/**
	 * The memory limit's work at a quiet moment. A full collection is a short pause that grows with what the game
	 * holds, so it runs only when at least 100 MB has piled up since the last one; below that the game holds the
	 * memory itself (more than the limit can bring down) and collecting would free almost nothing.
	 */
	function fitLimit(usage:Float, where:String):Void {
		if (cleanedAt < 0 || usage - cleanedAt >= MIN_TO_FREE) {
			cleanedAt = trim.fit(usage, collectNow, where);
			return;
		}
		trim.fit(usage, null, where);
		limitSkipped++;
		if (limitSkipped <= 3 || limitSkipped % 50 == 0)
			ctx.log("memory limit: " + where + ", " + Math.round(usage / 1048576) + " MB heap, " + Math.round((usage - cleanedAt) / 1048576)
				+ " MB more than after the last collection, skipped (less than 100 MB to free; " + limitSkipped + " skipped so far)");
	}

	/** "victory screen" or "floor countdown" while one shows, else null. */
	function endingScreen():String {
		try {
			var facade = ctx.core.facade;
			var object = facade == null ? null : facade.gameObjectManager.getReferenceFromId(floor.id);
			var game:distributedObjects.DistributedDungeonFloor = Std.isOfType(object, distributedObjects.DistributedDungeonFloor) ? cast object : null;
			var gui:dr_floor.FloorEndingGui = game == null ? null : @:privateAccess game.mFloorEndingGui;
			if (gui == null)
				return null;
			var victory = @:privateAccess gui.mVictoryRenderer;
			if (victory != null && victory.clip != null && victory.clip.visible)
				return "victory screen";
			var countdown = @:privateAccess gui.mCountdownRenderer;
			if (countdown != null && countdown.clip != null && countdown.clip.visible)
				return "floor countdown";
			return null;
		} catch (error:Dynamic) {
			victoryDone = true;
			if (!victoryReported) {
				victoryReported = true;
				ctx.log("memory limit: floor ending screen unreadable, only the after-loading moment is used: " + Std.string(error));
			}
			return null;
		}
	}

	/** A full collection; returns the memory in use after it. */
	function collectNow():Float {
		Gc.run(true);
		return Gc.memInfo64(Gc.MEM_INFO_USAGE);
	}

	function safeCollect():Void {
		var now = openfl.Lib.getTimer();
		// With Floor Sweep on it does the memory cleanup; only the memory limit (if on) still waits for idle here.
		var sweep = ctx.isActive("floor_sweep");
		if (sweep && (trim == null || !trim.wanted(Gc.memInfo64(Gc.MEM_INFO_USAGE)))) {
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
		var before = Gc.memInfo64(Gc.MEM_INFO_USAGE);
		// In a dungeon the second after loading is already the fight (measured: about 100 ms pauses there). The
		// cleanup and the memory limit wait for the floor's victory screen or exit countdown instead, where the
		// game waits anyway. Town has no fight, so it is cleaned right here.
		if (floor != null) {
			cleanupPending = !sweep;
			if (trim != null && trim.wanted(before))
				cleanupPending = true;
			return;
		}
		// Above the limit: old maps are freed and collected right here (fit runs the collections).
		if (trim != null && trim.wanted(before)) {
			fitLimit(before, "after loading");
			return;
		}
		if (sweep)
			return;
		cleanup(before, "after loading");
	}

	/** The normal cleanup: a full collection, skipped when little has piled up since the last one. */
	function cleanup(before:Float, where:String):Void {
		// Little piled up since the last cleanup: skip it (it costs a short pause); the game's own minor
		// collections keep up.
		if (cleanedAt >= 0 && before - cleanedAt < 150 * 1048576) {
			skipped++;
			return;
		}
		var start = haxe.Timer.stamp();
		Gc.run(true);
		collections++;
		cleanedAt = Gc.memInfo64(Gc.MEM_INFO_USAGE);
		if (collections <= 3 || collections % 20 == 0)
			ctx.log("cleanup " + collections + " (" + where + ", " + skipped + " skipped, little to free): " + Math.round(before / 1048576) + " -> "
				+ Math.round(cleanedAt / 1048576) + " MB heap, " + Math.round((haxe.Timer.stamp() - start) * 1000) + " ms");
	}

	override public function dispose():Void {
		if (booster != null)
			booster.dispose();
		if (potato != null)
			potato.dispose();
		if (pickupPop != null)
			pickupPop.dispose();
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
