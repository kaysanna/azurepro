pub const SaveError = Io.Cancelable || Allocator.Error || error{
    InputOutput,
    SaveChangedExternally,
    SaveTooLarge,
};

pub const Part = enum {
    basic_info,
    heroes,
    hero_skins,
    wardrobe,
    world_map,
    world_attrs,
    world_progress,
    world_difficulty,
    formation,
    formation_pets,
    kibo_arena,
    anima,
    gear,
    pets,
    pet_roulette,
};

pub fn saveParts(io: Io, player_store: *const PlayerStore, parts: []const Part) SaveError!void {
    try io.checkCancel();
    var batch: store.backend.Batch = .init();
    defer batch.deinit();
    for (parts) |part| stage(&batch, player_store, part) catch |err| return saveError(err);
    try stageCommit(&batch, io);
}

pub fn isInitialized(io: Io, id: PlayerStore.ID) Io.Cancelable!bool {
    var path_buffer: [max_path_bytes]u8 = undefined;
    const path = playerPath(&path_buffer, id, "basicinfo");
    return store.backend.contains(io, path);
}

fn playerPath(buffer: []u8, id: PlayerStore.ID, file: []const u8) []const u8 {
    return std.fmt.bufPrint(buffer, "player/by-id/{d}/{s}", .{ id.toInt(), file }) catch unreachable;
}

fn stage(batch: *store.backend.Batch, player_store: *const PlayerStore, part: Part) !void {
    var buffer: [max_path_bytes]u8 = undefined;
    const id = player_store.id;
    switch (part) {
        .basic_info => try store.stageAttrset(PlayerStore.BasicInfo, batch, playerPath(&buffer, id, "basicinfo"), &player_store.basic_info),
        .heroes => {
            const Hero = PlayerStore.Hero;
            var legacy: std.EnumMap(Hero.ID, Hero.LegacyItem) = .init(.{});
            var items = @constCast(&player_store.hero.item_map).iterator();
            while (items.next()) |entry| {
                var item: Hero.LegacyItem = undefined;
                inline for (std.meta.fields(Hero.LegacyItem)) |field|
                    @field(item, field.name) = @field(entry.value.*, field.name);
                legacy.put(entry.key, item);
            }
            try store.stageEnumMap(Hero.ID, Hero.LegacyItem, batch, playerPath(&buffer, id, "herotab.tsv"), &legacy);
        },
        .hero_skins => try store.stageEnumMap(PlayerStore.Hero.SkinMap.Key, PlayerStore.Hero.SkinMap.Value, batch, playerPath(&buffer, id, "heroskintab.tsv"), &player_store.hero.skin_map),
        .wardrobe => try batch.put(playerPath(&buffer, id, "clothes.bin"), player_store.wardrobe.clothes),
        .world_map => try store.stageEnumMap(PlayerStore.World.Maps.Key, PlayerStore.World.Maps.Value, batch, playerPath(&buffer, id, "worldmaptab.tsv"), &player_store.world.maps),
        .world_attrs => try store.stageAttrset(PlayerStore.World.Attrs, batch, playerPath(&buffer, id, "worldattrs"), &player_store.world.attrs),
        .world_progress => try stageWorldProgress(batch, id, &player_store.world_progress),
        .world_difficulty => try stageWorldDifficulty(batch, id, &player_store.world.difficulties),
        .kibo_arena => {
            const allocator = batch.staged.arena.allocator();
            const bytes = try std.json.Stringify.valueAlloc(allocator, player_store.kibo_arena.data, .{});
            try batch.put(playerPath(&buffer, id, "kibo-arena.json"), bytes);
        },
        .formation_pets => {
            const allocator = batch.staged.arena.allocator();
            const bytes = try std.json.Stringify.valueAlloc(allocator, player_store.formation_pets.data, .{});
            try batch.put(playerPath(&buffer, id, "formation-pets.json"), bytes);
        },
        .formation => try store.stageEnumMap(PlayerStore.Lineup.GroupMap.Key, PlayerStore.Lineup.GroupMap.Value, batch, playerPath(&buffer, id, "lineuptab.tsv"), &player_store.lineup.group_map),
        .anima => try store.stageAutoArrayHashMap(u32, PlayerStore.SoulEssence.Item, batch, playerPath(&buffer, id, "soulessencetab.tsv"), &player_store.soul_essence.item_map),
        .gear => try store.stageAutoArrayHashMap(u32, PlayerStore.Gear.Item, batch, playerPath(&buffer, id, "geartab.tsv"), &player_store.gear.item_map),
        .pets => try store.stageAutoArrayHashMap(PlayerStore.Pet.ID, PlayerStore.Pet.Item, batch, playerPath(&buffer, id, "pettab.tsv"), &player_store.pet.item_map),
        .pet_roulette => try store.stageEnumMap(PlayerStore.Pet.RouletteMap.Key, PlayerStore.Pet.RouletteMap.Value, batch, playerPath(&buffer, id, "petroulettetab.tsv"), &player_store.pet.roulette_map),
    }
}

