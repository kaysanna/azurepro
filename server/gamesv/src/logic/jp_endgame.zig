const std = @import("std");
const pb = @import("proto").pb;
const campaign = @import("jp_campaign.zig");
const logic = @import("../logic.zig");

const catalog = @import("jp_endgame_catalog.zig");
pub const rotation_id = catalog.rotation_id;
pub const first_level: u32 = catalog.rows[0].level;
pub const level_count = catalog.rows.len;
pub const Stage = struct { light_point_id: u32, entry: campaign.Entry };
pub const BuffSet = struct {
    heroes: u32,
    monsters: u32,
    choices: [3]u32,
    elements: [3]u32,

    pub fn heroBuff(set: *const BuffSet, choice: u32) ?u32 {
        for (set.choices, set.elements) |row, element| if (row == choice) return element;
        return null;
    }
};
pub const stages = catalog.stages;

pub fn hasLevel(level: u32) bool {
    return level >= first_level and level < first_level + level_count;
}

pub fn halves(level: u32) *const [2]Stage {
    return stages[(level - first_level) * 2 ..][0..2];
}

pub fn buffs(level: u32) *const BuffSet {
    return &catalog.buff_sets[catalog.floor_buffs[level - first_level]];
}

const hero_effect_count = catalog.buff_sets.len * 4;

pub fn otherHeroEffects(keep: []const u32, buffer: *[hero_effect_count]u32) []u32 {
    var count: usize = 0;
    for (&catalog.buff_sets) |*set| {
        for ([_]u32{set.heroes} ++ set.elements) |effect| {
            if (std.mem.findScalar(u32, keep, effect) != null) continue;
            buffer[count] = effect;
            count += 1;
        }
    }
    return buffer[0..count];
}

pub fn endTime(now_seconds: i64) u32 {
    const month = 30 * 24 * 60 * 60;
    return @max(catalog.end_time, std.math.lossyCast(u32, now_seconds + month));
}

pub fn findDungeon(id: u32) ?*const campaign.Entry {
    for (&stages) |*stage| if (stage.entry.dungeon_id == id) return &stage.entry;
    return null;
}

pub fn isEndgame(entry: *const campaign.Entry) bool {
    return entry.mode == .abyss;
}

pub fn lightPoint(entry: *const campaign.Entry) u32 {
    for (&stages) |*stage| if (stage.entry.dungeon_id == entry.dungeon_id) return stage.light_point_id;
    return 0;
}

pub fn lightState(player_id: u32, entry: *const campaign.Entry, complete: bool, objects: *[1]pb.WorldObj) pb.WorldMapNotify {
    var lights: std.ArrayList(pb.WorldObj) = .initBuffer(objects);
    lights.appendAssumeCapacity(.{ .obj_id = lightPoint(entry), .active = !complete, .complete = complete });
    return .{
        .cmd = @intFromEnum(pb.WorldMapCmdType.WMCT_INTERACT),
        .creator_id = player_id,
        .map_id = entry.map_id,
        .player_id = player_id,
        .notify_id = player_id,
        .map_info = .{
            .creator_id = player_id,
            .map_id = entry.map_id,
            .objs = lights,
        },
    };
}

pub fn campaignClock(now_ms: u64, paused_ms: u64, paused: bool) pb.SCPausableClockSync {
    return .{
        .name = "campaign",
        .sync_time_ms = now_ms,
        .now_ms = @intCast(now_ms -| paused_ms),
        .total_paused_ms = @intCast(paused_ms),
        .paused = paused,
    };
}

pub fn acceptsControlGroup(kind: ?u32, in_endgame: bool) bool {
    return kind == 1 or (in_endgame and kind == 7);
}

pub const Team = struct {
    party: logic.PlayerStore.Lineup.Formation.Heros = @splat(.empty),
    pets: @import("jp_endgame_loadout.zig").PetGuids = @splat(0),
    control: u64 = 0,
    buff_id: u32 = 0,
};

pub const Session = struct {
    level: ?u32 = null,
    teams: [2]Team = .{ .{}, .{} },
    team_index: usize = 0,
    elapsed_seconds: u32 = 0,
    deaths: u32 = 0,
    half_seconds: [2]?u32 = .{ null, null },
    half_deaths: [2]u32 = .{ 0, 0 },
    hero_hp: [2][3]u32 = @splat(@splat(10000)),
    pet_hp: [2][3]u32 = @splat(@splat(10000)),

    pub fn retryHalf(self: *Session) void {
        self.half_seconds[self.team_index] = null;
        self.half_deaths[self.team_index] = 0;
        self.hero_hp[self.team_index] = @splat(10000);
        self.pet_hp[self.team_index] = @splat(10000);
        self.recount();
    }

    pub fn settleHalf(self: *Session, seconds: u32, deaths: u32) void {
        self.half_seconds[self.team_index] = seconds;
        self.half_deaths[self.team_index] = deaths;
        self.recount();
    }

    fn recount(self: *Session) void {
        self.elapsed_seconds = (self.half_seconds[0] orelse 0) + (self.half_seconds[1] orelse 0);
        self.deaths = self.half_deaths[0] + self.half_deaths[1];
    }

    pub fn entry(self: *const Session) *const campaign.Entry {
        return &halves(self.level.?)[self.team_index].entry;
    }

    pub fn stars(seconds: u32) u32 {
        return @import("jp_endgame_rewards.zig").stars(seconds);
    }
};
