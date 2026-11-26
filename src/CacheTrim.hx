package mods.game_booster;

import mods.api.Context;

/**
 * Dungeon art cache trim: the game keeps every dungeon art library it has ever loaded (ground and props of each
 * castle, jurassic and nordic area) for the whole session, about 20-60 MB each once decoded. When memory in use is
 * above the chosen limit, the libraries of areas the game has not used for the last few floors are released, so
 * long farming runs do not need a trip to town to free memory.
 *
 * "Not used" is the game's own record: it stamps every area key (the area, and "props:"/"prop:" + area for props
 * borrowed by other areas) with the floor generation that last needed it. An area is released only when none of
 * its keys was used in the last FLOORS_UNUSED floors and it is not the current or requested floor area. Shared,
 * boss, UI, hero, icon and effect libraries are never touched.
 *
 * Releasing goes through the game's and the library's own paths: the cached SwfAsset entries are dropped with
 * assetRepository.removeFromCache (what the game does for intro movies), the library is unloaded (its class
 * bindings and cached pictures go) and taken out of the library registries. Nothing is destroyed: objects still
 * on screen keep working with what they hold. When the area is needed again the game loads it from disk as on
 * the first visit. Runs only once loading has finished (the same moment as the memory cleanup).
 */
class CacheTrim {
	public static final CHOICES:Array<Dynamic> = [
		{value: "off", label: "Never"},
		{value: "1000", label: "Above 1.0 GB"},
		{value: "1200", label: "Above 1.2 GB"},
		{value: "1400", label: "Above 1.4 GB"},
		{value: "1600", label: "Above 1.6 GB"},
		{value: "1800", label: "Above 1.8 GB"},
		{value: "2000", label: "Above 2.0 GB"}
	];
	static inline final FLOORS_UNUSED = 5;
	static final AREAS = ["castle", "jurassic", "nordic"];

	var ctx:Context;
	var limitMB = 0;
	var reported = false;
	public var released = 0;

	public function new(ctx:Context) {
		this.ctx = ctx;
	}

	public function set(value:String):Void {
		var n = Std.parseInt(value);
		limitMB = n == null ? 0 : n;
	}

	/** True when trimming is on and memory in use is above the limit. */
	public function wanted(memoryBytes:Float):Bool {
		return limitMB > 0 && memoryBytes > limitMB * 1048576.0;
	}

	/** Releases the art of areas unused for a while; returns how many libraries were released. */
	public function trim():Int {
		var count = 0;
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
				if (used(lastUsed, area) >= generation - FLOORS_UNUSED)
					continue;
				drop.push(id);
				if (areas.indexOf(area) < 0)
					areas.push(area);
			}
			if (drop.length == 0)
				return 0;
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
			ctx.log("cache trim: released " + count + " dungeon art libraries of areas unused for " + FLOORS_UNUSED + "+ floors ("
				+ areas.join(", ") + ")");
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