fn stageWorldProgress(batch: *store.backend.Batch, id: PlayerStore.ID, progress: *const PlayerStore.WorldProgress) !void {
    var buffer: [max_path_bytes]u8 = undefined;
    try store.stageAutoArrayHashMap(u64, PlayerStore.WorldProgress.Entry, batch, playerPath(&buffer, id, "worldprogresstab.tsv"), &progress.entries);
}

fn stageWorldDifficulty(batch: *store.backend.Batch, id: PlayerStore.ID, difficulties: *const PlayerStore.World.Difficulties) !void {
    if (comptime !@import("proto").is_jp) return;
    var buffer: [max_path_bytes]u8 = undefined;
    try store.stageAutoArrayHashMap(u32, PlayerStore.World.Difficulty, batch, playerPath(&buffer, id, "worlddifficulty.tsv"), difficulties);
}

fn stageCommit(batch: *store.backend.Batch, io: Io) SaveError!void {
    batch.commit(io) catch |err| return saveError(err);
}

fn saveError(err: anyerror) SaveError {
    return switch (err) {
        error.Canceled => error.Canceled,
        error.OutOfMemory => error.OutOfMemory,
        error.SaveChangedExternally => error.SaveChangedExternally,
        error.SaveTooLarge => error.SaveTooLarge,
        else => error.InputOutput,
    };
}

pub fn saveWorldProgressValue(io: Io, id: PlayerStore.ID, progress: *const PlayerStore.WorldProgress) SaveError!void {
    try io.checkCancel();
    var batch: store.backend.Batch = .init();
    defer batch.deinit();
    stageWorldProgress(&batch, id, progress) catch |err| return saveError(err);
    try stageCommit(&batch, io);
}

pub fn saveWorldDifficultyValue(io: Io, id: PlayerStore.ID, difficulties: *const PlayerStore.World.Difficulties) SaveError!void {
    try io.checkCancel();
    var batch: store.backend.Batch = .init();
    defer batch.deinit();
    stageWorldDifficulty(&batch, id, difficulties) catch |err| return saveError(err);
    try stageCommit(&batch, io);
}

pub fn saveHeroTable(io: Io, player: *const PlayerStore) SaveError!void {
    try saveParts(io, player, &.{.heroes});
}

pub fn saveHeroSkinTable(io: Io, player: *const PlayerStore) SaveError!void {
    try saveParts(io, player, &.{.hero_skins});
}

pub fn saveWardrobe(io: Io, player: *const PlayerStore) SaveError!void {
    try saveParts(io, player, &.{.wardrobe});
}

pub fn saveWorldMapTable(io: Io, player: *const PlayerStore) SaveError!void {
    try saveParts(io, player, &.{.world_map});
}

pub fn saveWorldAttributes(io: Io, player: *const PlayerStore) SaveError!void {
    try saveParts(io, player, &.{.world_attrs});
}

