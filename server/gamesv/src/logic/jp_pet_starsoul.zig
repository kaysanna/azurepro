const source = @import("jp_pet_starsoul_data.zig");

pub const Material = struct { id: u32 = 0, count: u32 = 0 };
pub const Upgrade = struct { next: u8, gold: u32, materials: [2]Material };
pub const UpgradeError = error{ UnsupportedPet, InvalidProgress, Maximum, PetLevelTooLow };

fn getSpecies(config_id: u32) ?source.Species {
    for (source.species) |species| {
        if (species.id == config_id) return species;
    }
    return null;
}

fn rowForTemplate(template: u16, index: u8) ?*const source.Row {
    var offset: usize = 0;
    for (&source.rows) |*entry| {
        if (entry.template != template) continue;
        if (offset == index) return entry;
        offset += 1;
    }
    return null;
}

pub fn row(config_id: u32, index: u8) ?*const source.Row {
    const species = getSpecies(config_id) orelse return null;
    return rowForTemplate(species.template, index);
}

pub fn wireLevel(config_id: u32, index: u8) ?u64 {
    const entry = row(config_id, index) orelse return null;
    return (@as(u64, entry.stage) << 32) | entry.node;
}

pub fn upgrade(config_id: u32, index: u8, pet_level: u32) UpgradeError!Upgrade {
    const species = getSpecies(config_id) orelse return error.UnsupportedPet;
    const entry = rowForTemplate(species.template, index) orelse return error.InvalidProgress;
    if (entry.gold == 0) return error.Maximum;
    if (pet_level < entry.minimum_level) return error.PetLevelTooLow;
    if (entry.species_material_count != 0 and species.material == 0) return error.InvalidProgress;
    return .{
        .next = index + 1,
        .gold = entry.gold,
        .materials = .{
            .{ .id = entry.material, .count = entry.material_count },
            .{ .id = species.material, .count = entry.species_material_count },
        },
    };
}
