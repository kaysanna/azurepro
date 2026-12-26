id: ID,
basic_info: BasicInfo,
hero: Hero,
lineup: Lineup,
formation_pets: FormationPets,
kibo_arena: KiboArena,
pet: Pet,
soul_essence: SoulEssence,
gear: Gear,
wardrobe: Wardrobe,
world: World,
world_progress: WorldProgress,
today: u32 = 0,

pub const ID = enum(u32) {
    none = 0,
    _,

    pub fn toInt(id: ID) u32 {
        std.debug.assert(id != .none);
        return @intFromEnum(id);
    }
};

pub const init: PlayerStore = .{
    .id = .none,
    .basic_info = .init,
    .hero = .init,
    .lineup = .init,
    .formation_pets = .{},
    .kibo_arena = .{},
    .pet = .init,
    .soul_essence = .init,
    .gear = .init,
    .wardrobe = .init,
    .world = .init,
    .world_progress = .init,
};

pub fn deinit(data: *PlayerStore, gpa: Allocator) void {
    data.pet.deinit(gpa);
    data.soul_essence.deinit(gpa);
    data.gear.deinit(gpa);
    data.wardrobe.deinit(gpa);
    data.world_progress.deinit(gpa);
    data.world.deinit(gpa);
}

pub const BasicInfo = @import("PlayerStore/BasicInfo.zig");
pub const Hero = @import("PlayerStore/Hero.zig");
pub const Lineup = @import("PlayerStore/Lineup.zig");
pub const FormationPets = @import("PlayerStore/FormationPets.zig");
pub const KiboArena = @import("PlayerStore/KiboArena.zig");
pub const Pet = @import("PlayerStore/Pet.zig");
pub const SoulEssence = @import("PlayerStore/SoulEssence.zig");
pub const Gear = @import("PlayerStore/Gear.zig");
pub const Wardrobe = @import("PlayerStore/Wardrobe.zig");
pub const World = @import("PlayerStore/World.zig");
pub const WorldProgress = @import("PlayerStore/WorldProgress.zig");

const Allocator = std.mem.Allocator;

const std = @import("std");

const PlayerStore = @This();
