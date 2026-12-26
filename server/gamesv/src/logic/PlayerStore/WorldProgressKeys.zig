pub const inventory_flag = @as(u64, 1) << 63;
pub const namespace_bit = @as(u32, 1) << 31;
pub const pet_progress_group = namespace_bit - 1;
pub const pet_favor_identity_group = pet_progress_group - 1;
pub const pet_favor_state_group = pet_progress_group - 2;
pub const pet_gene_identity_group = pet_progress_group - 3;
pub const pet_gene_state_group = pet_progress_group - 4;
pub const pet_potential_group = pet_progress_group - 5;
pub const pet_favor_fruit_group = pet_progress_group - 6;
pub const pet_catalog_claim_group = pet_progress_group - 7;
pub const pet_mount_satiety_group = pet_progress_group - 8;
pub const hero_favor_group = pet_progress_group - 9;
pub const hero_rune_group = pet_progress_group - 10;
pub const endgame_clear_group = pet_progress_group - 11;
pub const endgame_star_reward_group = pet_progress_group - 12;
pub const pet_innate_group = pet_progress_group - 13;
pub const hero_gift_group = pet_progress_group - 14;
pub const hero_topic_group = pet_progress_group - 15;
pub const hero_favor_claim_group = pet_progress_group - 16;
pub const dorm_style_group = pet_progress_group - 17;
pub const lowest_reserved_group = dorm_style_group;
pub const gold_key = keyFromParts(pet_progress_group, 0);

pub fn keyFromParts(group: u32, id: u32) u64 {
    return (@as(u64, group) << 32) | id;
}
