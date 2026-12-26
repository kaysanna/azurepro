const std = @import("std");
const proto = @import("proto");
const World = @import("PlayerStore/World.zig");

pub const Entry = struct {
    mode: Mode = .standalone,
    door_id: u32,
    order: u32,
    dungeon_id: u32,
    scene_id: u32,
    map_id: u32,
    entry_point_id: u32,
    task_id: ?u32 = null,
    boss_point_id: u32 = 0,
    boss_group_id: u32 = 0,
    boss_pack_id: u32 = 0,
    expected_enemy_level: u32,
    time_limit_seconds: ?u32 = null,
    boss_hp_scale: u32 = 10_000,
    boss_weakness_scale: u32 = 10_000,
    lever_point_id: u32 = 0,
    waves: []const Wave = &.{},
};

pub const Wave = struct {
    point_id: u32,
    group_id: u32,
    pack_ids: []const u32,
    attack_scale: u32,
    hp_scale: u32,
    weakness_scale: u32,
};

pub const Mode = enum { standalone, solo_material, abyss };

pub const entries: []const Entry = if (proto.is_jp) @import("tables/offline_campaigns") else &.{};

pub fn find(door_id: u32, order: u32) ?*const Entry {
    for (entries) |*entry| {
        if (entry.mode == .standalone and entry.door_id == door_id and entry.order == order) return entry;
    }
    return null;
}

pub fn findSoloMaterial(dungeon_id: u32, scene_type: u32) ?*const Entry {
    if (scene_type != 12) return null;
    for (entries) |*entry| {
        if (entry.mode == .solo_material and entry.dungeon_id == dungeon_id) return entry;
    }
    return null;
}

pub fn enemyHpScale(dungeon_id: ?u32, map_id: ?u32, point_id: u32, pack_id: u32) u32 {
    return enemyScale(dungeon_id, map_id, point_id, pack_id, .hp);
}

pub fn enemyWeaknessScale(dungeon_id: ?u32, map_id: ?u32, point_id: u32, pack_id: u32) u32 {
    return enemyScale(dungeon_id, map_id, point_id, pack_id, .weakness);
}

fn enemyScale(dungeon_id: ?u32, map_id: ?u32, point_id: u32, pack_id: u32, property: enum { hp, weakness }) u32 {
    const id = dungeon_id orelse return 10_000;
    const entry = findSoloMaterial(id, 12) orelse @import("jp_endgame.zig").findDungeon(id) orelse return 10_000;
    if (map_id != entry.map_id) return 10_000;
    for (entry.waves) |wave| {
        if (wave.point_id == point_id and std.mem.indexOfScalar(u32, wave.pack_ids, pack_id) != null)
            return if (property == .hp) wave.hp_scale else wave.weakness_scale;
    }
    if (point_id != entry.boss_point_id or pack_id != entry.boss_pack_id) return 10_000;
    return if (property == .hp) entry.boss_hp_scale else entry.boss_weakness_scale;
}

pub fn canStart(services: *const @import("Services.zig"), player: *const @import("PlayerStore.zig")) bool {
    const session = &services.jp_campaign;
    const hatred = @intFromEnum(services.battle.hatred);
    return session.run == null and !session.returning and services.jp_dorm.room == null and
        player.world.attrs.active_kind == .exploration and
        (hatred == 0 or hatred == std.math.maxInt(u32));
}

pub fn validEncounter(entry: *const Entry, config: *const @import("../Assets.zig").WorldMaps.Entry) bool {
    if (entry.waves.len != 0) {
        if (entry.waves.len != 2 and entry.mode != .abyss) return false;
        const lever = config.getPoint(if (entry.mode == .abyss) @import("jp_endgame.zig").lightPoint(entry) else entry.lever_point_id) orelse return false;
        if (lever.config.spawner_id != 6021401) return false;
        for (entry.waves) |wave| {
            if (wave.pack_ids.len == 0 or wave.pack_ids.len > 32 or
                !validGroup(entry, config, wave.point_id, wave.group_id, wave.pack_ids)) return false;
        }
        return true;
    }
    return validGroup(entry, config, entry.boss_point_id, entry.boss_group_id, &.{entry.boss_pack_id});
}

fn validGroup(entry: *const Entry, config: *const @import("../Assets.zig").WorldMaps.Entry, point_id: u32, group_id: u32, pack_ids: []const u32) bool {
    const tables = @import("../tables.zig");
    const point = config.getPoint(point_id) orelse return false;
    if (!point.config.isMonsterSpawner() or point.config.expand_id != group_id) return false;
    const group = tables.world_enemy_group.getById(group_id) orelse return false;
    if (!std.mem.eql(u32, group.enemy_list, pack_ids)) return false;
    for (pack_ids) |id| {
        const pack = tables.enemy_pack.getById(id) orelse return false;
        const level = @import("../logic.zig").world_difficulty.resolveEnemyLevel(&pack, .{
            .dungeon = .{ .instance_id = entry.dungeon_id },
        }) catch return false;
        if (level.source != .dungeon or level.level != entry.expected_enemy_level) return false;
    }
    return true;
}

pub fn isCampaignMap(map_id: u32) bool {
    for (entries) |entry| {
        if (entry.map_id == map_id) return true;
    }
    return false;
}

