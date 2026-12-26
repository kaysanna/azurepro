"""Generate the JP server's active packet bindings from the recovered JP schema."""

from pathlib import Path
import argparse
import re


ROOT = Path(__file__).resolve().parents[2]
SCHEMA = ROOT / "proto/jp"
OUTPUT = ROOT / "assets/jp/protocol/msg_gen_code.zon"
ACK = "ProtoNullRsp"

REQUEST_RESPONSES = {
    'PrivateCombatClock': None,
    'PlayerInfo': 'PlayerBasicInfos',
    'PerfectDefense': ACK,
    'SkillTimelinePosInfo': None,
    'SkillEffectDone': None,
    'WitchTime': ACK,
    'DamageDoge': None,
    'SkillStop': None,
    'ReviveHero': ACK,
    'AbyssGlobalView': 'SCAbyssGlobalView',
    'AbyssChallenge': ACK,
    'AbyssChallengeRetry': ACK,
    'AbyssChallengeNext': ACK,
    'AbyssChallengeReset': ACK,
    'AbyssChallengeRealStart': ACK,
    'AbyssChallengeQuit': ACK,
    'AbyssBossIntroDone': ACK,
    'AddChat': ACK,
    'AnnivClientReport': ACK,
    'BattleInfoReduce': ACK,
    'BreakCombineAttackBegin': ACK,
    'BreakCombineAttackPlayerEnd': ACK,
    'BulletActionChange': None,
    'CampaignCreate': ACK,
    'CampaignQuit': ACK,
    'ChangeGroupName': ACK,
    'ChangeHeroBackGround': ACK,
    'CharDataUpdateHero': 'SCCharDataRsp',
    'ChatGetIsolateList': 'SCChatGetIsolateList',
    'ClientBehaviourRecord': ACK,
    'CombineAttackBegin': 'CSUint32',
    'CombineAttackEnd': ACK,
    'ComboEnd': ACK,
    'ComboStart': ACK,
    'CreateBullet': None,
    'CreateSummon': None,
    'DayWeatherSync': 'SCDayWeatherSync',
    'EndDungeonScene': ACK,
    'EnterDungeonScene': ACK,
    'EnterEntrust': ACK,
    'EnterGame': 'SCEnterGame',
    'EnterHome': ACK,
    'EnterWorldMap': ACK,
    'GachaAimTarget': 'SCGachaAimTargetRsp',
    'GachaData': 'SCGetGachaInfo',
    'GachaDraw': 'SCDoGachaRsp',
    'GachaGetNewPlayerHero': 'SCGachaRewardRsp',
    'GachaHistory': ACK,
    'GachaStep': 'SCGachaRewardRsp',
    'GachaUp': 'SCGachaRewardRsp',
    'GamePause': 'CSGamePauseRsp',
    'GMCommand': ACK,
    'GetMailboxSummary': 'SCGetMailboxSummary',
    'GradeUpHero': 'Rewards',
    'HatredResetSync': 'SCHatredReset',
    'HatredResetToHomeSync': 'SCHatredResetToHome',
    'HeroUpdateSkin': ACK,
    'HomeDormEnter': ACK,
    'HomeDormQuit': ACK,
    'GotFavorReward': 'Rewards',
    'HomeHeroStoryReward': 'SCHomeHeroStoryReward',
    'SendHeroGift': 'SCSendHeroGift',
    'KiboStarLinkSoulUpdate': ACK,
    'KiboDuelGroupChange': ACK,
    'SetKiboDuelCurGroup': ACK,
    'ListMails': 'SCListMails',
    'LvUpComprehension': ACK,
    'MallReddotSet': ACK,
    'MapLoadFinish': ACK,
    'MoveOrnament': ACK,
    'MoveSoulEssence': ACK,
    'MultiCampaignCreate': None,
    'MultiCampaignPlayerLoaded': ACK,
    'MultiCampaignQuit': ACK,
    'ObjAppearReq': 'SCBatchObjAppear',
    'ObjHatredIncSync': 'SCObjHatredChange',
    'PetCaress': 'SCPetFavorAddInfo',
    'PetCaressCount': ACK,
    'PetHandbookRewardGet': 'SCPetHandbookRewardRsp',
    'PetRemoveRoulettePos': ACK,
    'PetSetRoulettePos': ACK,
    'PetStationInHomeHub': ACK,
    'Ping': 'SCPing',
    'PlayableCancel': ACK,
    'PlayableFinish': 'SCPlayableFinish',
    'PlayableGetSaveData': 'SCPlayableGetSaveDataRsp',
    'PlayableResetPosition': ACK,
    'PlayableScoreReward': 'SCPlayableScoreRewardRsp',
    'PlayableStart': ACK,
    'PlayableStep': 'SCPlayableStep',
    'PlayableUploadSaveData': 'SCPlayableUploadSaveDataRsp',
    'PlayerClothesInfoChange': ACK,
    'PresetClothesInfoReq': ACK,
    'QuickChangeGroupInfo': ACK,
    'QuickWear': ACK,
    'Recycle': None,
    'RedPointSet': ACK,
    'RemoveOrnament': ACK,
    'RemoveSummon': None,
    'RequestHeroElement': ACK,
    'SetLockOrnament': ACK,
    'SetLockSoulEssence': ACK,
    'SetSetting': ACK,
    'ShieldInfo': None,
    'ShieldInfoDel': None,
    'SkillFailVec': ACK,
    'SkillStart': None,
    'StartDungeonClientOk': ACK,
    'StateUpdate': None,
    'SwitchGroupControlEnd': ACK,
    'SwitchPetAction': ACK,
    'SwitchMainHeroForm': ACK,
    'SwitchWorldGroup': ACK,
    'SwitchWorldGroupControl': ACK,
    'TaskAccept': ACK,
    'ClientCreateMonster': 'SCClientCreateMonster',
    'ClientCreateWorldItem': 'SCClientCreateWorldItem',
    'ClientDeleteAgent': ACK,
    'TryCreateWorldObj': 'SCTryCreateWorldObj',
    'TryDeleteWorldObj': ACK,
    'UseGeneFruitReq': ACK,
    'WearPet': ACK,
    'WorldCheckAreaBuff': ACK,
    'WorldDifficultyRedPointSet': ACK,
    'WorldDifficultySwitch': ACK,
    'WorldMapActiveBehavior': ACK,
    'WorldMapPlayerMountStatus': ACK,
    'WorldMapPlayerPlayerAction': ACK,
    'WorldMapPlayerRevive': ACK,
    'WorldMapPlayerStatus': ACK,
    'WorldObjEnemyInfo': 'SCWorldObjEnemyInfo',
    'TitleGetList': 'TitleList',
    'PlayerMallBatchGetDiamondGoodsList': 'SCPlayerMallBatchGetDiamondGoodsList',
    'PlayerMallBatchGetPayGoodsList': 'SCPlayerMallBatchGetPayGoodsList',
    'ListShopArrayItems': 'SCListShopItemsArray',
    'ClientQueryObjInfo': 'SCClientQueryObjInfo',
    'WorldObjInteract': 'SCWorldMapObjInteract',
    'WorldPoint': ACK,
    'WorldQuitHome': ACK,
    "SetStoryId": "CSUint32",
}

