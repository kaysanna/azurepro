pub fn forms(sex: Sex) [2]u32 {
    return switch (sex) {
        .female => .{ tables.game.avatar_hero_id_female, 199012 },
        .male => .{ tables.game.avatar_hero_id_male, 199011 },
    };
}

pub fn isForm(id: u32) bool {
    inline for (.{ Sex.female, Sex.male }) |sex|
        if (std.mem.findScalar(u32, &forms(sex), id) != null) return true;
    return false;
}

pub fn owns(player: *const PlayerStore, id: HeroId) bool {
    return std.mem.findScalar(u32, &forms(player.basic_info.sex), @intFromEnum(id)) != null and
        player.hero.item_map.contains(id);
}

pub fn active(player: *const PlayerStore) HeroId {
    const group = player.lineup.group_map.get(.world).?;
    if (inParty(player, group.formation_heros[group.cur_formation])) |id| return id;
    for (group.formation_heros) |heroes| if (inParty(player, heroes)) |id| return id;
    return @enumFromInt(forms(player.basic_info.sex)[0]);
}

fn inParty(player: *const PlayerStore, heroes: Formation.Heros) ?HeroId {
    for (heroes) |position| {
        const id = position.toHeroId() orelse continue;
        if (owns(player, id)) return id;
    }
    return null;
}

pub fn replace(group: *Group, sex: Sex, next: HeroId) void {
    const target: Formation.HeroPos = .fromHeroId(next);
    for (&group.formation_heros, &group.formation_controls) |*heroes, *control| {
        var placed = false;
        for (heroes) |*position| {
            if (!isOwnForm(sex, position.*)) continue;
            position.* = if (placed) .empty else target;
            placed = true;
        }
        if (isOwnForm(sex, control.*)) control.* = target;
    }
}

fn isOwnForm(sex: Sex, position: Formation.HeroPos) bool {
    return std.mem.findScalar(u32, &forms(sex), @intFromEnum(position)) != null;
}

const std = @import("std");
const tables = @import("../tables.zig");
const PlayerStore = @import("PlayerStore.zig");
const Sex = @FieldType(PlayerStore.BasicInfo, "sex");
const HeroId = PlayerStore.Hero.ID;
const Group = PlayerStore.Lineup.Group;
const Formation = PlayerStore.Lineup.Formation;
