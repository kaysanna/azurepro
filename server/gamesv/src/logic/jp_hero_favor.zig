const std = @import("std");
const data = @import("jp_hero_favor_data.zig");
const logic = @import("../logic.zig");
const tables = @import("../tables.zig");
const attrs = @import("big_world.zig");

pub const max_level: u8 = data.experience.len - 1;

pub const State = struct {
    level: u8 = 1,
    exp: u32 = 0,

    pub fn valid(self: State) bool {
        if (self.level > max_level) return false;
        if (self.level == max_level) return self.exp == 0;
        return self.exp < data.experience[self.level];
    }
};

pub fn supports(hero_id: u32) bool {
    return @import("proto").is_jp and std.enums.fromInt(tables.hero.Id, hero_id) != null and
        std.mem.indexOfScalar(u32, &data.heroes, hero_id) != null;
}

pub fn expToNext(level: u8) ?u32 {
    if (level > max_level) return null;
    return data.experience[level];
}

pub fn appendHeroFavorAttributes(player: *const logic.PlayerStore, id: tables.hero.Id, out: *attrs.Attributes) void {
    if (!supports(@intFromEnum(id))) return;
    const favor = player.world_progress.heroFavor(logic.Uuid.hero(player.id, id));
    for (data.attributes) |bonus| {
        if (bonus.level > favor.level) break;
        const key: attrs.EBattlePropertyType = @enumFromInt(bonus.id);
        out.put(key, (out.get(key) orelse 0) + bonus.value);
    }
}