REQUEST_ALIASES = {
    'GotFavorReward': 'CSUint64',
    'PrivateCombatClock': 'CSRepeatedUint64',
    'PlayerInfo': 'PlayerQueryReq',
    'SwitchPetAction': 'SwitchPetAction',
    'SkillTimelinePosInfo': 'SkillTimelinePosInfo',
    'WitchTime': 'CSWitchTimeReq',
    'AnnivClientReport': None,
    'BattleInfoReduce': 'BattleInfoReduce',
    'BreakCombineAttackBegin': 'ReqBreakCombineAttackBegin',
    'BreakCombineAttackPlayerEnd': 'ReqBreakCombineAttackPlayerEnd',
    'CampaignCreate': 'CSCampaignStart',
    'CampaignQuit': None,
    'CharDataUpdateHero': 'SCCharDataSync',
    'CombineAttackBegin': 'CSCombineAttack',
    'GachaAimTarget': 'CSGachaAimTargetReq',
    'GachaData': None,
    'TitleGetList': None,
    'ListShopArrayItems': 'CSListShopItemsArray',
    'GachaDraw': 'CSDoGachaReq',
    'GachaGetNewPlayerHero': 'CSGacheChooseReq',
    'GachaHistory': 'CSGetGachaHistoryReq',
    'GachaStep': 'CSUint32',
    'GachaUp': 'CSUint32',
    'CombineAttackEnd': 'CSCombineAttack',
    'CreateBullet': 'CSBulletCreate',
    'EndDungeonScene': 'ChangeDungeonStatus',
    'EnterEntrust': None,
    'GamePause': 'CSGamePauseReq',
    'GMCommand': 'GMCommand',
    'GradeUpHero': 'CSUint64',
    'HatredResetSync': 'CSHatredReset',
    'HatredResetToHomeSync': 'CSHatredResetToHome',
    'HeroUpdateSkin': 'CSUpdateSkin',
    'HomeDormQuit': None,
    'KiboStarLinkSoulUpdate': 'CSUint64',
    'KiboDuelGroupChange': 'CSChangeKiboDuelGroupInfo',
    'SetKiboDuelCurGroup': 'CSSetKiboDuelCurGroup',
    'ListMails': None,
    'MallReddotSet': 'MallReddotInfo',
    'MapLoadFinish': None,
    'MultiCampaignCreate': 'CSMultiCampaignStart',
    'MultiCampaignPlayerLoaded': None,
    'MultiCampaignQuit': None,
    'ObjHatredIncSync': 'CSObjHatredChange',
    'PetCaress': 'CSUint64',
    'PetCaressCount': 'CSUint64',
    'PetHandbookRewardGet': 'CSPetHandbookRewardReq',
    'PetRemoveRoulettePos': 'CSUint32',
    'PetSetRoulettePos': 'CSSetRoulettePos',
    'PetStationInHomeHub': 'CSPetStationedHomeHub',
    'PlayableGetSaveData': 'CSPlayableGetSaveDataReq',
    'PlayableScoreReward': 'CSPlayableScoreRewardReq',
    'PlayableStart': 'CSPlayableCancel',
    'PlayableUploadSaveData': 'CSPlayableUploadSaveDataReq',
    'PlayerClothesInfoChange': 'ClothesInfo',
    'PresetClothesInfoReq': 'ClothesInfo',
    'QuickChangeGroupInfo': 'CSQuickChangeGroup',
    'Recycle': None,
    'RedPointSet': 'CSRedPointSetReq',
    'RequestHeroElement': 'CSRepeatedUint64',
    'SetLockSoulEssence': None,
    'SetSetting': None,
    'SkillFailVec': 'CSSkillGetFailVec',
    'StartDungeonClientOk': None,
    'StateUpdate': 'StateUpdate',
    'SwitchGroupControlEnd': None,
    'SwitchMainHeroForm': 'CSUint64',
    'SwitchWorldGroup': 'CSSwitchGroup',
    'SwitchWorldGroupControl': 'CSSwitchGroupControl',
    'TaskAccept': 'CSUint32',
    'TryDeleteWorldObj': 'CSRepeatedUint64',
    'WorldDifficultyRedPointSet': 'WorldDifficultyRedPoint',
    'WorldDifficultySwitch': 'WorldDifficultyInfo',
    'WorldMapActiveBehavior': 'CSActiveBehavior',
    'WorldMapPlayerMountStatus': 'CSUint32',
    'WorldMapPlayerRevive': None,
    'WorldMapPlayerStatus': 'CSChangePlayerStatus',
    'WorldObjInteract': 'CSWorldMapObjInteract',
    'WorldPoint': 'CSWorldMapPointTransport',
    'WorldQuitHome': None,
    "SetStoryId": "CSSetStory",
}

