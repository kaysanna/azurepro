const Transaction = @import("../messaging.zig").Transaction;

pub fn damageDoge(_: Transaction(.CSProtoDamageDoge)) !void {}

pub fn perfectDefense(txn: Transaction(.CSProtoPerfectDefense)) !void {
    try txn.respond(.{});
}

pub fn witchTime(txn: Transaction(.CSProtoWitchTime)) !void {
    try txn.respond(.{});
}

pub fn skillEffectDone(_: Transaction(.CSProtoSkillEffectDone)) !void {}

pub fn skillTimelinePos(_: Transaction(.CSProtoSkillTimelinePosInfo)) !void {}

pub fn reviveHero(txn: Transaction(.CSProtoReviveHero)) !void {
    try txn.respond(.{});
}

pub fn breakCombineAttackBegin(txn: Transaction(.CSProtoBreakCombineAttackBegin)) !void {
    try txn.respond(.{});
}

pub fn breakCombineAttackPlayerEnd(txn: Transaction(.CSProtoBreakCombineAttackPlayerEnd)) !void {
    try txn.respond(.{});
}
