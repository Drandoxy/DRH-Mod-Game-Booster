package mods.game_booster;

import mods.api.Context;

/**
 * Memory limit ("Free old map graphics at"): the game keeps every dungeon art library it has ever loaded (ground
 * and props of each castle, jurassic and nordic area) for the whole session, about 20-60 MB each once decoded. When
 * the Haxe heap (Gc MEM_INFO_USAGE: the memory of the game's code, about half of what the process holds; it also
 * counts garbage the next collection frees) is above the chosen limit, the libraries of areas not played for a while are released and the
 * memory is collected, so long farming runs stay under the limit without a trip to town.
 *
 * "Not played" is the game's own record: it stamps every area key (the area, and "props:"/"prop:" + area for props
 * borrowed by other areas) with the floor generation that last needed it. First the areas unused for the current
 * window of floors go (10 to start with); if memory is still above the limit, every area but the current and
 * requested one goes, and the next time starts from a shorter window (10, 5, 2, 0 floors). When memory stays well
 * under the limit the window grows back, so maps played in rotation are not reloaded more than needed. Shared,
 * boss, UI, hero, icon and effect libraries are never touched: what those need cannot be freed here.
 *
 * Releasing goes through the game's and the library's own paths: the cached SwfAsset entries are dropped with
 * assetRepository.removeFromCache (what the game does for intro movies), the library is unloaded (its class
 * bindings and cached pictures go) and taken out of the library registries. Nothing is destroyed: objects still
 * on screen keep working with what they hold. When the area is needed again the game loads it from disk as on
 * the first visit. Runs only at quiet moments chosen by Main: right after a load, or on the victory screen / exit countdown.
 */
class CacheTrim {
	public static final CHOICES:Array<Dynamic> = [
		{value: "off", label: "Never"},
		{value: "1000", label: "1.0 GB Haxe heap"},
		{value: "1200", label: "1.2 GB Haxe heap"},
		{value: "1400", label: "1.4 GB Haxe heap"},
		{value: "1600", label: "1.6 GB Haxe heap"},
		{value: "1800", label: "1.8 GB Haxe heap"},
		{value: "2000", label: "2.0 GB Haxe heap"}
	];
	/** Floors an area must have gone unused before it is released, longest first; 0 = every area but the current one. */
	static final WINDOWS = [10, 5, 2, 0];
	static final AREAS = ["castle", "jurassic", "nordic"];
	static inline final MB = 1048576.0;

	var ctx:Context;
	var limitMB = 0;
	var reported = false;
	/** The window to start from (index in WINDOWS): moves shorter when 10 floors is not enough, back when there is room. */
	var step = 0;
	/** Areas released by the last trim() call, for the log. */
	var lastAreas:Array<String> = [];
	var fits = 0;
	var overReported = false;
	/** Memory after a collection stayed above the limit even with only the current map: maps are not the excess. */
	var gameHoldsMore = false;
	public var released = 0;

	public function new(ctx:Context) {
		this.ctx = ctx;
	}

	public function set(value:String):Void {
		var n = Std.parseInt(value);
		limitMB = n == null ? 0 : n;
		step = 0;
		overReported = false;
		gameHoldsMore = false;
	}

	/** The limit in bytes, 0 when off. */
	public function limit():Float {
		return limitMB * MB;
	}

	/** True when the limit is on and memory in use is above it. */
	public function wanted(memoryBytes:Float):Bool {
		return limitMB > 0 && memoryBytes > limitMB * MB;
	}

	/**
	 * Brings the heap back under the limit: collects first; only if still above, releases areas unused for the
	 * current window and collects again; if still above, releases every area but the current one and collects once
	 * more. `collect` runs a full collection and returns the heap after it; null when too little piled up since the
	 * last one for a collection to be worth its pause, then only the old maps are released. Returns the heap at the end.
	 */
	public function fit(before:Float, collect:Void->Float, where:String):Float {
		var window = WINDOWS[step];
		var start = before;
		var passes = 0;
		if (collect != null) {
			// The heap counts garbage too: collect first, and free maps only if the heap is still above the limit.
			// One collection alone often brings it far down, and maps freed then would only load again.
			var collected = collect();
			passes = 1;
			if (collected <= limit()) {
				gameHoldsMore = false;
				if (collected < limit() - 250 * MB && step > 0)
					step--;
				fits++;
				if (fits <= 3 || fits % 20 == 0)
					ctx.log("memory limit " + limitMB + " MB (" + where + "): " + Math.round(before / MB) + " -> " + Math.round(collected / MB)
						+ " MB heap after a collection, under the limit, no maps freed");
				return collected;
			}
			before = collected;
		}
		var count = trim(window);
		var areas = lastAreas.copy();
		if (collect == null) {
			// Less than 100 MB to free right now: the maps go, the game's own collections take their memory back.
			if (count > 0)
				ctx.log("memory limit " + limitMB + " MB (" + where + "): " + Math.round(before / MB) + " MB heap, released " + count
					+ " map libraries (" + areas.join(", ") + "), no collection (less than 100 MB to free)");
			return before;
		}
		var after = before;
		if (count > 0) {
			after = collect();
			passes++;
		}
		if (after > limit() && window > 0 && !gameHoldsMore) {
			// Not enough: go straight to "everything but the current area" now, and start shorter next time.
			step = Std.int(Math.min(step + 1, WINDOWS.length - 1));
			var more = trim(0);
			if (more > 0) {
				count += more;
				for (area in lastAreas)
					if (areas.indexOf(area) < 0)
						areas.push(area);
				after = collect();
				passes++;
			}
		} else if (after < limit() - 250 * MB && step > 0) {
			step--;
		}
		if (after > limit() && step > 0 && !gameHoldsMore) {
			// Even with old maps gone the game holds more than the limit itself: freeing more maps would only make
			// each new dungeon load its area again (a 300-800 MB burst while loading) without getting under the
			// limit. Back to the long window until memory after a collection is under the limit again.
			gameHoldsMore = true;
			step = 0;
			ctx.log("memory limit: the game itself holds more than " + limitMB + " MB; only maps unused for " + WINDOWS[0]
				+ " floors are freed now, so maps are not loaded again and again");
		} else if (after <= limit())
			gameHoldsMore = false;
		fits++;
		var over = after > limit();
		if (count > 0 || fits <= 3 || fits % 20 == 0 || (over && !overReported))
			ctx.log("memory limit " + limitMB + " MB (" + where + "): " + Math.round(start / MB) + " -> " + Math.round(after / MB) + " MB heap"
				+ (count > 0 ? ", released " + count + " map libraries (" + areas.join(", ") + ")" : ", no old maps to free")
				+ ", " + passes + " collection(s), next window " + WINDOWS[step] + " floors");
		if (over && !overReported) {
			overReported = true;
			ctx.log("memory limit: still above " + limitMB + " MB with only the current map kept; the rest is what the game itself holds (heroes, effects, menus). Choose a higher limit.");
		}
		return after;
	}