pub fn saveFormationTable(io: Io, player: *const PlayerStore) SaveError!void {
    try saveParts(io, player, &.{.formation});
}

pub fn saveSoulEssenceTable(io: Io, player: *const PlayerStore) SaveError!void {
    try saveParts(io, player, &.{.anima});
}

pub fn savePetTable(io: Io, player: *const PlayerStore) SaveError!void {
    try saveParts(io, player, &.{.pets});
}

pub fn saveGearTable(io: Io, player: *const PlayerStore) SaveError!void {
    try saveParts(io, player, &.{.gear});
}

pub fn savePetRouletteTable(io: Io, player: *const PlayerStore) SaveError!void {
    try saveParts(io, player, &.{.pet_roulette});
}

pub fn saveWorldProgressTable(io: Io, player: *const PlayerStore) SaveError!void {
    try saveParts(io, player, &.{.world_progress});
}

pub fn saveWorldDifficultyTable(io: Io, player: *const PlayerStore) SaveError!void {
    try saveParts(io, player, &.{.world_difficulty});
}

pub const LoadError = store.LoadAttrsetError || SaveError;

pub fn createStarter(gpa: Allocator, io: Io, out: *PlayerStore) LoadError!void {
    const prefix = "player/by-id/1/";
    {
        var starter = @import("Container.zig").decode(gpa, @embedFile("starter_save")) catch |err| return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.InvalidFormat,
        };
        defer starter.deinit();
        var batch: store.backend.Batch = .init();
        defer batch.deinit();
        var records = starter.records.iterator();
        while (records.next()) |record| {
            if (!std.mem.startsWith(u8, record.key_ptr.*, prefix)) continue;
            var buffer: [max_path_bytes]u8 = undefined;
            batch.put(playerPath(&buffer, out.id, record.key_ptr.*[prefix.len..]), record.value_ptr.*) catch |err| return saveError(err);
        }
        try stageCommit(&batch, io);
    }
    try loadAll(gpa, io, out);
    if (out.id.toInt() == 1) return;
    for (out.gear.item_map.values()) |*item| {
        if (item.hero_id == 0) continue;
        var uuid: logic.Uuid = .fromInt(item.hero_id);
        uuid.player_id = out.id.toInt();
        item.hero_id = uuid.toInt();
    }
    try saveParts(io, out, &.{.gear});
}

pub fn loadAll(
    gpa: Allocator,
    io: Io,
    out: *PlayerStore,
) LoadError!void {
    const loadFns = .{
        loadBasicInfo,
        loadHeroTable,
        loadHeroSkinTable,
        loadWardrobe,
        loadLineupTable,
        loadFormationPets,
        loadKiboArena,
        loadWorldAttributes,
        loadWorldProgressTable,
        loadWorldDifficultyTable,
        loadWorldMapTable,
        loadSoulEssenceTable,
        loadGearTable,
        loadPetTable,
        loadPetRoulette,
    };

    const Result = union(enum) {
        load: LoadError!void,
    };

    var buffer: [loadFns.len]Result = undefined;
    var select: Io.Select(Result) = .init(io, &buffer);

    defer select.cancelDiscard();
    var outstanding = loadFns.len;

    inline for (loadFns) |loadFn|
        select.async(.load, loadFn, .{ gpa, io, out });

    while (outstanding != 0) : (outstanding -= 1) {
        switch (try select.await()) {
            .load => |result| try result,
        }
    }
    PlayerStore.FormationPets.ensure(out);
    const repaired_pets = @import("../logic/jp_pet_presentation.zig").sanitize(out);
    if (PlayerStore.FormationPets.sanitize(out)) try saveParts(io, out, &.{.formation_pets});
    out.kibo_arena.validate(out) catch return error.InvalidFormat;
    if (comptime @import("proto").is_jp) try loadHeroGrades(gpa, io, out);
    if (repaired_pets) try saveParts(io, out, &.{ .heroes, .pets, .pet_roulette, .kibo_arena });
}

