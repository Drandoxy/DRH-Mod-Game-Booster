package mods.game_booster;

import cpp.vm.Gc;
import mods.api.Context;

/**
 * One performance line per minute in the game log, to compare settings on the same PC. FPS alone hides the load
 * on a strong PC (it stays at the cap either way), so the line also has the real work done:
 * - cpu: the game process's CPU time over the minute, in percent of one core (all its threads; can pass 100);
 * - main loop: the share of time the game's frame work (from the start of a frame to its end) keeps the main
 *   thread busy, the rest being drawing and waiting for the screen.
 * Then average FPS, 1% low FPS, the worst frame, hitches (frames over 50 ms), the Haxe heap and the graphics
 * settings. FPS and hitches count only frames played (in town or on a floor): loading screens, where the game reads
 * and prepares a map and long frames are expected, are reported apart as their time and their long frames.
 * Cheap: a few time stamps per frame, sorted once a minute.
 */
class PerfLog {
	static inline final WINDOW_MS = 60000;

	var ctx:Context;
	var last = -1.;
	var started = -1.;
	var frames:Array<Float> = [];
	var loadingMs = 0.;
	var loadingHitches = 0;
	var cpuStart = -1.;
	var frameBegin = -1.;
	var busy = 0.;

	/** What the graphics settings really apply right now, for the log line. */
	public var status:Void->String;

	public function new(ctx:Context) {
		this.ctx = ctx;
	}

	/** The frame's work starts (highest priority on the stage) and ends (exit frame, lowest priority). */
	public function attach(stage:openfl.display.Stage):Void {
		stage.addEventListener(openfl.events.Event.ENTER_FRAME, begin, false, 2000000001);
		stage.addEventListener(openfl.events.Event.EXIT_FRAME, end, false, -2000000001);
	}

	public function detach(stage:openfl.display.Stage):Void {
		stage.removeEventListener(openfl.events.Event.ENTER_FRAME, begin);
		stage.removeEventListener(openfl.events.Event.EXIT_FRAME, end);
	}

	function begin(_:openfl.events.Event):Void {
		frameBegin = haxe.Timer.stamp() * 1000;
	}

	function end(_:openfl.events.Event):Void {
		if (frameBegin >= 0)
			busy += haxe.Timer.stamp() * 1000 - frameBegin;
		frameBegin = -1;
	}

	/** Forgets the current minute, so a log switched back on does not count the time it was off. */
	public function restart():Void {
		last = -1;
		started = -1;
		frames = [];
		loadingMs = 0;
		loadingHitches = 0;
		frameBegin = -1;
		busy = 0;
	}

	public function frame():Void {
		var now = haxe.Timer.stamp() * 1000;
		if (last >= 0) {
			var gap = now - last;
			// A gap over 5 s is a minimised window or a debugger, not a frame.
			if (gap < 5000) {
				if (loading()) {
					loadingMs += gap;
					if (gap > 50)
						loadingHitches++;
				} else
					frames.push(gap);
			}
		}
		last = now;
		if (started < 0) {
			started = now;
			cpuStart = Sys.cpuTime();
			busy = 0;
		}
		if (now - started >= WINDOW_MS && frames.length > 0) {
			report(now - started);
			started = now;
			frames = [];
			loadingMs = 0;
			loadingHitches = 0;
			cpuStart = Sys.cpuTime();
			busy = 0;
		}
	}

	function report(elapsed:Float):Void {
		var total = 0.;
		var hitches = 0;
		var small = 0;
		for (gap in frames) {
			total += gap;
			if (gap > 50)
				hitches++;
			else if (gap > 20)
				small++;
		}
		var sorted = frames.copy();
		sorted.sort(function(a, b) return a < b ? 1 : a > b ? -1 : 0);
		var slowest = sorted.slice(0, Std.int(Math.max(1, sorted.length / 100)));
		var slowTotal = 0.;
		for (gap in slowest)
			slowTotal += gap;
		var average = frames.length * 1000 / total;
		var low = slowest.length * 1000 / slowTotal;
		var cpu = cpuStart < 0 ? -1 : (Sys.cpuTime() - cpuStart) * 1000 / elapsed * 100;
		ctx.log("perf: " + Math.round(elapsed / 1000) + " s, cpu " + Math.round(cpu) + "% of a core, main loop " + Math.round(busy / elapsed * 100)
			+ "% busy, " + round1(average) + " fps avg, 1% low " + round1(low) + " fps, worst "
			+ Math.round(sorted[0]) + " ms, " + hitches + " hitches >50 ms, " + small + " small hitches 20-50 ms, " + Math.round(Gc.memInfo64(Gc.MEM_INFO_USAGE) / 1048576)
			+ " MB heap, loading " + Math.round(loadingMs / 1000) + " s (" + loadingHitches + " long frames), " + (status == null ? "" : status() + ", ") + place());
	}

	/** Between maps: neither in town nor on a floor (a loading screen). */
	function loading():Bool {
		try {
			return !ctx.state.inTown && ctx.state.floor == null;
		} catch (error:Dynamic) {
			return false;
		}
	}

	function place():String {
		try {
			if (ctx.state.inTown)
				return "town";
			var floor = ctx.state.floor;
			return floor == null ? "loading" : (floor.map == null ? "floor" : floor.map) + " " + floor.number;
		} catch (error:Dynamic) {
			return "unknown";
		}
	}

	static function round1(value:Float):Float {
		return Math.round(value * 10) / 10;
	}
}
