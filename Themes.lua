--[[
	Themes.lua - TransmuteCD (v2.8) 现代暗璃美学 & 自定义 TGA 插画皮肤引擎
	内置两套深度精绘皮肤（搭配 Media/*.tga 32位透明贴图）：
	  - classic   : 黑曜星穹（暗璃面板 + 炼金星盘插画头图 + 鎏金角花 + 柔光流光进度条）
	  - christmas : 冬幕星雪（松林雪夜插画背景 + 霜松彩球头图 + 旋转冰晶雪花 + 柔和光斑彩灯 + 冬青浆果 + 积雪檐边）
]]

local ADDON_NAME, ns = ...
local L = ns.L or function(s) return s end

local MEDIA = "Interface\\AddOns\\TransmuteCD\\Media\\"

local Themes = {}
ns.Themes = Themes

Themes.MEDIA = MEDIA
Themes.ORDER = { "classic", "christmas" }

Themes.DATA = {
	classic = {
		id          = "classic",
		nameKey     = "暗金经典",
		switchKey   = "圣诞",
		switchTip   = "切换为「冬幕圣诞」皮肤",
		switchSub   = "当前：暗金经典 · 点击一键换装圣诞皮肤（也可在设置菜单或输入 /tcd skin 切换）",

		-- 自定义 TGA 贴图
		bgTexture     = MEDIA .. "classic_bg.tga",
		bgAlpha       = 0.96,
		headerTexture = MEDIA .. "classic_header.tga",
		headerAlpha   = 0.98,
		sheenTexture  = MEDIA .. "bar_sheen.tga",
		glowTexture   = MEDIA .. "glow_soft.tga",
		snowEaveTex   = nil,

		-- 主面板底板与现代极细微光边框
		frameBg       = { 0.04, 0.05, 0.09, 0.94 },
		frameBorder   = { 0.92, 0.74, 0.32, 0.78 },
		shadowBg      = { 0.00, 0.00, 0.00, 0.50 },
		shadowBorder  = { 0.00, 0.00, 0.00, 0.28 },
		innerRim      = { 1.00, 0.88, 0.56, 0.24 },
		cornerColor   = { 1.00, 0.86, 0.44, 0.92 },

		-- 顶栏（极简插画头图，取消左上繁杂文字）
		headerGradTop  = { 0.14, 0.13, 0.24, 0.22 },
		headerGradBot  = { 0.04, 0.05, 0.09, 0.36 },
		headerLine     = { 0.92, 0.74, 0.30, 0.48 },
		headerLineGlow = { 1.00, 0.88, 0.46, 0.85 },
		emblemTexture  = "Interface\\Icons\\INV_Misc_StoneTablet_05",
		badgeBg        = { 0.06, 0.08, 0.14, 0.78 },
		badgeBorder    = { 0.92, 0.74, 0.32, 0.65 },
		badgeTextColor = { 1.00, 0.88, 0.48 },
		titlePrefix    = "",

		-- 底部栏
		footerBg      = { 0.03, 0.04, 0.07, 0.62 },
		footerLine    = { 0.90, 0.72, 0.30, 0.24 },
		hintColor     = { 0.58, 0.64, 0.76 },

		-- 半透明暗璃 CD / Top3 卡片（透出底层插画纹理）
		cardBg        = { 0.07, 0.09, 0.14, 0.76 },
		cardHoverBg   = { 0.12, 0.15, 0.23, 0.88 },
		cardBorder    = { 0.38, 0.44, 0.58, 0.58 },
		cardSheenTop  = { 1.00, 1.00, 1.00, 0.07 },
		cardSheenBot  = { 0.00, 0.00, 0.00, 0.04 },
		cardSnowCap   = nil,
		cardNameColor = { 0.98, 0.96, 0.90 },
		cardTagColor  = { 0.62, 0.68, 0.78 },
		cardSubColor  = { 0.68, 0.73, 0.82 },
		barBg         = { 0.02, 0.03, 0.06, 0.90 },
		barGloss      = { 1.00, 1.00, 1.00, 0.30 },
		barSpark      = { 1.00, 0.92, 0.68, 0.95 },

		-- CD 状态配色
		idleBorder     = { 0.32, 0.36, 0.48, 0.55 },
		idleIconBorder = { 0.46, 0.50, 0.62, 0.65 },
		idleBar        = { 0.34, 0.39, 0.48, 0.55 },
		idleAccent     = { 0.42, 0.46, 0.58, 0.65 },
		readyBorder    = { 0.24, 0.90, 0.52, 0.85 },
		readyIconBd    = { 0.28, 0.96, 0.56, 0.92 },
		readyBar       = { 0.20, 0.90, 0.48, 1.00 },
		readyAccent    = { 0.22, 0.94, 0.52, 1.00 },
		warnBorder     = { 1.00, 0.64, 0.18, 0.92 },
		warnIconBd     = { 1.00, 0.72, 0.24, 0.95 },
		warnBar        = { 1.00, 0.60, 0.16, 1.00 },
		warnAccent     = { 1.00, 0.64, 0.18, 1.00 },

		-- 空专业占位卡
		emptyBg         = { 0.07, 0.09, 0.14, 0.78 },
		emptyBorder     = { 0.36, 0.40, 0.52, 0.58 },
		emptyTitleColor = { 0.78, 0.82, 0.90 },
		emptySubColor   = { 0.54, 0.60, 0.70 },

		-- 多角色区域
		altDivider    = { 0.88, 0.70, 0.28, 0.38 },
		altTitleColor = { 0.98, 0.84, 0.38 },
		altRowEvenBg  = { 1.00, 1.00, 1.00, 0.04 },
		altRowOddBg   = { 0.00, 0.00, 0.00, 0.00 },

		-- 出门备品区域
		prepTitleColor     = { 1.00, 0.86, 0.38 },
		prepSubDiv         = { 0.86, 0.68, 0.28, 0.34 },
		prepEssTitleColor  = { 0.58, 0.88, 1.00 },
		prepRaidTitleColor = { 1.00, 0.82, 0.38 },
		prepCampTitleColor = { 0.44, 0.96, 0.70 },
		prepRowEvenBg      = { 1.00, 1.00, 1.00, 0.035 },
		prepRowOddBg       = { 0.00, 0.00, 0.00, 0.00 },
		prepRowHighlight   = { 1.00, 0.92, 0.65, 0.09 },

		-- 任务物品视图
		questTitleColor   = { 1.00, 0.86, 0.38 },
		questSummaryColor = { 0.66, 0.74, 0.86 },
		questSearchBg     = { 0.04, 0.06, 0.10, 0.86 },
		questSearchBorder = { 0.44, 0.52, 0.68, 0.75 },
		questMapRowBg     = { 0.86, 0.68, 0.28, 0.10 },
		questMapRowHover  = { 0.86, 0.68, 0.28, 0.24 },
		questMapLeft      = { 1.00, 0.86, 0.38 },
		questMapRight     = { 0.64, 0.82, 0.98 },
		questBackBg       = { 0.42, 0.70, 0.94, 0.12 },
		questBackHover    = { 0.42, 0.70, 0.94, 0.26 },
		questBackText     = { 0.76, 0.90, 1.00 },

		-- 设置下拉菜单
		menuBg     = { 0.06, 0.08, 0.13, 0.96 },
		menuBorder = { 0.92, 0.74, 0.32, 0.82 },
		menuSep    = { 0.86, 0.68, 0.28, 0.34 },
		menuText   = { 0.92, 0.95, 1.00 },
		menuHover  = { 1.00, 0.88, 0.52, 0.12 },

		-- 小地图按钮
		minimapBg      = { 0.06, 0.07, 0.12, 0.94 },
		minimapBorder  = { 0.94, 0.76, 0.30, 0.90 },
		minimapHoverBg = { 0.14, 0.16, 0.24, 0.98 },
		minimapHoverBd = { 1.00, 0.90, 0.48, 1.00 },

		-- 现代玻璃胶囊按钮配色
		buttons = {
			close = {
				bg    = { 0.32, 0.09, 0.12, 0.82 },
				hover = { 0.54, 0.15, 0.19, 0.96 },
				bd    = { 0.92, 0.40, 0.44, 0.76 },
				txt   = { 1.00, 0.88, 0.88 },
			},
			settings = {
				bg    = { 0.12, 0.16, 0.25, 0.82 },
				hover = { 0.20, 0.26, 0.40, 0.96 },
				bd    = { 0.56, 0.68, 0.90, 0.72 },
				txt   = { 0.90, 0.94, 1.00 },
			},
			prep = {
				bg    = { 0.07, 0.24, 0.18, 0.82 },
				hover = { 0.12, 0.38, 0.28, 0.96 },
				bd    = { 0.30, 0.86, 0.58, 0.76 },
				txt   = { 0.86, 1.00, 0.92 },
			},
			quest = {
				bg    = { 0.10, 0.20, 0.36, 0.82 },
				hover = { 0.16, 0.32, 0.54, 0.96 },
				bd    = { 0.48, 0.74, 1.00, 0.76 },
				txt   = { 0.88, 0.95, 1.00 },
			},
			theme = {
				bg    = { 0.42, 0.10, 0.14, 0.88 },
				hover = { 0.60, 0.15, 0.20, 0.98 },
				bd    = { 1.00, 0.80, 0.34, 0.88 },
				txt   = { 1.00, 0.95, 0.80 },
			},
			buffOn = {
				bg    = { 0.58, 0.38, 0.06, 0.92 },
				hover = { 0.74, 0.50, 0.10, 0.98 },
				bd    = { 1.00, 0.84, 0.38, 0.95 },
				txt   = { 1.00, 0.98, 0.90 },
			},
			buffOff = {
				bg    = { 0.12, 0.16, 0.26, 0.86 },
				hover = { 0.20, 0.26, 0.40, 0.96 },
				bd    = { 0.48, 0.62, 0.86, 0.78 },
				txt   = { 0.86, 0.92, 1.00 },
			},
			buyAll = {
				bg    = { 0.38, 0.27, 0.08, 0.88 },
				hover = { 0.54, 0.38, 0.12, 0.98 },
				bd    = { 0.96, 0.76, 0.28, 0.86 },
				txt   = { 1.00, 0.94, 0.78 },
			},
			questRefresh = {
				bg    = { 0.11, 0.21, 0.34, 0.86 },
				hover = { 0.18, 0.32, 0.50, 0.98 },
				bd    = { 0.44, 0.72, 0.96, 0.80 },
				txt   = { 0.88, 0.96, 1.00 },
			},
			questClear = {
				bg    = { 0.13, 0.16, 0.24, 0.86 },
				hover = { 0.24, 0.28, 0.40, 0.98 },
				bd    = { 0.48, 0.54, 0.70, 0.76 },
				txt   = { 0.88, 0.92, 1.00 },
			},
		},

		-- 2分钟预警/就绪弹窗
		popup = {
			bg            = { 0.05, 0.06, 0.11, 0.96 },
			div           = { 0.96, 0.78, 0.30, 0.36 },
			extraColor    = { 0.68, 0.74, 0.84 },
			warnGlow      = { 1.00, 0.62, 0.16 },
			warnIconBd    = { 1.00, 0.68, 0.20, 0.92 },
			warnSheenTop  = { 0.30, 0.18, 0.06, 0.45 },
			warnSheenBot  = { 0.05, 0.06, 0.11, 0.00 },
			warnBadgeKey  = "|cffffaa2b▲ 冷却即将就绪（2分钟预警）|r",
			readyGlow     = { 0.20, 0.90, 0.48 },
			readyIconBd   = { 0.25, 0.94, 0.52, 0.92 },
			readySheenTop = { 0.08, 0.26, 0.16, 0.45 },
			readySheenBot = { 0.05, 0.06, 0.11, 0.00 },
			readyBadgeKey = "|cff34eb7a◆ 冷却已就绪|r",
			openBtn = {
				bg    = { 0.10, 0.22, 0.36, 0.88 },
				hover = { 0.16, 0.34, 0.52, 0.98 },
				bd    = { 0.42, 0.78, 0.98, 0.82 },
				txt   = { 0.88, 0.96, 1.00 },
			},
			okBtn = {
				bg    = { 0.38, 0.27, 0.08, 0.88 },
				hover = { 0.52, 0.38, 0.12, 0.98 },
				bd    = { 0.96, 0.76, 0.28, 0.88 },
				txt   = { 1.00, 0.95, 0.82 },
			},
			closeBtn = {
				bg    = { 0.34, 0.10, 0.14, 0.86 },
				hover = { 0.54, 0.16, 0.20, 0.98 },
				bd    = { 0.90, 0.38, 0.40, 0.78 },
				txt   = { 1.00, 0.88, 0.88 },
			},
		},

		festive = false,
	},

	christmas = {
		id          = "christmas",
		nameKey     = "冬幕圣诞",
		switchKey   = "暗金",
		switchTip   = "切回「暗金经典」皮肤",
		switchSub   = "当前：冬幕圣诞 · 点击切回暗金经典皮肤（也可在设置菜单或输入 /tcd skin 切换）",

		-- 自定义 TGA 圣诞插画贴图
		bgTexture     = MEDIA .. "xmas_bg.tga",
		bgAlpha       = 0.96,
		headerTexture = MEDIA .. "xmas_header.tga",
		headerAlpha   = 0.98,
		sheenTexture  = MEDIA .. "bar_sheen.tga",
		glowTexture   = MEDIA .. "glow_soft.tga",
		snowEaveTex   = MEDIA .. "xmas_snow_eave.tga",

		-- 主面板：霜蓝松夜暗璃 + 香槟雪金极细发光边
		frameBg       = { 0.04, 0.09, 0.11, 0.94 },
		frameBorder   = { 0.84, 0.92, 1.00, 0.68 },
		shadowBg      = { 0.01, 0.03, 0.05, 0.54 },
		shadowBorder  = { 0.12, 0.24, 0.34, 0.32 },
		innerRim      = { 0.92, 0.98, 1.00, 0.34 },
		cornerColor   = { 1.00, 0.86, 0.42, 0.95 },

		-- 顶栏（霜松彩球插画，左侧纯画作不放杂字）
		headerGradTop  = { 0.32, 0.06, 0.09, 0.18 },
		headerGradBot  = { 0.04, 0.09, 0.11, 0.38 },
		headerLine     = { 0.96, 0.82, 0.38, 0.56 },
		headerLineGlow = { 0.92, 0.98, 1.00, 0.88 },
		emblemTexture  = "Interface\\Icons\\INV_Holiday_Christmas_Present_01",
		badgeBg        = { 0.16, 0.05, 0.07, 0.78 },
		badgeBorder    = { 1.00, 0.84, 0.38, 0.72 },
		badgeTextColor = { 1.00, 0.94, 0.72 },
		titlePrefix    = "★ ",

		-- 底部栏
		footerBg      = { 0.03, 0.07, 0.09, 0.64 },
		footerLine    = { 0.76, 0.90, 1.00, 0.26 },
		hintColor     = { 0.76, 0.86, 0.92 },

		-- 霜璃半透明卡片（柔和透出松林雪夜背景 + 顶部微雪檐边）
		cardBg        = { 0.06, 0.13, 0.15, 0.74 },
		cardHoverBg   = { 0.10, 0.20, 0.22, 0.86 },
		cardBorder    = { 0.62, 0.80, 0.88, 0.56 },
		cardSheenTop  = { 0.92, 0.98, 1.00, 0.09 },
		cardSheenBot  = { 0.02, 0.05, 0.07, 0.05 },
		cardSnowCap   = { 0.96, 0.99, 1.00, 0.52 },
		cardNameColor = { 1.00, 0.98, 0.94 },
		cardTagColor  = { 0.72, 0.84, 0.90 },
		cardSubColor  = { 0.74, 0.85, 0.90 },
		barBg         = { 0.02, 0.05, 0.07, 0.90 },
		barGloss      = { 0.96, 0.99, 1.00, 0.34 },
		barSpark      = { 0.96, 0.98, 1.00, 0.98 },

		-- CD 状态配色
		idleBorder     = { 0.42, 0.56, 0.64, 0.54 },
		idleIconBorder = { 0.62, 0.76, 0.82, 0.68 },
		idleBar        = { 0.38, 0.52, 0.60, 0.58 },
		idleAccent     = { 0.48, 0.66, 0.76, 0.72 },
		readyBorder    = { 0.30, 0.94, 0.62, 0.88 },
		readyIconBd    = { 1.00, 0.84, 0.36, 0.95 },
		readyBar       = { 0.24, 0.92, 0.56, 1.00 },
		readyAccent    = { 0.28, 0.96, 0.60, 1.00 },
		warnBorder     = { 1.00, 0.44, 0.32, 0.94 },
		warnIconBd     = { 1.00, 0.80, 0.30, 0.96 },
		warnBar        = { 0.98, 0.36, 0.28, 1.00 },
		warnAccent     = { 1.00, 0.42, 0.30, 1.00 },

		-- 空专业占位卡
		emptyBg         = { 0.06, 0.13, 0.15, 0.76 },
		emptyBorder     = { 0.70, 0.84, 0.92, 0.58 },
		emptyTitleColor = { 0.96, 0.94, 0.82 },
		emptySubColor   = { 0.72, 0.84, 0.88 },

		-- 多角色区域
		altDivider    = { 0.96, 0.82, 0.38, 0.42 },
		altTitleColor = { 1.00, 0.90, 0.52 },
		altRowEvenBg  = { 0.88, 0.96, 1.00, 0.05 },
		altRowOddBg   = { 0.38, 0.08, 0.12, 0.06 },

		-- 出门备品区域
		prepTitleColor     = { 1.00, 0.92, 0.56 },
		prepSubDiv         = { 0.84, 0.92, 1.00, 0.34 },
		prepEssTitleColor  = { 0.68, 0.92, 1.00 },
		prepRaidTitleColor = { 1.00, 0.88, 0.48 },
		prepCampTitleColor = { 0.54, 0.98, 0.72 },
		prepRowEvenBg      = { 0.88, 0.96, 1.00, 0.045 },
		prepRowOddBg       = { 0.38, 0.08, 0.12, 0.05 },
		prepRowHighlight   = { 0.90, 0.96, 1.00, 0.11 },

		-- 任务物品视图
		questTitleColor   = { 1.00, 0.92, 0.56 },
		questSummaryColor = { 0.78, 0.88, 0.94 },
		questSearchBg     = { 0.04, 0.09, 0.12, 0.88 },
		questSearchBorder = { 0.74, 0.88, 0.98, 0.78 },
		questMapRowBg     = { 0.42, 0.10, 0.14, 0.24 },
		questMapRowHover  = { 0.62, 0.16, 0.22, 0.42 },
		questMapLeft      = { 1.00, 0.92, 0.58 },
		questMapRight     = { 0.68, 0.95, 0.82 },
		questBackBg       = { 0.10, 0.30, 0.34, 0.30 },
		questBackHover    = { 0.16, 0.44, 0.48, 0.46 },
		questBackText     = { 0.84, 0.97, 1.00 },

		-- 设置下拉菜单
		menuBg     = { 0.05, 0.11, 0.14, 0.96 },
		menuBorder = { 0.86, 0.94, 1.00, 0.78 },
		menuSep    = { 0.96, 0.82, 0.38, 0.42 },
		menuText   = { 0.96, 0.98, 1.00 },
		menuHover  = { 0.82, 0.20, 0.26, 0.26 },

		-- 小地图按钮
		minimapBg      = { 0.34, 0.07, 0.10, 0.94 },
		minimapBorder  = { 1.00, 0.84, 0.36, 0.94 },
		minimapHoverBg = { 0.52, 0.12, 0.16, 0.98 },
		minimapHoverBd = { 1.00, 0.95, 0.62, 1.00 },

		-- 圣诞霜璃胶囊按钮
		buttons = {
			close = {
				bg    = { 0.44, 0.09, 0.13, 0.84 },
				hover = { 0.64, 0.14, 0.19, 0.98 },
				bd    = { 1.00, 0.78, 0.38, 0.82 },
				txt   = { 1.00, 0.94, 0.90 },
			},
			settings = {
				bg    = { 0.36, 0.24, 0.08, 0.82 },
				hover = { 0.52, 0.36, 0.12, 0.96 },
				bd    = { 1.00, 0.84, 0.40, 0.84 },
				txt   = { 1.00, 0.96, 0.84 },
			},
			prep = {
				bg    = { 0.08, 0.30, 0.20, 0.82 },
				hover = { 0.14, 0.44, 0.30, 0.96 },
				bd    = { 0.56, 0.94, 0.66, 0.82 },
				txt   = { 0.90, 1.00, 0.94 },
			},
			quest = {
				bg    = { 0.10, 0.24, 0.38, 0.82 },
				hover = { 0.16, 0.36, 0.56, 0.96 },
				bd    = { 0.72, 0.90, 1.00, 0.82 },
				txt   = { 0.92, 0.98, 1.00 },
			},
			theme = {
				bg    = { 0.10, 0.14, 0.22, 0.86 },
				hover = { 0.18, 0.24, 0.36, 0.98 },
				bd    = { 0.94, 0.78, 0.36, 0.88 },
				txt   = { 1.00, 0.92, 0.60 },
			},
			buffOn = {
				bg    = { 0.60, 0.12, 0.16, 0.92 },
				hover = { 0.78, 0.18, 0.22, 0.98 },
				bd    = { 1.00, 0.86, 0.42, 0.96 },
				txt   = { 1.00, 0.97, 0.90 },
			},
			buffOff = {
				bg    = { 0.09, 0.20, 0.24, 0.86 },
				hover = { 0.15, 0.30, 0.36, 0.96 },
				bd    = { 0.68, 0.86, 0.94, 0.82 },
				txt   = { 0.88, 0.96, 1.00 },
			},
			buyAll = {
				bg    = { 0.46, 0.10, 0.14, 0.88 },
				hover = { 0.64, 0.16, 0.20, 0.98 },
				bd    = { 1.00, 0.84, 0.36, 0.88 },
				txt   = { 1.00, 0.95, 0.82 },
			},
			questRefresh = {
				bg    = { 0.08, 0.30, 0.22, 0.86 },
				hover = { 0.14, 0.44, 0.32, 0.98 },
				bd    = { 0.58, 0.94, 0.68, 0.84 },
				txt   = { 0.90, 1.00, 0.94 },
			},
			questClear = {
				bg    = { 0.36, 0.10, 0.14, 0.86 },
				hover = { 0.54, 0.16, 0.20, 0.98 },
				bd    = { 0.96, 0.78, 0.34, 0.84 },
				txt   = { 1.00, 0.94, 0.86 },
			},
		},

		-- 2分钟预警/就绪弹窗
		popup = {
			bg            = { 0.04, 0.09, 0.12, 0.96 },
			div           = { 0.96, 0.82, 0.38, 0.50 },
			extraColor    = { 0.78, 0.88, 0.94 },
			warnGlow      = { 0.98, 0.36, 0.28 },
			warnIconBd    = { 1.00, 0.82, 0.34, 0.96 },
			warnSheenTop  = { 0.42, 0.09, 0.12, 0.48 },
			warnSheenBot  = { 0.04, 0.09, 0.12, 0.00 },
			warnBadgeKey  = "|cffffd454★ 冬幕预警 · 冷却即将就绪（2分钟）|r",
			readyGlow     = { 0.28, 0.95, 0.60 },
			readyIconBd   = { 1.00, 0.86, 0.38, 0.96 },
			readySheenTop = { 0.08, 0.32, 0.22, 0.46 },
			readySheenBot = { 0.04, 0.09, 0.12, 0.00 },
			readyBadgeKey = "|cff52ff94★ 冬幕报喜 · 冷却已就绪|r",
			openBtn = {
				bg    = { 0.08, 0.30, 0.22, 0.88 },
				hover = { 0.14, 0.44, 0.32, 0.98 },
				bd    = { 0.58, 0.94, 0.68, 0.86 },
				txt   = { 0.90, 1.00, 0.94 },
			},
			okBtn = {
				bg    = { 0.46, 0.10, 0.14, 0.88 },
				hover = { 0.64, 0.16, 0.20, 0.98 },
				bd    = { 1.00, 0.84, 0.36, 0.92 },
				txt   = { 1.00, 0.95, 0.84 },
			},
			closeBtn = {
				bg    = { 0.42, 0.09, 0.13, 0.86 },
				hover = { 0.62, 0.14, 0.19, 0.98 },
				bd    = { 1.00, 0.78, 0.38, 0.84 },
				txt   = { 1.00, 0.94, 0.90 },
			},
		},

		festive = true,
	},
}

function Themes.Get(themeId)
	return Themes.DATA[themeId] or Themes.DATA.classic
end

function Themes.GetName(themeId)
	local t = Themes.Get(themeId)
	return L(t.nameKey)
end

function Themes.NextId(currentId)
	for i, id in ipairs(Themes.ORDER) do
		if id == currentId then
			return Themes.ORDER[(i % #Themes.ORDER) + 1]
		end
	end
	return "classic"
end

-- ===================== 经典暗金：TGA 鎏金角花 + 微光星尘动画 =====================
function Themes.AttachClassicDecor(parent, opts)
	opts = opts or {}
	local cornerSize = opts.cornerSize or 22
	local inset = opts.inset or 2

	local holder = CreateFrame("Frame", nil, parent)
	holder:SetAllPoints(parent)
	holder:SetFrameLevel(parent:GetFrameLevel() + 2)

	local cornerTex = MEDIA .. "classic_corner.tga"
	local corners = {}
	local cfgs = {
		{ "TOPLEFT",     inset,  -inset, 0, 1, 0, 1 },
		{ "TOPRIGHT",   -inset,  -inset, 1, 0, 0, 1 },
		{ "BOTTOMLEFT",  inset,   inset, 0, 1, 1, 0 },
		{ "BOTTOMRIGHT",-inset,   inset, 1, 0, 1, 0 },
	}
	for i, c in ipairs(cfgs) do
		local tex = holder:CreateTexture(nil, "OVERLAY", nil, 3)
		tex:SetSize(cornerSize, cornerSize)
		tex:SetPoint(c[1], holder, c[1], c[2], c[3])
		tex:SetTexture(cornerTex)
		tex:SetTexCoord(c[4], c[5], c[6], c[7])
		tex:SetVertexColor(1.0, 0.88, 0.48, 0.92)
		corners[i] = tex
	end

	-- 顶栏星盘微光脉动（3 颗柔和金色星尘光斑）
	local motes = {}
	local moteSpecs = {
		{ 62,  -28, 22, 1.00, 0.84, 0.36, 0.0 },
		{ 118, -18, 16, 0.56, 0.82, 1.00, 2.1 },
		{ 32,  -42, 14, 1.00, 0.90, 0.56, 4.2 },
	}
	for i, ms in ipairs(moteSpecs) do
		local g = holder:CreateTexture(nil, "OVERLAY", nil, 1)
		g:SetSize(ms[3], ms[3])
		g:SetPoint("CENTER", holder, "TOPLEFT", ms[1], ms[2])
		g:SetTexture(MEDIA .. "glow_soft.tga")
		g:SetVertexColor(ms[4], ms[5], ms[6], 0.30)
		motes[i] = { tex = g, phase = ms[7] }
	end

	local elapsed = 0
	holder:SetScript("OnUpdate", function(_, dt)
		if dt > 0.08 then dt = 0.08 end
		elapsed = elapsed + dt
		for i = 1, #motes do
			local m = motes[i]
			local pulse = 0.5 + 0.5 * math.sin(elapsed * 1.4 + m.phase)
			m.tex:SetAlpha(0.10 + 0.28 * pulse)
		end
	end)

	function holder:SetCornerColor(r, g, b, a)
		for _, t in ipairs(corners) do
			t:SetVertexColor(r, g, b, a)
		end
	end

	return holder
end

-- ===================== 冬幕圣诞：TGA 冰晶旋转雪花 + 柔和光斑彩灯 + 冬青角花 + 积雪檐边 =====================
local LIGHT_PALETTE = {
	{ 1.00, 0.84, 0.36 }, -- 暖香槟金
	{ 1.00, 0.32, 0.34 }, -- 柔和红宝石
	{ 0.48, 0.88, 1.00 }, -- 冰霜浅蓝
	{ 0.34, 0.94, 0.58 }, -- 翡翠松绿
}

local SNOW_TEXTURES = {
	MEDIA .. "snowflake_1.tga", -- 精致六角冰晶雪花
	MEDIA .. "snowflake_2.tga", -- 棱晶星雪花
	MEDIA .. "snowflake_3.tga", -- Antigravity 风格柔焦雪光斑
}

function Themes.AttachChristmasDecor(parent, opts)
	opts = opts or {}
	local width = opts.width or 436
	local flakeCount = opts.flakeCount or 24
	local bulbCount = opts.bulbCount or 10
	local hollySize = opts.hollySize or 32

	-- 1. 框内裁剪飘雪层（3 层视差：远景柔焦雪光斑 + 中景星晶 + 近景六角冰晶，平滑旋转飘落）
	local snowLayer = CreateFrame("Frame", nil, parent)
	snowLayer:SetPoint("TOPLEFT", parent, "TOPLEFT", 2, -2)
	snowLayer:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -2, 2)
	snowLayer:SetFrameLevel(parent:GetFrameLevel() + 1)
	pcall(snowLayer.SetClipsChildren, snowLayer, true)

	local flakes = {}
	for i = 1, flakeCount do
		local layer = (i % 3) + 1 -- 1=远景光斑, 2=中景星晶, 3=近景精致冰晶
		local texPath, size, speed, baseAlpha, rotSpeed
		if layer == 1 then
			texPath = SNOW_TEXTURES[3]
			size = 6 + (i % 5) * 1.4
			speed = 8 + (i % 4) * 2.2
			baseAlpha = 0.16 + (i % 3) * 0.06
			rotSpeed = 0
		elseif layer == 2 then
			texPath = SNOW_TEXTURES[2]
			size = 9 + (i % 4) * 1.6
			speed = 13 + (i % 4) * 3.0
			baseAlpha = 0.28 + (i % 3) * 0.08
			rotSpeed = ((i % 2 == 0) and 1 or -1) * (0.35 + (i % 4) * 0.15)
		else
			texPath = SNOW_TEXTURES[1]
			size = 11 + (i % 4) * 1.8
			speed = 17 + (i % 4) * 3.6
			baseAlpha = 0.36 + (i % 3) * 0.10
			rotSpeed = ((i % 2 == 0) and 1 or -1) * (0.28 + (i % 3) * 0.14)
		end

		local tex = snowLayer:CreateTexture(nil, "ARTWORK", nil, layer)
		tex:SetSize(size, size)
		tex:SetTexture(texPath)
		tex:SetVertexColor(0.95, 0.98, 1.00, baseAlpha)

		flakes[i] = {
			tex       = tex,
			xFrac     = ((i * 41 + 17) % 94 + 3) / 100,
			yFrac     = ((i * 59 + 11) % 98) / 100,
			speed     = speed,
			swayAmp   = 5 + (i % 4) * 3.2,
			swayFreq  = 0.65 + (i % 5) * 0.22,
			phase     = i * 1.43,
			rot       = i * 0.8,
			rotSpeed  = rotSpeed,
			baseAlpha = baseAlpha,
		}
	end

	-- 2. 前景节日精绘装饰层（顶部柔和积雪檐 + 柔光圆斑彩灯 + 左右精绘冬青浆果）
	local frontLayer = CreateFrame("Frame", nil, parent)
	frontLayer:SetAllPoints(parent)
	frontLayer:SetFrameLevel(parent:GetFrameLevel() + 3)

	-- 顶部柔滑积雪檐边
	local eave = frontLayer:CreateTexture(nil, "ARTWORK", nil, 2)
	eave:SetPoint("TOPLEFT", frontLayer, "TOPLEFT", 2, -1)
	eave:SetPoint("TOPRIGHT", frontLayer, "TOPRIGHT", -2, -1)
	eave:SetHeight(11)
	eave:SetTexture(MEDIA .. "xmas_snow_eave.tga")
	eave:SetVertexColor(0.96, 0.99, 1.00, 0.78)

	-- 圆形柔光 bokeh 彩灯（使用 glow_soft.tga，彻底告别生硬方块灯）
	local bulbs = {}
	local usableW = width - 56
	for i = 1, bulbCount do
		local frac = (bulbCount > 1) and ((i - 1) / (bulbCount - 1)) or 0.5
		local bx = 28 + frac * usableW
		local sag = math.sin(frac * math.pi) * 3.5
		local by = -6.5 - sag
		local col = LIGHT_PALETTE[((i - 1) % #LIGHT_PALETTE) + 1]

		local halo = frontLayer:CreateTexture(nil, "OVERLAY", nil, 1)
		halo:SetSize(20, 20)
		halo:SetPoint("CENTER", frontLayer, "TOPLEFT", bx, by)
		halo:SetTexture(MEDIA .. "glow_soft.tga")
		halo:SetVertexColor(col[1], col[2], col[3], 0.38)

		local core = frontLayer:CreateTexture(nil, "OVERLAY", nil, 2)
		core:SetSize(7, 7)
		core:SetPoint("CENTER", frontLayer, "TOPLEFT", bx, by)
		core:SetTexture(MEDIA .. "glow_soft.tga")
		core:SetVertexColor(1.00, 0.98, 0.92, 0.88)

		bulbs[i] = {
			halo  = halo,
			core  = core,
			phase = i * 1.15,
			speed = 1.6 + (i % 3) * 0.45,
		}
	end

	-- 精绘冬青浆果角花（左上主枝 + 右上对称小枝）
	local hollyL = frontLayer:CreateTexture(nil, "OVERLAY", nil, 4)
	hollyL:SetSize(hollySize, hollySize)
	hollyL:SetPoint("TOPLEFT", frontLayer, "TOPLEFT", -3, 3)
	hollyL:SetTexture(MEDIA .. "xmas_holly.tga")

	local hollyR = frontLayer:CreateTexture(nil, "OVERLAY", nil, 4)
	hollyR:SetSize(math.floor(hollySize * 0.82), math.floor(hollySize * 0.82))
	hollyR:SetPoint("TOPRIGHT", frontLayer, "TOPRIGHT", 3, 3)
	hollyR:SetTexture(MEDIA .. "xmas_holly.tga")
	hollyR:SetTexCoord(1, 0, 0, 1)

	-- 底部左右霜金微光角花
	for _, cfg in ipairs({
		{ "BOTTOMLEFT",  2, 2, 0, 1, 1, 0 },
		{ "BOTTOMRIGHT",-2, 2, 1, 0, 1, 0 },
	}) do
		local c = frontLayer:CreateTexture(nil, "OVERLAY", nil, 3)
		c:SetSize(18, 18)
		c:SetPoint(cfg[1], frontLayer, cfg[1], cfg[2], cfg[3])
		c:SetTexture(MEDIA .. "classic_corner.tga")
		c:SetTexCoord(cfg[4], cfg[5], cfg[6], cfg[7])
		c:SetVertexColor(0.86, 0.95, 1.00, 0.72)
	end

	local anim = {
		snowLayer  = snowLayer,
		frontLayer = frontLayer,
		elapsed    = 0,
	}

	frontLayer:SetScript("OnUpdate", function(_, dt)
		if dt > 0.08 then dt = 0.08 end
		anim.elapsed = anim.elapsed + dt
		local t = anim.elapsed

		-- 柔和彩灯呼吸闪烁
		for i = 1, #bulbs do
			local b = bulbs[i]
			local pulse = 0.5 + 0.5 * math.sin(t * b.speed + b.phase)
			b.halo:SetAlpha(0.18 + 0.42 * pulse)
			b.core:SetAlpha(0.45 + 0.52 * pulse)
		end

		-- 冰晶雪花旋转飘落
		local w = snowLayer:GetWidth() or (width - 4)
		local h = snowLayer:GetHeight() or 220
		if w < 20 or h < 20 then return end

		for i = 1, #flakes do
			local fl = flakes[i]
			fl.yFrac = fl.yFrac + (fl.speed * dt) / h
			if fl.yFrac > 1.04 then
				fl.yFrac = -0.04
				fl.xFrac = ((fl.xFrac * 100 + 31) % 92 + 4) / 100
			end
			local px = fl.xFrac * w + math.sin(t * fl.swayFreq + fl.phase) * fl.swayAmp
			px = math.max(4, math.min(w - 4, px))
			local py = -(fl.yFrac * h)

			local fade = 1.0
			if fl.yFrac < 0.08 then
				fade = math.max(0, fl.yFrac / 0.08)
			elseif fl.yFrac > 0.84 then
				fade = math.max(0, (1.0 - fl.yFrac) / 0.16)
			end

			fl.tex:ClearAllPoints()
			fl.tex:SetPoint("CENTER", snowLayer, "TOPLEFT", px, py)
			fl.tex:SetAlpha(fl.baseAlpha * fade)
			if fl.rotSpeed ~= 0 and fl.tex.SetRotation then
				fl.rot = fl.rot + fl.rotSpeed * dt
				fl.tex:SetRotation(fl.rot)
			end
		end
	end)

	function anim:SetShown(flag)
		if flag then
			self.snowLayer:Show()
			self.frontLayer:Show()
		else
			self.snowLayer:Hide()
			self.frontLayer:Hide()
		end
	end

	anim:SetShown(false)
	return anim
end