fn loadHeroGrades(gpa: Allocator, io: Io, player: *PlayerStore) LoadError!void {
    const Hero = PlayerStore.Hero;
    for (player.world_progress.entries.keys()) |key| {
        if (key > std.math.maxInt(u32)) continue;
        const id = std.enums.fromInt(Hero.ID, key) orelse return error.InvalidFormat;
        if (!player.hero.item_map.contains(id)) return error.InvalidFormat;
    }

    var migrated = false;
    var it = player.hero.item_map.iterator();
    while (it.next()) |entry| {
        const id = @intFromEnum(entry.key);
        if (player.world_progress.heroGrade(id)) |grade| {
            entry.value.grade = grade;
        } else if (entry.value.grade != .zero) {
            player.world_progress.setHeroGrade(gpa, id, entry.value.grade) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.InvalidGrade => return error.InvalidFormat,
            };
            migrated = true;
        }
        if (player.world_progress.heroGrade(id) != null) {
            const maximum = logic.big_world.getHeroMaxHp(player, entry.key);
            if (entry.value.hp.toInt() > maximum) entry.value.hp = @enumFromInt(maximum);
        }
    }
    if (migrated) try saveWorldProgressTable(io, player);
}

fn loadBasicInfo(
    gpa: Allocator,
    io: Io,
    out: *PlayerStore,
) LoadError!void {
    _ = gpa;

    const id = out.id.toInt();
    var path_buf: [max_path_bytes]u8 = undefined;

    const path = std.fmt.bufPrint(&path_buf, "player/by-id/{d}/basicinfo", .{id}) catch unreachable;
    try store.loadAttrset(PlayerStore.BasicInfo, io, path, &out.basic_info);
}

fn loadHeroTable(
    gpa: Allocator,
    io: Io,
    out: *PlayerStore,
) LoadError!void {
    _ = gpa;

    const id = out.id.toInt();
    var path_buf: [max_path_bytes]u8 = undefined;

    const path = std.fmt.bufPrint(&path_buf, "player/by-id/{d}/herotab.tsv", .{id}) catch unreachable;

    const Hero = PlayerStore.Hero;
    try store.loadEnumMap(Hero.ID, Hero.Item, io, path, &out.hero.item_map);
    var it = out.hero.item_map.iterator();
    while (it.next()) |entry| {
        if (@import("../logic/jp_hero_grade.zig").parse(@intFromEnum(entry.key), entry.value.grade.toInt()) == null)
            return error.InvalidFormat;
    }
}

fn loadHeroSkinTable(gpa: Allocator, io: Io, out: *PlayerStore) LoadError!void {
    _ = gpa;
    var path_buf: [max_path_bytes]u8 = undefined;
    const path = std.fmt.bufPrint(&path_buf, "player/by-id/{d}/heroskintab.tsv", .{out.id.toInt()}) catch unreachable;
    store.loadEnumMap(PlayerStore.Hero.SkinMap.Key, PlayerStore.Hero.SkinMap.Value, io, path, &out.hero.skin_map) catch |err| switch (err) {
        error.NotFound => {},
        else => return err,
    };
}

fn loadWardrobe(gpa: Allocator, io: Io, out: *PlayerStore) LoadError!void {
    var path_buf: [max_path_bytes]u8 = undefined;
    const path = std.fmt.bufPrint(&path_buf, "player/by-id/{d}/clothes.bin", .{out.id.toInt()}) catch unreachable;
    const bytes = store.backend.read(io, gpa, path) catch |err| switch (err) {
        error.NotFound => return,
        else => |e| return e,
    };
    if (bytes.len > PlayerStore.Wardrobe.max_bytes) {
        gpa.free(bytes);
        return error.InvalidFormat;
    }
    out.wardrobe.replace(gpa, bytes);
}

