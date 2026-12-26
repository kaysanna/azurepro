const Transaction = @import("../messaging.zig").Transaction;

pub fn mapLoadFinish(txn: Transaction(.CSProtoMapLoadFinish)) !void {
    try txn.respond(.{});
}

pub fn multiCampaignPlayerLoaded(txn: Transaction(.CSProtoMultiCampaignPlayerLoaded)) !void {
    try txn.respond(.{});
}

pub fn comboStart(txn: Transaction(.CSProtoComboStart)) !void {
    try txn.respond(.{});
}

pub fn comboEnd(txn: Transaction(.CSProtoComboEnd)) !void {
    try txn.respond(.{});
}

pub fn mailboxSummary(txn: Transaction(.CSProtoGetMailboxSummary)) !void {
    try txn.respond(.{
        .summary = .{
            .total_visible_count = 0,
            .unread_count = 0,
            .favorite_count = 0,
            .mailbox_version = 0,
            .unclaimed_reward_mail_count = 0,
        },
        .code = .MailOperationCode_MailOperationOk,
    });
}

pub fn chatIsolateList(txn: Transaction(.CSProtoChatGetIsolateList)) !void {
    try txn.respond(.{ .isolates = .empty, .lists = .empty });
}

pub fn abyssGlobalView(txn: Transaction(.CSProtoAbyssGlobalView)) !void {
    try txn.respond(@import("jp_endgame_flow.zig").globalView(txn.any));
}

pub fn annivClientReport(txn: Transaction(.CSProtoAnnivClientReport)) !void {
    try txn.respond(.{});
}

pub fn switchGroupControlEnd(txn: Transaction(.CSProtoSwitchGroupControlEnd)) !void {
    try txn.respond(.{});
}

pub fn switchPetAction(txn: Transaction(.CSProtoSwitchPetAction)) !void {
    try txn.respond(.{});
}

pub fn setSetting(txn: Transaction(.CSProtoSetSetting)) !void {
    try txn.respond(.{});
}

pub fn setLockSoulEssence(txn: Transaction(.CSProtoSetLockSoulEssence)) !void {
    try txn.respond(.{});
}

pub fn mallReddotSet(txn: Transaction(.CSProtoMallReddotSet)) !void {
    try txn.respond(.{});
}

pub fn listMails(txn: Transaction(.CSProtoListMails)) !void {
    try txn.respond(.{
        .mails = .empty,
        .has_more = false,
        .mailbox_version = 0,
        .summary = .{
            .total_visible_count = 0,
            .unread_count = 0,
            .favorite_count = 0,
            .mailbox_version = 0,
            .unclaimed_reward_mail_count = 0,
        },
        .code = .MailOperationCode_MailOperationOk,
    });
}

pub fn charDataUpdateHero(txn: Transaction(.CSProtoCharDataUpdateHero)) !void {
    var infos: std.ArrayList(pb.CharDataSingle) = .empty;
    try infos.append(txn.any.arena, .{ .type_id = txn.request.type_id, .record_id = txn.request.record_id });
    try txn.respond(.{ .hero_id = txn.request.hero_id, .infos = infos });
}

pub fn enterEntrust(txn: Transaction(.CSProtoEnterEntrust)) !void {
    try txn.respondError(.SystemLock);
}

const pb = @import("proto").pb;
const std = @import("std");
