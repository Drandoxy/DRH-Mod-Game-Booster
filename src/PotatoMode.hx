package mods.game_booster;

import mods.api.Context;

/**
 * Lighter scenery (setting id potatoMode): switches off the game's optional extras that cost CPU in fights and in town, through the game's own
 * feature flags (the same switches its settings menu and launcher options use). The override is held in memory
 * only, nothing is saved: switching it off puts back each flag's value from before.
 *
 * Useful information (damage numbers, numbers on the health bars) is never touched: only scenery and animations.
 * - want-town-animations: the animated town scenery.
 * - want-buster-background-fade: the background fade during ultimates.
 * - want-pickup-ui-pop: the pop animation when picking things up.
 * - want-dynamic-rarity-backgrounds: animated rarity backgrounds in menus.
 *
 * Decorative scenery: the maps' "_DECO_" pieces (bushes, grass, bricks, burn marks: 281 kinds, placed hundreds of
 * times) are hidden in dungeons. Each one is its own picture, so it splits Starling's batches (a draw call each)
 * and is moved and culled every frame. Walls, floors, props that break and everything else stay. Checked every
 * 5 s in a dungeon (a short walk of the drawn tree), as map parts appear while moving; shown again when it is
 * switched off.
 */
class PotatoMode {
	static final FLAGS = [
		"want-town-animations",
		"want-buster-background-fade",
		"want-pickup-ui-pop",
		"want-dynamic-rarity-backgrounds"
	];

	var ctx:Context;
	var on = false;
	var applied = false;
	var before:Array<Bool> = [];
	var hidden:Array<starling.display.DisplayObject> = [];
	var frozen:Array<starling.extensions.animate.Animation> = [];
	var nextScan = 0.;
	var hiddenTotal = 0;
	var reported = 0;
	var lastFloor:Dynamic = null;

	public function new(ctx:Context) {
		this.ctx = ctx;
	}

	public function set(value:Bool):Void {
		on = value;
		apply();
	}


	/** Called every frame until the game's flags exist; cheap once applied. */
	public function tick():Void {
		if (on != applied)
			apply();
		if (!on)
			return;
		if (ctx.state.floor == null)
			return;
		// A new floor: the old floor's scenery went with it; holding it here would keep it alive.
		if (ctx.state.floor != lastFloor) {
			lastFloor = ctx.state.floor;
			hidden = [];
			frozen = [];
			nextScan = 0;
		}
		var now = haxe.Timer.stamp();
		if (now < nextScan)
			return;
		nextScan = now + 5;
		try {
			var stage = starlingStage();
			if (stage == null)
				return;
			var before = hidden.length;
			var beforeFrozen = frozen.length;
			hideDeco(stage, 0);
			var added = hidden.length - before;
			var stopped = frozen.length - beforeFrozen;
			hiddenTotal += added;
			if ((added > 0 || stopped > 0) && (reported < 3 || reported % 50 == 0))
				ctx.log("Lighter scenery: hid " + added + " decorative scenery pieces, froze " + stopped + " map animations (" + hiddenTotal + " hidden so far)");
			if (stopped > 0)
				added += stopped;
			if (added > 0)
				reported++;
		} catch (error:Dynamic) {
			nextScan = now + 60;
			ctx.log("Lighter scenery: scenery check failed: " + Std.string(error));
		}
	}

	function starlingStage():starling.display.DisplayObjectContainer {
		var facade:brain.facade.Facade = ctx.core.facade;
		var backend = facade == null ? null : @:privateAccess facade.mStarlingRenderingBackend;
		var layers = backend == null ? null : backend.starlingLayerManager;
		var instance:starling.core.Starling = layers == null ? null : @:privateAccess layers.mStarling;
		return instance == null ? null : instance.stage;
	}

	function hideDeco(node:starling.display.DisplayObject, depth:Int):Void {
		if (node == null || depth > 40)
			return;
		// Looping map animations (arena crowds, torches, banners: props drawn as a StarlingView with an animation)
		// stop on their current frame: no animation work and no redrawn vertices each frame. A prop the game tells to
		// play again (one that breaks when hit) still plays.
		if (Std.isOfType(node, starling.StarlingView)) {
			var view:starling.StarlingView = cast node;
			var animation:starling.extensions.animate.Animation = @:privateAccess view.mAnimation;
			if (animation != null && animation.isPlaying && animation.numFrames > 1 && frozen.indexOf(animation) < 0) {
				animation.pause();
				frozen.push(animation);
			}
		}
		if (node.visible && node.name != null && node.name.indexOf("_DECO_") >= 0) {
			node.visible = false;
			hidden.push(node);
			return;
		}
		if (Std.isOfType(node, starling.display.DisplayObjectContainer)) {
			var container:starling.display.DisplayObjectContainer = cast node;
			for (i in 0...container.numChildren)
				hideDeco(container.getChildAt(i), depth + 1);
		}
	}

	function showDeco():Void {
		for (node in hidden)
			if (node != null)
				node.visible = true;
		hidden = [];
		for (animation in frozen)
			if (animation != null)
				animation.play();
		frozen = [];
	}

	function apply():Void {
		var facade = ctx.core.facade;
		if (facade == null || facade.featureFlags == null)
			return;
		try {
			var flags = facade.featureFlags;
			if (on && !applied) {
				before = [for (name in FLAGS) flags.getFlagValue(name)];
				for (name in FLAGS)
					flags.setFlagOverrideValue(name, false);
				applied = true;
				ctx.log("Lighter scenery on: " + FLAGS.join(", ") + " off");
			} else if (!on && applied) {
				for (i in 0...FLAGS.length)
					flags.setFlagOverrideValue(FLAGS[i], before[i]);
				applied = false;
				showDeco();
				ctx.log("Lighter scenery off: game extras restored");
			}
		} catch (error:Dynamic) {
			// Keep the game running as it is; report once and stop trying.
			applied = on;
			ctx.log("Lighter scenery could not switch the game's extras: " + Std.string(error));
		}
	}

	public function dispose():Void {
		set(false);
	}
}
