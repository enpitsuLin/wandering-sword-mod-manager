-- Safe settlements (cities, towns, villages, sects and manors) where auto-heal triggers.
-- Format:
--   ["Display Name"] = {
--       levels    = { ... }, -- persistent levels that count as entering this settlement
--       sublevels = { ... }, -- optional indoor/adjacent sub-levels of the same settlement
--                            -- (moving within the same settlement does not re-trigger)
--   }
-- Wild areas, dungeons, monster zones and uninhabited islands are intentionally excluded.
local TownMaps = {
    -- Cities, towns, passes and ports
    ["平康城"] = {
        levels = { "LV_26_P", "LV_26_P2", "LV_26_P3" },
        sublevels = { "LV_26_P1", "LV_26_P4", "LV_26_P5" },
    },
    ["姑苏城"] = {
        levels = { "LV_32_P", "LV_32_P2", "LV_32_P3" },
        sublevels = { "LV_32_P1", "LV_32_P4" },
    },
    ["樊城"] = {
        levels = { "LV_49_P" },
    },
    ["阎浮镇"] = {
        levels = { "LV_56_P" },
        sublevels = { "LV_56_P1" },
    },
    ["谭城"] = {
        levels = { "LV_57_P" },
        sublevels = { "LV_57_P1" },
    },
    ["千陵渡"] = {
        levels = { "LV_38_P" },
    },
    ["仙人渡"] = {
        levels = { "LV_64_P", "LV_64_P2" },
        sublevels = { "LV_64_P1", "LV_64_P3" },
    },
    ["天水城"] = {
        levels = { "LV_400_P", "LV_400_P1", "LV_400_P3", "LV_400_P4", "LV_400_P5" },
        sublevels = { "LV_400_P2" },
    },
    ["峋谷关"] = {
        levels = { "LV_XGG_P", "LV_XGG_P2", "LV_XGG_P3", "LV_XGG_P4" },
        sublevels = { "LV_XGG_P1" },
    },
    ["临昌"] = {
        levels = { "LV_LinChang_P" },
    },
    ["辽城"] = {
        levels = { "LV_104_P", "LV_104_P1" },
    },
    ["黎城"] = {
        levels = { "LV_105_P" },
    },
    ["景陇"] = {
        levels = { "LV_907_P", "LV_907_P2" },
        sublevels = { "LV_907_P1" },
    },
    ["洱郡"] = {
        levels = { "LV_908_P" },
    },
    ["幽云泽渡口"] = {
        levels = { "LV_904_P", "LV_904_P1" },
    },
    ["山野客栈"] = {
        levels = { "LV_KZ_P", "LV_KZ_P2" },
        sublevels = { "LV_KZ_P1", "LV_KZ_P3" },
    },

    -- Villages and safe island settlements
    ["洛村"] = {
        levels = { "LV_20_P" },
    },
    ["北山村"] = {
        levels = { "LV_22_P" },
    },
    ["梧桐村"] = {
        levels = { "LV_25_P", "LV_25_P1" },
    },
    ["程家村"] = {
        levels = { "LV_27_P" },
    },
    ["津鲤村"] = {
        levels = { "LV_28_P" },
    },
    ["清河村"] = {
        levels = { "LV_36_P" },
    },
    ["南渝村"] = {
        levels = { "LV_37_P" },
        sublevels = { "LV_37_P1" },
    },
    ["双河村"] = {
        levels = { "LV_45_P" },
    },
    ["天鸣村"] = {
        levels = { "LV_46_P" },
    },
    ["豫村"] = {
        levels = { "LV_302_P" },
    },
    ["甘泉村"] = {
        levels = { "LV_401_P" },
        sublevels = { "LV_401_P1" },
    },
    ["苦水村"] = {
        levels = { "LV_402_P" },
    },
    ["苍岚村"] = {
        levels = { "LV_404_P" },
    },
    ["石屏村"] = {
        levels = { "LV_901_P", "LV_901_P1" },
    },
    ["蝴蝶村"] = {
        levels = { "LV_902_P" },
    },
    ["游仙村"] = {
        levels = { "LV_YXD_P", "LV_YXD_P3" },
        sublevels = { "LV_YXD_P1", "LV_YXD_P2", "LV_YXD_P4", "LV_YXD_P5" },
    },
    ["无名岛"] = {
        levels = { "LV_WuMinDao_P" },
        sublevels = { "LV_WuMinDao_P1", "LV_WuMinDao_P2" },
    },
    ["灵龟岛"] = {
        levels = { "LV_LGD_P" },
    },

    -- Sects, manors and safe faction strongholds
    ["武当派"] = {
        levels = { "LV_WuDang_P", "LV_WuDang_P1", "LV_WuDang_P2", "LV_WuDang_P3", "LV_WuDang_P6" },
        sublevels = { "LV_WuDang_P4", "LV_WuDang_P5" },
    },
    ["少林寺"] = {
        levels = { "LV_ShaoLinSi_P0", "LV_ShaoLinSi_P5" },
        sublevels = {
            "LV_ShaoLinSi_P1",
            "LV_ShaoLinSi_P2",
            "LV_ShaoLinSi_P3",
            "LV_ShaoLinSi_P6",
            "LV_ShaoLinSi_P7",
            "LV_ShaoLinSi_P8",
            "LV_ShaoLinSi_P9",
            "LV_ShaoLinSi_P10",
        },
    },
    ["名剑山庄"] = {
        levels = { "LV_MJSZ_P", "LV_MJSZ_P1", "LV_MJSZ_P2" },
    },
    ["和璞山庄"] = {
        levels = { "LV_HPSZ_P", "LV_HPSZ_P1" },
        sublevels = { "LV_MY_P", "LV_54_P3", "LV_54_P4" },
    },
    ["丐帮"] = {
        levels = { "LV_GaiBang_P" },
    },
    ["六扇门"] = {
        levels = { "LV_60_P" },
    },
    ["威远镖局"] = {
        levels = { "LV_39_P" },
    },
    ["天剑宗"] = {
        levels = { "LV_42_P" },
    },
    ["青木舫"] = {
        levels = { "LV_53_P" },
    },
    ["平阳堡"] = {
        levels = { "LV_403_P" },
    },
    ["神鹰门"] = {
        levels = { "LV_411_P", "LV_411_P1" },
    },
    ["天山派"] = {
        levels = { "LV_TSP_P5", "LV_TSP_P7" },
    },
    ["玄火教"] = {
        levels = { "LV_XHJ_P" },
        sublevels = { "LV_XHJ_P3" },
    },
    ["五仙教"] = {
        levels = { "LV_909_P", "LV_909_P4" },
        sublevels = { "LV_909_P3" },
    },
    ["碧波门"] = {
        levels = { "LV_914_P" },
    },
    ["霹雳门"] = {
        levels = { "LV_PLM_P", "LV_PLM_P3" },
        sublevels = { "LV_PLM_P1", "LV_PLM_P2" },
    },
    ["长生殿"] = {
        levels = { "LV_913_P", "LV_913_P6" },
        sublevels = { "LV_913_P1", "LV_913_P2", "LV_913_P4", "LV_913_P5", "LV_913_P7" },
    },
}

return TownMaps