pub const Session = struct {
    run: ?Run = null,
    next_instance_id: u32 = 1,
    returning: bool = false,

    pub const Run = struct {
        pub const Outcome = enum { victory, defeat };

        entry: *const Entry,
        instance_id: u32,
        started_at_ms: u64,
        map: World.Map,
        entered: bool = false,
        boss_defeated: bool = false,
        endgame_control: ?u64 = null,
        endgame_party: ?@import("PlayerStore/Lineup.zig").Formation.Heros = null,
        endgame_pets: ?@import("jp_endgame_loadout.zig").PetGuids = null,
        light_complete: bool = false,
        scene_ready: bool = false,
        real_start_seconds: ?u32 = null,
        battle_started_ms: ?u64 = null,
        endgame_time_limit_seconds: ?u32 = null,
        current_wave: usize = 0,
        published_wave: ?usize = null,
        reported_wave_count: usize = 0,
        defeated_wave_slots: u32 = 0,
        outcome: ?Outcome = null,
        settled_at_ms: ?u64 = null,

        pub fn markReady(self: *Run) bool {
            if (self.scene_ready) return false;
            self.scene_ready = true;
            return true;
        }

        pub fn acceptsStart(self: *const Run) bool {
            return self.entered and self.scene_ready and self.outcome == null;
        }

        pub fn completeLight(self: *Run) bool {
            if (!self.acceptsStart() or self.light_complete) return false;
            self.light_complete = true;
            return true;
        }

        pub fn startsAtSeconds(self: *const Run) u32 {
            return @intCast(self.started_at_ms / 1000);
        }

        pub fn deadline(self: *const Run) ?u64 {
            const seconds = self.endgame_time_limit_seconds orelse self.entry.time_limit_seconds orelse return null;
            const origin_ms = if (@import("jp_endgame.zig").isEndgame(self.entry))
                self.battle_started_ms orelse return null
            else
                self.started_at_ms;
            return origin_ms +| @as(u64, seconds) * 1000;
        }

        pub fn materialOutcome(self: *const Run, now_ms: u64, party_defeated: bool) ?Outcome {
            if (self.entry.mode != .solo_material or !self.entered or self.outcome != null) return null;
            if (self.deadline()) |end| {
                if (now_ms >= end) return .defeat;
            }
            if (self.boss_defeated) return .victory;
            return if (party_defeated) .defeat else null;
        }

        pub fn observeBossDefeat(self: *Run, battle: *const @import("Services/Battle.zig")) void {
            if (!self.entered or self.boss_defeated or self.outcome != null or battle.dungeon_id != self.entry.dungeon_id) return;
            if (self.entry.mode == .abyss and self.battle_started_ms == null) return;
            if (self.entry.waves.len != 0) {
                const wave = self.entry.waves[self.current_wave];
                const slice = battle.objects.slice();
                for (slice.items(.uuid), slice.items(.hp), slice.items(.state)) |actor, hp, state| {
                    if (state == .free or hp.aliveState() != .dead or !isWaveActor(wave, actor)) continue;
                    self.defeated_wave_slots |= @as(u32, 1) << @intCast(actor.config_id);
                }
                if (@popCount(self.defeated_wave_slots) == wave.pack_ids.len) {
                    self.defeated_wave_slots = 0;
                    self.current_wave += 1;
                    self.boss_defeated = self.current_wave == self.entry.waves.len;
                }
                return;
            }
            const uuid = @import("../logic.zig").Uuid.monster(self.entry.boss_point_id, 0);
            const slice = battle.objects.slice();
            for (slice.items(.uuid), slice.items(.hp)) |candidate, hp| {
                if (candidate.toInt() == uuid.toInt() and hp.aliveState() == .dead) {
                    self.boss_defeated = true;
                    return;
                }
            }
        }

        pub fn acceptsHit(self: *const Run, actor: @import("../logic.zig").Uuid) bool {
            if (self.entry.mode == .abyss and (self.battle_started_ms == null or self.outcome != null)) return false;
            for (self.entry.waves, 0..) |wave, index| {
                if (actor.player_id == wave.point_id and actor.isWorldEnemy()) {
                    return self.entered and self.outcome == null and index == self.current_wave and isWaveActor(wave, actor);
                }
            }
            return true;
        }

        pub fn canResetGroup(self: *Run, group: @import("../logic.zig").Uuid) bool {
            if (group.isTaskMonster()) return true;
            if (self.entry.waves.len == 0)
                return !self.boss_defeated or group.player_id != self.entry.boss_point_id;
            for (self.entry.waves[0..self.current_wave]) |wave| {
                if (group.player_id == wave.point_id) return false;
            }
            if (self.current_wave < self.entry.waves.len and
                group.player_id == self.entry.waves[self.current_wave].point_id)
                self.defeated_wave_slots = 0;
            return true;
        }

        fn isWaveActor(wave: Wave, actor: @import("../logic.zig").Uuid) bool {
            return actor.object_type.toFightObjType() == @import("../logic.zig").monster_type and
                actor.player_id == wave.point_id and actor.config_id < wave.pack_ids.len;
        }
    };

    pub fn start(self: *Session, entry: *const Entry, map: World.Map, now_ms: u64) void {
        self.run = .{ .entry = entry, .instance_id = self.next_instance_id, .started_at_ms = now_ms, .map = map };
        self.next_instance_id +%= 1;
        if (self.next_instance_id == 0) self.next_instance_id = 1;
    }
};
