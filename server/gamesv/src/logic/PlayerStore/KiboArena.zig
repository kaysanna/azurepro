const std = @import("std");
const logic = @import("../../logic.zig");
const proto = @import("proto");
const pb = proto.pb;
const Player = @import("../PlayerStore.zig");
const Arena = @This();
pub const count = 5;
pub const pet_count = 8;
pub const skill_count = 2;
pub const Skill = struct { id: u32 = 0, level: u32 = 1, slot: u32 = 0, kind: u32 = 0 };
pub const Slot = struct { hero: u64 = 0, pets: [pet_count]u64 = @splat(0), skills: [skill_count]Skill = @splat(.{}) };
pub const Data = struct { current: u32 = 1, slots: [count]Slot = @splat(.{}) };
data: Data = .{},
wire: [count][512]u8 = undefined,

pub fn validate(self: *const Arena, player: *const Player) !void {
    if (self.data.current < 1 or self.data.current > count) return error.InvalidSlot;
    for (self.data.slots) |slot| try validateSlot(player, slot);
}
fn validateSlot(player: *const Player, slot: Slot) !void {
    var configs: [pet_count]u32 = @splat(0);
    for (slot.pets, 0..) |guid, index| {
        if (guid == 0) continue;
        if (player.pet.available(@bitCast(guid)) == null) return error.PetNotOwned;
        const config: u32 = @truncate(guid);
        if (std.mem.indexOfScalar(u64, slot.pets[0..index], guid) != null or std.mem.indexOfScalar(u32, configs[0..index], config) != null) return error.DuplicatePet;
        configs[index] = config;
    }
    if (slot.hero != 0) {
        const uuid = logic.Uuid.fromInt(slot.hero);
        const id = std.enums.fromInt(Player.Hero.ID, uuid.config_id) orelse return error.HeroNotOwned;
        if (uuid.player_id != player.id.toInt() or uuid.object_type.toFightObjType() != .FO_Hero or !player.hero.item_map.contains(id)) return error.HeroNotOwned;
    }
    for (slot.skills) |skill| if (skill.id != 0) return error.UnsupportedArenaAbility;
}
pub fn change(self: *Arena, player: *const Player, request: pb.CSChangeKiboDuelGroupInfo) !void {
    if (request.type != 6) return error.InvalidType;
    const group = request.group orelse return error.InvalidSlot;
    const number = group.slot orelse return error.InvalidSlot;
    if (number < 1 or number > count or group.pet_guids.items.len > pet_count or group.hero_skills.items.len > skill_count) return error.InvalidSlot;
    if ((group.duel_id orelse 0) != 0 or (group.index orelse 0) != 0) return error.LockedFormation;
    var slot: Slot = .{ .hero = group.hero orelse 0 };
    for (group.pet_guids.items, 0..) |pet, index| {
        if (pet.is_trial orelse false) return error.TrialNotOwned;
        const guid = pet.id orelse pet.guid orelse 0;
        if (pet.guid) |other| if (other != 0 and other != guid) return error.InvalidPet;
        slot.pets[index] = guid;
    }
    for (group.hero_skills.items, 0..) |skill, index| slot.skills[index] = .{ .id = skill.skill_id orelse 0, .level = skill.skill_lv orelse 1, .slot = skill.skill_slot orelse 0, .kind = skill.type orelse 0 };
    try validateSlot(player, slot);
    self.data.slots[number - 1] = slot;
}
pub fn select(self: *Arena, request: pb.CSSetKiboDuelCurGroup) !void {
    if (request.type != 6) return error.InvalidType;
    const number = request.cur_group orelse return error.InvalidSlot;
    if (number < 1 or number > count) return error.InvalidSlot;
    self.data.current = number;
}
pub fn packet(self: *Arena, index: usize) []const u8 {
    const slot = self.data.slots[index];
    var pets: [pet_count]pb.TrialPet = undefined;
    for (slot.pets, 0..) |guid, i| pets[i] = .{ .id = guid, .is_trial = false };
    var skills: [skill_count]pb.UnitSkillInfo = undefined;
    var count_skills: usize = 0;
    for (slot.skills) |skill| if (skill.id != 0) {
        skills[count_skills] = .{ .skill_id = skill.id, .skill_lv = skill.level, .skill_slot = skill.slot, .type = skill.kind };
        count_skills += 1;
    };
    const group: pb.PetDuelGroupInfo = .{ .slot = @intCast(index + 1), .pet_guids = .fromOwnedSlice(&pets), .hero = slot.hero, .hero_skills = .fromOwnedSlice(skills[0..count_skills]), .duel_id = 0, .index = 0 };
    var writer: std.Io.Writer = .fixed(&self.wire[index]);
    proto.encode(&writer, group) catch unreachable;
    return self.wire[index][0..writer.end];
}
