package mods.game_booster;

import cpp.vm.Gc;
import mods.api.Context;
import openfl.display.DisplayObject;
import openfl.display.DisplayObjectContainer;

/**
 * Gives memory back after the game's inventory work in town. Every chest open, key purchase and weapon sale makes
 * the game rebuild the whole account from the server's reply (new hero, item and chest objects for everything
 * owned), so opening hundreds of chests piles up gigabytes of short-lived objects. The collector frees them, but
 * the heap it grew to stays reserved: the game kept 5-6 GB after a 1000-chest run.
 *
 * In town, when the heap has grown 300 MB past what was live after the last release, a full collection runs and the
 * empty heap blocks go back to Windows (Gc.compact). Checked once a second (one memory read). Same code in Game
 * Booster and Chest Hunter; with both on, Game Booster does it.
 *
 * The release runs only when the game is quiet (the heap has not changed for 10 seconds). A forced collection while
 * server replies are in flight crashed the game (access violation) twice: mid run after 48 compactions, and 0.3 s
 * after a plain Gc.run(true). During a chest run the game's own collector is left alone; the release follows once
 * the run has ended.
 *
 * Removed pictures: OpenFL keeps every child removed from a container in a list and frees it only when that
 * container is drawn. The inventory swaps its pictures (weapons, heroes, power-ups) on every server reply, also in
 * hidden panels that are never drawn, so a long chest run left thousands of old pictures behind. The worst pile is in
 * the weapon tooltips of the inventory's 15 grid cells and 3 hero gear slots: they stay off the screen until hovered,
 * and every refresh swaps their modifier, tap and hold icons (about 170,000 removed clips and 1 GB after 100 chests).
 * Every 5 seconds the whole screen tree and those tooltips are swept, hidden parts included, with OpenFL's own rule:
 * a removed clip is freed once it has no parent, is off the screen and its delay has passed.
 */
class MemoryRelease {
	static inline final MB = 1048576.0;
	static inline final GROWTH = 300 * 1048576.0;
	/** A heap change smaller than this in one second counts as quiet. */
	static inline final QUIET_CHANGE = 16 * 1048576.0;
	static inline final QUIET_SECONDS = 10.0;

	var ctx:Context;
	var next = 0.0;
	/** Heap in use right after the last release (live objects), or the first reading. */
	var live = -1.0;
	var releases = 0;
	var failed = false;
	var nextSweep = 0.0;
	var sweeps = 0;
	var sweptTotal = 0;
	/** Reused list of containers to visit (empty between sweeps), so a sweep makes no garbage. */
	var stack:Array<DisplayObjectContainer> = [];
	/** Last heap reading and when it last changed noticeably (the game was busy). */
	var lastUsage = -1.0;
	var busyAt = 0.0;

	public function new(ctx:Context) {
		this.ctx = ctx;
	}

	public function tick(now:Float):Void {
		if (failed || now < next)
			return;
		next = now + 1;
		try {
			if (now >= nextSweep) {
				nextSweep = now + 5;
				sweep();
			}
			var facade = ctx.core.facade;
			if (facade == null || facade.mainStateMachine == null || facade.mainStateMachine.currentStateName != "TownState")
				return;
			var usage = Gc.memInfo64(Gc.MEM_INFO_USAGE);
			if (lastUsage < 0 || Math.abs(usage - lastUsage) > QUIET_CHANGE)
				busyAt = now;
			lastUsage = usage;
			if (live < 0 || usage < live) {
				live = usage;
				return;
			}
			if (usage - live >= GROWTH && now - busyAt >= QUIET_SECONDS)
				release(usage);
		} catch (error:Dynamic) {
			failed = true;
			ctx.log("memory release stopped: " + Std.string(error));
		}
	}