fn loadKiboArena(gpa: Allocator, io: Io, out: *PlayerStore) LoadError!void {
    var buffer: [max_path_bytes]u8 = undefined;
    const bytes = store.backend.read(io, gpa, playerPath(&buffer, out.id, "kibo-arena.json")) catch |err| switch (err) {
        error.NotFound => return,
        error.Canceled => return error.Canceled,
        error.OutOfMemory => return error.OutOfMemory,
    };
    defer gpa.free(bytes);
    if (bytes.len > 16384) return error.InvalidFormat;
    const parsed = std.json.parseFromSlice(PlayerStore.KiboArena.Data, gpa, bytes, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidFormat,
    };
    defer parsed.deinit();
    out.kibo_arena.data = parsed.value;
}

fn loadFormationPets(gpa: Allocator, io: Io, out: *PlayerStore) LoadError!void {
    var buffer: [max_path_bytes]u8 = undefined;
    const bytes = store.backend.read(io, gpa, playerPath(&buffer, out.id, "formation-pets.json")) catch |err| switch (err) {
        error.NotFound => return,
        error.Canceled => return error.Canceled,
        error.OutOfMemory => return error.OutOfMemory,
    };
    defer gpa.free(bytes);
    if (bytes.len > 4096) return error.InvalidFormat;
    const Stored = struct { pets: []const PlayerStore.FormationPets.Slots };
    const parsed = std.json.parseFromSlice(Stored, gpa, bytes, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidFormat,
    };
    defer parsed.deinit();
    const pets = &out.formation_pets.data.pets;
    if (parsed.value.pets.len > pets.len) return error.InvalidFormat;
    out.formation_pets.data = .{};
    @memcpy(pets[0..parsed.value.pets.len], parsed.value.pets);
    out.formation_pets.loaded = true;
}

fn loadLineupTable(
    gpa: Allocator,
    io: Io,
    out: *PlayerStore,
) LoadError!void {
    _ = gpa;

    const id = out.id.toInt();
    var path_buf: [max_path_bytes]u8 = undefined;

    const path = std.fmt.bufPrint(&path_buf, "player/by-id/{d}/lineuptab.tsv", .{id}) catch unreachable;

    const Lineup = PlayerStore.Lineup;
    store.loadEnumMap(Lineup.Group.Type, Lineup.Group, io, path, &out.lineup.group_map) catch |err| switch (err) {
        error.Outdated => {
            var legacy: std.EnumMap(Lineup.Group.Type, Lineup.Group.Legacy) = .{};
            try store.loadEnumMap(Lineup.Group.Type, Lineup.Group.Legacy, io, path, &legacy);
            out.lineup.group_map = .{};
            var it = legacy.iterator();
            while (it.next()) |entry| out.lineup.group_map.put(entry.key, entry.value.upgrade());
        },
        else => |e| return e,
    };
}

fn loadWorldAttributes(
    gpa: Allocator,
    io: Io,
    out: *PlayerStore,
) LoadError!void {
    _ = gpa;

    const id = out.id.toInt();
    var path_buf: [max_path_bytes]u8 = undefined;

    const path = std.fmt.bufPrint(&path_buf, "player/by-id/{d}/worldattrs", .{id}) catch unreachable;
    try store.loadAttrset(PlayerStore.World.Attrs, io, path, &out.world.attrs);
}

fn loadWorldMapTable(
    gpa: Allocator,
    io: Io,
    out: *PlayerStore,
) LoadError!void {
    _ = gpa;

    const id = out.id.toInt();
    var path_buf: [max_path_bytes]u8 = undefined;

    const path = std.fmt.bufPrint(&path_buf, "player/by-id/{d}/worldmaptab.tsv", .{id}) catch unreachable;
    try store.loadEnumMap(
        PlayerStore.World.Maps.Key,
        PlayerStore.World.Maps.Value,
        io,
        path,
        &out.world.maps,
    );
}

