const tables = @import("../tables.zig");
const World = @import("PlayerStore/World.zig");
const HeroId = @import("PlayerStore/Hero.zig").ID;

const home_dorm_world_type = 21;

pub fn isRoom(map_id: u32) bool {
    const city = tables.world_city.getById(map_id) orelse return false;
    return city.type == home_dorm_world_type;
}

pub const Session = struct {
    room: ?Room = null,
    night: bool = false,

    pub const Room = struct {
        hero: HeroId,
        map: World.Map,
    };

    pub fn roomWith(session: *const Session, hero: HeroId, item: u32) ?u32 {
        const index = tables.home_dorm_scene.indexOf(@intFromEnum(hero)) orelse return null;
        const entry = &tables.home_dorm_scene.list[index];
        if (!entry.can_enter) return null;
        return entry.roomFor(item, session.night);
    }

    pub fn enter(session: *Session, hero: HeroId, room: u32) error{NoBirthPoint}!void {
        const birth = tables.world_borthpos.queryCityBirthPos(room) orelse return error.NoBirthPoint;
        session.room = .{ .hero = hero, .map = .initByBorthPos(&birth) };
    }
};