	function release(before:Float):Void {
		var start = haxe.Timer.stamp();
		var reservedBefore = Gc.memInfo64(Gc.MEM_INFO_RESERVED);
		// A full collection that also returns the emptied heap blocks to Windows.
		Gc.compact();
		live = Gc.memInfo64(Gc.MEM_INFO_USAGE);
		var reservedAfter = Gc.memInfo64(Gc.MEM_INFO_RESERVED);
		releases++;
		ctx.log("memory release " + releases + " (town): heap " + mb(before) + " MB, live " + mb(live) + " MB, reserved "
			+ mb(reservedBefore) + " -> " + mb(reservedAfter) + " MB, " + Math.round((haxe.Timer.stamp() - start) * 1000) + " ms");
	}

	/**
	 * Visits every container under the stage and in the inventory's off-screen weapon tooltips, hidden ones included,
	 * and empties its removed-children list the way OpenFL's renderer does (clips put back somewhere just leave the
	 * list; true orphans past their delay are freed).
	 */
	function sweep():Void {
		var at = haxe.Timer.stamp();
		var count = 0;
		var places = 0;
		var stage = ctx.overlay == null ? null : ctx.overlay.stage;
		if (stage != null)
			stack.push(stage);
		addTooltips();
		while (stack.length > 0) {
			var container = stack.pop();
			var removed = @:privateAccess container.__removedChildren;
			if (removed != null && removed.length > 0) {
				var n = cleanup(container, at);
				if (n > 0) {
					count += n;
					places++;
				}
			}
			for (i in 0...container.numChildren) {
				var child = container.getChildAt(i);
				if (Std.isOfType(child, DisplayObjectContainer))
					stack.push(cast child);
			}
		}
		if (count == 0)
			return;
		sweeps++;
		sweptTotal += count;
		if (sweeps == 1 || sweeps % 50 == 0 || count >= 100)
			ctx.log("removed pictures: freed " + count + " from " + places + " hidden or undrawn places (" + sweptTotal + " in " + sweeps
				+ " sweeps, " + Math.round((haxe.Timer.stamp() - at) * 1000) + " ms)");
	}

	/** The weapon tooltips of the inventory grid cells and hero gear slots, which live off the screen. */
	function addTooltips():Void {
		var facade = ctx.core.facade;
		var machine = facade == null ? null : facade.mainStateMachine;
		var town = machine == null ? null : @:privateAccess machine.mTownState;
		var townMachine = town == null ? null : @:privateAccess town.mTownStateMachine;
		var inventoryState = townMachine == null ? null : @:privateAccess townMachine.mInventoryState;
		var inventory = inventoryState == null ? null : @:privateAccess inventoryState.mUIInventory;
		if (inventory == null)
			return;
		var items = @:privateAccess inventory.mItems;
		if (items != null)
			for (i in 0...items.length) {
				var item = items[i];
				var tip:DisplayObjectContainer = item == null ? null : @:privateAccess item.mWeaponTooltip;
				if (tip != null)
					stack.push(tip);
			}
		var picker = @:privateAccess inventory.mHeroWithEquipPicker;
		var elements = picker == null ? null : @:privateAccess picker.mEquipElements;
		if (elements != null)
			for (i in 0...elements.length) {
				var element = elements[i];
				var tip:DisplayObjectContainer = element == null ? null : @:privateAccess element.mWeaponTooltip;
				if (tip != null)
					stack.push(tip);
			}
	}

	/** OpenFL's own cleanup step for one container; returns how many clips it freed. */
	static function cleanup(container:DisplayObjectContainer, now:Float):Int {
		var removed = @:privateAccess container.__removedChildren;
		var times = @:privateAccess container.__removedChildrenCleanupAt;
		var write = 0;
		var count = 0;
		for (i in 0...removed.length) {
			var orphan:DisplayObject = removed[i];
			if (orphan == null || orphan.stage != null || orphan.parent != null)
				continue;
			var due:Float = times != null && i < times.length ? times[i] : 0;
			if (now >= due) {
				@:privateAccess orphan.__cleanup();
				count++;
				continue;
			}
			removed[write] = orphan;
			if (times != null && i < times.length)
				times[write] = due;
			write++;
		}
		removed.length = write;
		if (times != null)
			times.length = write;
		return count;
	}

	static inline function mb(value:Float):Int
		return Math.round(value / MB);
}