fn loadSoulEssenceTable(
    gpa: Allocator,
    io: Io,
    out: *PlayerStore,
) LoadError!void {
    const id = out.id.toInt();
    var path_buf: [max_path_bytes]u8 = undefined;

    const path = std.fmt.bufPrint(&path_buf, "player/by-id/{d}/soulessencetab.tsv", .{id}) catch unreachable;

    try store.loadAutoArrayHashMap(
        u32,
        PlayerStore.SoulEssence.Item,
        gpa,
        io,
        path,
        &out.soul_essence.item_map,
    );
}

fn loadPetTable(
    gpa: Allocator,
    io: Io,
    out: *PlayerStore,
) LoadError!void {
    const id = out.id.toInt();
    var path_buf: [max_path_bytes]u8 = undefined;

    const path = std.fmt.bufPrint(&path_buf, "player/by-id/{d}/pettab.tsv", .{id}) catch unreachable;

    try store.loadAutoArrayHashMap(
        PlayerStore.Pet.ID,
        PlayerStore.Pet.Item,
        gpa,
        io,
        path,
        &out.pet.item_map,
    );
}

fn loadGearTable(gpa: Allocator, io: Io, out: *PlayerStore) LoadError!void {
    var path_buf: [max_path_bytes]u8 = undefined;
    const path = std.fmt.bufPrint(&path_buf, "player/by-id/{d}/geartab.tsv", .{out.id.toInt()}) catch unreachable;
    store.loadAutoArrayHashMap(u32, PlayerStore.Gear.Item, gpa, io, path, &out.gear.item_map) catch |err| switch (err) {
        error.NotFound => {},
        else => return err,
    };
    for (out.gear.item_map.keys(), out.gear.item_map.values()) |guid, item| {
        if (guid == 0) return error.InvalidFormat;
        PlayerStore.Gear.validateItem(item) catch return error.InvalidFormat;
    }
}

fn loadPetRoulette(
    gpa: Allocator,
    io: Io,
    out: *PlayerStore,
) LoadError!void {
    _ = gpa;

    const id = out.id.toInt();
    var path_buf: [max_path_bytes]u8 = undefined;

    const path = std.fmt.bufPrint(&path_buf, "player/by-id/{d}/petroulettetab.tsv", .{id}) catch unreachable;

    try store.loadEnumMap(
        PlayerStore.Pet.RouletteMap.Key,
        PlayerStore.Pet.RouletteMap.Value,
        io,
        path,
        &out.pet.roulette_map,
    );
}

fn loadWorldProgressTable(gpa: Allocator, io: Io, player: *PlayerStore) LoadError!void {
    var path_buf: [max_path_bytes]u8 = undefined;
    const path = std.fmt.bufPrint(&path_buf, "player/by-id/{d}/worldprogresstab.tsv", .{player.id.toInt()}) catch unreachable;
    store.loadAutoArrayHashMap(u64, PlayerStore.WorldProgress.Entry, gpa, io, path, &player.world_progress.entries) catch |err| switch (err) {
        error.NotFound => {},
        else => return err,
    };
    try player.world_progress.validate();
}

fn loadWorldDifficultyTable(gpa: Allocator, io: Io, player: *PlayerStore) LoadError!void {
    if (comptime !@import("proto").is_jp) return;
    var path_buf: [max_path_bytes]u8 = undefined;
    const path = std.fmt.bufPrint(&path_buf, "player/by-id/{d}/worlddifficulty.tsv", .{player.id.toInt()}) catch unreachable;
    store.loadAutoArrayHashMap(u32, PlayerStore.World.Difficulty, gpa, io, path, &player.world.difficulties) catch |err| switch (err) {
        error.NotFound => {},
        else => return err,
    };
    for (player.world.difficulties.keys(), player.world.difficulties.values()) |map_id, value| {
        if (!logic.world_difficulty.supports(map_id, value.tier)) return error.InvalidFormat;
    }
}

const PlayerStore = logic.PlayerStore;
const max_path_bytes = 128;

const Allocator = std.mem.Allocator;
const Io = std.Io;

const logic = @import("../logic.zig");
const store = @import("../store.zig");
const std = @import("std");
