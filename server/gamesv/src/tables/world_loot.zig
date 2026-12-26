const WorldProgress = @import("../logic/PlayerStore/WorldProgress.zig");

pub const Entry = struct {
    spawner_id: u32,
    kind: enum { simple, chest },
    interact_ids: []const u32,
    reward: WorldProgress.Reward,
};

pub const list: []const Entry = @import("tables/world_loot");

pub fn getBySpawner(spawner_id: u32) ?Entry {
    for (list) |entry| {
        if (entry.spawner_id == spawner_id) return entry;
    }
    return null;
}

pub fn resolveSimple(spawner_id: u32) ?WorldProgress.Reward {
    const entry = getBySpawner(spawner_id) orelse return null;
    return if (entry.kind == .simple) entry.reward else null;
}