PUSH_TYPES = {
    'SCProtoPausableClockSync': 'SCPausableClockSync',
    'SCProtoAbyssLevelInfoUpdate': 'SCAbyssLevelInfoUpdate',
    'CSProtoAbyssDungeonEndSync': 'SCAbyssDungeonEndSync',
    'SCProtoAbyssDungeonInfoSync': 'SCAbyssDungeonInfoSync',
    'SCProtoAbyssDungeonMonsterBuffSync': 'SCAbyssDungeonMonsterBuffSync',
    'CSProtoAllEquipOrnamentSync': 'SCGetAllEquipOrnament',
    'CSProtoChatInfoChange': 'SCChatInfoChange',
    'CSProtoCampaignInfoSync': 'CampaignInfo',
    'CSProtoCurMultiCampaignInfoSync': 'MultiCampaignInfo',
    'CSProtoElementSync': 'SCElementSync',
    'CSProtoEnterGameCallbackStart': 'SCEnterGameCallbackStart',
    'CSProtoFightBreakNtf': 'SCFightBreak',
    'CSProtoGachaHistoryNtf': 'SCGachaHistoryNtf',
    'CSProtoGMSystemCloseSync': 'SCProtoGMSystemCloseSync',
    'CSProtoHeroAttrInfoSync': 'SCHeroAttrInfoSync',
    'CSProtoMultiCampaignBaseInfoSync': 'MultiCampaignBaseInfo',
    'CSProtoObjBattleInfoSync': 'SCObjBattleInfoSync',
    'CSProtoObjBattlePhaseInfoSync': 'SCObjBattlePhaseInfoSync',
    'CSProtoPetHandbookInfoSync': 'SCPetHandbookInfoSync',
    'CSProtoPetInfoSync': 'SCPetInfoSync',
    'CSProtoPlayableSync': 'PlayableSync',
    'CSProtoPlayerCardDressInfo': 'CardDressListInfo',
    'CSProtoRemoveSummonSync': 'SyncRemoveSummon',
    'CSProtoRetrun2Login': 'Kickout',
    'CSProtoRideMountInfo': 'PlayerMountInfo',
    'CSProtoSyncCommonTimeConf': 'CommonTimeConf',
    'CSProtoSyncPlayerData': 'PlayerData',
    'CSProtoTaskSync': 'SCTaskSync',
    'CSProtoUpdateOrnament': 'SCUpdateOrnament',
    'CSProtoWorldExplorationSync': 'SCExplorationSync',
    'CSProtoWorldMapPointSync': 'CSRepeatedUint32',
    'CSProtoWorldMapSync': 'WorldMapNotify',
    'SCProtoBattleInfoReduceNtf': 'BattleInfoReduce',
    'SCProtoClothesInfoSync': 'SCClothesInfo',
    'SCProtoCreateSummon': 'SCCreateSummon',
    'SCProtoHeroSkinMessageSync': 'SCHeroSkinMessageSync',
    'SCProtoHomeDormReEnterNtf': 'SCDormHeroInfo',
    'SCProtoHomeHeroStoryInfoNtf': 'SCHomeHeroStoryInfo',
    'CSProtoHomeSync': 'SCHomeSync',
    'SCProtoMainHeroFormSync': 'SCMainHeroFormList',
    'SCProtoMultiCampaignStartFailed': 'SCMultiCampaignStartFailed',
    'SCProtoObjAppearNtf': 'SCObjAppear',
    'SCProtoObjDisappearNtf': 'SCObjDisappear',
    'SCProtoSkillFailVec': 'SCSkillGetFailVec',
    'SCProtoWorldDifficultyInfo': 'SCWorldDifficultyInfoSync',
    'SCProtoWorldHatredSync': 'SCWorldHatredSync',
}