	/** Releases the art of areas unused for `window` floors (never the current/requested one); returns the count. */
	function trim(window:Int):Int {
		var count = 0;
		lastAreas = [];
		try {
			var facade = ctx.core.facade;
			var loading = facade == null ? null : facade.assetLoadingComponent;
			var repository = facade == null ? null : facade.assetRepository;
			if (loading == null || repository == null)
				return 0;
			var generation = loading.floorGeneration;
			var lastUsed:Dynamic = @:privateAccess loading.mKeyLastUsed;
			var current = loading.currentFloorBiome;
			var requested = loading.requestedFloorBiome;
			var libraries:haxe.ds.StringMap<openfl.utils.AssetLibrary> = @:privateAccess brain.assetRepository.SwfAsset.sLoadedPreprocessedLibraries;
			if (lastUsed == null || libraries == null)
				return 0;
			var drop:Array<String> = [];
			var areas:Array<String> = [];
			for (id in libraries.keys()) {
				var area = areaOf(id);
				if (area == null || area == current || area == requested)
					continue;
				if (used(lastUsed, area) >= generation - window)
					continue;
				drop.push(id);
				if (areas.indexOf(area) < 0)
					areas.push(area);
			}
			if (drop.length == 0)
				return 0;
			lastAreas = areas;
			dropCachedAssets(repository, drop);
			for (id in drop) {
				// Out of the shared registry first: if that fails nothing else is touched, and the game keeps finding
				// the library as before.
				lime.utils.Assets.removeLibrary(id, false);
				var library = libraries.get(id);
				libraries.remove(id);
				if (library != null)
					library.unload();
				count++;
			}
			released += count;
		} catch (error:Dynamic) {
			if (!reported) {
				reported = true;
				ctx.log("cache trim could not run: " + Std.string(error));
			}
		}
		return count;
	}

	/**
	 * The area of a dungeon art library from its id, e.g. "..._environments_castle_ground_castle_arena_db_grd_castle_arena_library_swf"
	 * -> "castle_arena"; null for anything that is not a castle/jurassic/nordic ground or prop library.
	 */
	static function areaOf(id:String):String {
		var marker = "_environments_";
		var at = id.indexOf(marker);
		if (at < 0 || !StringTools.endsWith(id, "_library_swf"))
			return null;
		var rest = id.substr(at + marker.length);
		var family = rest.split("_")[0];
		if (AREAS.indexOf(family) < 0)
			return null;
		// The file part: "..._db_grd_<area>_library_swf" or "..._db_prop_<area>_library_swf".
		var file = rest.lastIndexOf("_db_");
		if (file < 0)
			return null;
		var name = rest.substring(file + 4, rest.length - "_library_swf".length);
		var kind = name.indexOf("_");
		if (kind < 0)
			return null;
		var area = name.substr(kind + 1);
		return StringTools.startsWith(area, family + "_") ? area : null;
	}

	/** The latest floor generation that used an area, its own key or as borrowed props. */
	static function used(lastUsed:Dynamic, area:String):Float {
		var latest = -1.0;
		for (key in [area, "props:" + area, "prop:" + area]) {
			var value:Dynamic = Reflect.field(lastUsed, key);
			if (value != null && Std.isOfType(value, Float)) {
				var n:Float = value;
				if (n > latest)
					latest = n;
			}
		}
		return latest;
	}

	/** Drops the cached SwfAsset entries that hold the released libraries, through the game's own removal. */
	static function dropCachedAssets(repository:brain.assetRepository.AssetRepository, ids:Array<String>):Void {
		var cache = @:privateAccess brain.assetRepository.AssetRepository.mAssetCache.mCachedAssets;
		var found:Array<brain.assetRepository.Asset> = [];
		var iterator:collections.IMapIterator = cast cache.iterator();
		while (iterator.hasNext()) {
			iterator.next();
			var value:Dynamic = iterator.current;
			if (!Std.isOfType(value, brain.assetRepository.SwfAsset))
				continue;
			var swf:brain.assetRepository.SwfAsset = cast value;
			if (ids.indexOf(@:privateAccess swf.mPreprocessedLibraryName) >= 0)
				found.push(swf);
		}
		for (asset in found)
			repository.removeFromCache(asset);
	}
}