REQUEST_RESPONSES.update({'AbyssData': 'ProtoNullRsp', 'AbyssGetPassReward': 'SCAbyssGetPassReward', 'AbyssGetStarReward': 'SCAbyssGetStarReward'})
PUSH_TYPES.update({'SCProtoAbyssData': 'SCAbyssData', 'CSProtoAbyssHeroInfoSync': 'SCAbyssHeroInfoSync'})


def generate():
    constants = (SCHEMA / "constants.zig").read_text(encoding="utf-8")
    schema = (SCHEMA / "JP.proto").read_text(encoding="utf-8")
    declaration = r"^    ((?:CS|SC)Proto\w+) = (\d+),"
    command_ids = {name: int(number) for name, number in re.findall(declaration, constants.split("};", 1)[0], re.M)}
    schema_ids = {
        name: int(number)
        for name, number in re.findall(r"^    CSProtoIDType_((?:CS|SC)Proto\w+) = (\d+);", schema, re.M)
    }
    payloads = set(re.findall(r"^message (\w+) \{", schema, re.M))

    private_command = 'CSProtoPrivateCombatClock'
    for declarations in (command_ids, schema_ids):
        private_id = declarations[private_command]
        if any(name != private_command and number == private_id
               for name, number in declarations.items()):
            raise ValueError(f"Private combat clock command collision ({private_id})")

    if REQUEST_ALIASES.keys() - REQUEST_RESPONSES.keys():
        raise ValueError("JP request alias has no bound handler")
    by_id = {}

    def add(command, request, response):
        number = command_ids[command]
        if schema_ids[command] != number or number in by_id:
            raise ValueError(f"Invalid or duplicate JP command {command} ({number})")
        for message in (request, response):
            if message is not None and message not in payloads:
                raise ValueError(f"{command} refers to absent JP message {message}")
        by_id[number] = command, request, response

    for suffix, response in REQUEST_RESPONSES.items():
        add(f"CSProto{suffix}", REQUEST_ALIASES.get(suffix, f"CS{suffix}"), response)
    add("SCProtoMultiCampaignStatusInfo", None, "MultiCampaignStatusInfo")
    add("SCProtoMultiCampaignFinishInfoSync", None, "MultiCampaignFinishInfo")
    for command, response in PUSH_TYPES.items():
        add(command, None, response)

    lines = [
        ".{ .entries = .{",
    ]
    for number in range(max(by_id) + 1):
        binding = by_id.get(number)
        if binding is None:
            lines.append("    .{},")
            continue
        _, request, response = binding
        fields = "".join(
            f' .{direction}_name = "{message}",'
            for direction, message in (("request", request), ("response", response))
            if message is not None
        )
        initializer = f".{{{fields} }}" if fields else ".{}"
        lines.append(f"    {initializer},")
    lines.append("} }")
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Verify the committed JP binding matches the schema")
    args = parser.parse_args()
    content = generate()
    if args.check:
        if not OUTPUT.is_file() or OUTPUT.read_bytes() != content.encode("utf-8"):
            parser.exit(1, "JP binding asset is out of date\n")
    else:
        OUTPUT.parent.mkdir(parents=True, exist_ok=True)
        OUTPUT.write_bytes(content.encode("utf-8"))


if __name__ == "__main__":
    main()
