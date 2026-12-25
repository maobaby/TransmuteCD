--[[
	PrepAdvisor.lua - 无限服出门备品检查 + 拍卖行性价比 Top 3（无冲突）
	借用 Auctionator 已扫描价格数据，按当前职业、等级、已学专业动态推荐
]]

local ADDON_NAME, ns = ...
-- 本地化：Locale.lua 提供 ns.L；缺失时退化为原文
local L = ns.L or function(s) return s end

-- 前置声明：GetMatCost 等在下方函数体里引用，必须先占位，否则会落到全局
local ClientItemName

local Prep = {}
ns.PrepAdvisor = Prep

-- ===================== 职业与天赋职责自动检测 =====================
-- role（精确按职业/天赋细分，绝不乱推无用属性）:
--   "hunter"  : 猎人（攻强/暴击食物 + 敏捷/猫鼬 + 智力/魔血，绝不推力量/回血/磨刀石）
--   "rogue"   : 盗贼（攻强/暴击食物 + 敏捷/猫鼬 + 力量/巨人，绝不推护甲/磨刀石）
--   "warrior" : 战士/惩戒防骑（攻强/力量食物 + 力量/巨人 + 磨刀石 + 敏捷/猫鼬）
--   "feral"   : 野德/增强萨（攻强/暴击食物 + 敏捷/猫鼬 + 力量/巨人，不推磨刀石）
--   "caster"  : 法师/术士/暗牧/鸟德/元素萨（法伤食物 + 奥法/聪颖 + 巫师油/魔血）
--   "healer"  : 奶德/奶骑/奶萨/戒律神牧（回蓝/法伤食物 + 聪颖/智慧 + 魔血/法力油）
local CLASS_PROFILE = {
	WARRIOR     = { label = L("战士"),   role = "warrior", hasMana = false },
	PALADIN     = { label = L("圣骑士"), role = "warrior", hasMana = true  },
	ROGUE       = { label = L("盗贼"),   role = "rogue",   hasMana = false, isRogue = true },
	HUNTER      = { label = L("猎人"),   role = "hunter",  hasMana = true,  isHunter = true },
	DRUID       = { label = L("德鲁伊"), role = "feral",   hasMana = true  },
	SHAMAN      = { label = L("萨满"),   role = "caster",  hasMana = true  },
	MAGE        = { label = L("法师"),   role = "caster",  hasMana = true,  isMage = true },
	WARLOCK     = { label = L("术士"),   role = "caster",  hasMana = true  },
	PRIEST      = { label = L("牧师"),   role = "healer",  hasMana = true  },
}

-- 多职责职业：按第1/2/3系天赋投入点数最多的一系决定推荐方向
local HYBRID_SPECS = {
	DRUID = {
		[1] = { specName = L("平衡"), role = "caster" },
		[2] = { specName = L("野性"), role = "feral"  },
		[3] = { specName = L("恢复"), role = "healer" },
		[4] = { specName = L("恢复"), role = "healer" },
	},
	PALADIN = {
		[1] = { specName = L("神圣"), role = "healer"  },
		[2] = { specName = L("防护"), role = "warrior" },
		[3] = { specName = L("惩戒"), role = "warrior" },
	},
	SHAMAN = {
		[1] = { specName = L("元素"), role = "caster" },
		[2] = { specName = L("增强"), role = "feral"  },
		[3] = { specName = L("恢复"), role = "healer" },
	},
	PRIEST = {
		[1] = { specName = L("戒律"), role = "healer" },
		[2] = { specName = L("神圣"), role = "healer" },
		[3] = { specName = L("暗影"), role = "caster" },
	},
}

-- 原生专精 ID → 职业 + 系名 + 职责（通用/正式服框架，含德鲁伊 4 系守护）
local SPEC_ID_SPEC = {
	[102] = { class = "DRUID",   specName = L("平衡"), role = "caster" },
	[103] = { class = "DRUID",   specName = L("野性"), role = "feral"  },
	[104] = { class = "DRUID",   specName = L("守护"), role = "feral"  },
	[105] = { class = "DRUID",   specName = L("恢复"), role = "healer" },
	[65]  = { class = "PALADIN", specName = L("神圣"), role = "healer" },
	[66]  = { class = "PALADIN", specName = L("防护"), role = "warrior" },
	[70]  = { class = "PALADIN", specName = L("惩戒"), role = "warrior" },
	[262] = { class = "SHAMAN",  specName = L("元素"), role = "caster" },
	[263] = { class = "SHAMAN",  specName = L("增强"), role = "feral"  },
	[264] = { class = "SHAMAN",  specName = L("恢复"), role = "healer" },
	[256] = { class = "PRIEST",  specName = L("戒律"), role = "healer" },
	[257] = { class = "PRIEST",  specName = L("神圣"), role = "healer" },
	[258] = { class = "PRIEST",  specName = L("暗影"), role = "caster" },
}

-- secret value 保护：限制状态下客户端会把返回值套上只读保护，直接比较/运算会报错
local function IsSecret(v)
	if type(issecretvalue) == "function" then
		local ok, res = pcall(issecretvalue, v)
		if ok then return res and true or false end
	end
	if type(canaccessvalue) == "function" then
		local ok, res = pcall(canaccessvalue, v)
		if ok and res == false then return true end
	end
	return false
end

local function PublicNumber(v)
	if type(v) ~= "number" or IsSecret(v) then return nil end
	return v
end

local function PublicString(v)
	if type(v) ~= "string" or IsSecret(v) or v == "" then return nil end
	return v
end

-- 无限服的「三系」（平衡 / 野性战斗 / 恢复 等）本质是 Trait 天赋树分组，不是零售的专精：
-- 原生 GetSpecialization 只反映职业级专精（切天赋树不变），GetTalentTabInfo 也不可靠。
-- 必须读当前天赋组「已应用配置」里每棵天赋树的实际投入点数来定主系（与 YUI 的 Forever 适配一致）。
local function DetectTraitTree()
	local info, traits = C_SpecializationInfo, C_Traits
	if type(info) ~= "table" or type(traits) ~= "table" then return nil end
	if type(info.GetActiveSpecGroup) ~= "function"
		or type(info.GetCombatConfigIDForSpecGroup) ~= "function"
		or type(traits.GetConfigInfo) ~= "function"
		or type(traits.GetGroupDisplayInfoByTreeID) ~= "function"
		or type(traits.GetGroupCurrencyInfo) ~= "function" then
		return nil
	end

	local okGroup, group = pcall(info.GetActiveSpecGroup)
	group = okGroup and PublicNumber(group) or nil
	if not group or group < 1 then return nil end

	local okCfgID, configID = pcall(info.GetCombatConfigIDForSpecGroup, group)
	configID = okCfgID and PublicNumber(configID) or nil
	if not configID then return nil end

	-- 天赋页还有未应用的预览改动时点数不代表实际上场配置，交给后面的兜底路径
	if type(traits.ConfigHasStagedChanges) == "function" then
		local okStaged, staged = pcall(traits.ConfigHasStagedChanges, configID)
		if okStaged and staged == true then return nil end
	end

	local okCfg, config = pcall(traits.GetConfigInfo, configID)
	if not okCfg or type(config) ~= "table" then return nil end
	local treeIDs = config.treeIDs
	if type(treeIDs) ~= "table" then return nil end
	local treeID = PublicNumber(treeIDs[1])
	if not treeID then return nil end

	local okDisp, display = pcall(traits.GetGroupDisplayInfoByTreeID, treeID)
	if not okDisp or type(display) ~= "table" then return nil end
	local trees, ids = {}, {}
	for _, item in ipairs(display) do
		if type(item) == "table" then
			local gid = PublicNumber(item.groupID)
			if gid then
				trees[#trees + 1] = {
					id    = gid,
					order = PublicNumber(item.orderIndex) or (#trees + 1),
					name  = PublicString(item.displayName),
				}
				ids[#ids + 1] = gid
			end
		end
	end
	if #trees < 2 then return nil end
	table.sort(trees, function(a, b) return a.order < b.order end)

	local okCur, currencies = pcall(traits.GetGroupCurrencyInfo, configID, ids)
	if not okCur or type(currencies) ~= "table" then return nil end
	local bestIndex, bestPoints = nil, nil
	for index, tree in ipairs(trees) do
		local points = 0
		for _, entry in ipairs(currencies) do
			if type(entry) == "table" and PublicNumber(entry.traitNodeGroupID) == tree.id then
				local currencyInfos = entry.currencyInfos
				local currency = type(currencyInfos) == "table" and currencyInfos[1] or nil
				if type(currency) == "table" then
					points = PublicNumber(currency.spent) or 0
				end
				break
			end
		end
		if bestPoints == nil or points > bestPoints then
			bestIndex, bestPoints = index, points
		end
	end
	if not bestIndex or not bestPoints or bestPoints <= 0 then return nil end
	return bestIndex, trees[bestIndex].name, bestPoints
end

-- 检测当前主修天赋系（返回：系序号 1/2/3、系名、投入点数、来源、原生 specID）
--   1) 无限服 Trait 树实际投入点数（最准）
--   2) 现代 GetSpecialization / GetSpecializationInfo（通用正式服框架）
--   3) 经典 GetTalentTabInfo 三系点数（旧客户端兜底）
local function DetectPrimaryTalentTab()
	local traitTab, traitName, traitPts = DetectTraitTree()
	if traitTab then return traitTab, traitName, traitPts, "trait" end

	local getSpec = (C_SpecializationInfo and C_SpecializationInfo.GetSpecialization) or GetSpecialization
	local getSpecInfo = (C_SpecializationInfo and C_SpecializationInfo.GetSpecializationInfo) or GetSpecializationInfo
	if getSpec then
		local ok, idx = pcall(getSpec)
		idx = ok and PublicNumber(idx) or nil
		if idx and idx >= 1 and idx <= 4 then
			local specName, specID = nil, nil
			if getSpecInfo then
				local ok2, r1, r2, r3, r4, r5 = pcall(getSpecInfo, idx)
				if ok2 then
					specID = PublicNumber(r1)
					-- 标准返回 (specID, name, ...)；部分框架把职责放在第 2 位，这里跳过角色词取真正的系名
					for _, v in ipairs({ r2, r3, r4, r5 }) do
						local s = PublicString(v)
						if s and s ~= "DAMAGER" and s ~= "TANK" and s ~= "HEALER" and s ~= "NONE" then
							specName = s
							break
						end
					end
				end
			end
			return idx, specName, nil, "spec", specID
		end
	end

	if GetTalentTabInfo then
		local numTabs = (GetNumTalentTabs and GetNumTalentTabs()) or 3
		local bestTab, bestPts, bestName = nil, 0, nil
		for i = 1, numTabs do
			local ok, a, b, c, d, e = pcall(GetTalentTabInfo, i)
			if ok then
				local tabName, pts
				if type(a) == "number" and type(b) == "string" and type(e) == "number" then
					-- 现代怀旧/无限服返回: id, name, description, icon, pointsSpent
					tabName, pts = b, e
				elseif type(a) == "string" and type(c) == "number" then
					-- 经典1.12返回: name, icon, pointsSpent
					tabName, pts = a, c
				elseif type(a) == "string" and type(e) == "number" then
					tabName, pts = a, e
				end
				pts = pts and PublicNumber(pts) or nil
				if pts and pts > bestPts then
					bestPts = pts
					bestTab = i
					bestName = PublicString(tabName)
				end
			end
		end
		if bestTab and bestPts > 0 then
			return bestTab, bestName, bestPts, "tab"
		end
	end

	return nil, nil, 0
end

local function GetClassProfile()
	local _, classFile = UnitClass("player")
	classFile = classFile or "WARRIOR"
	local base = CLASS_PROFILE[classFile] or CLASS_PROFILE.WARRIOR
	local profile = {
		label         = base.label,
		role          = base.role,
		hasMana       = base.hasMana,
		isMeleeWeapon = base.isMeleeWeapon,
		isRogue       = base.isRogue,
		isHunter      = base.isHunter,
		isMage        = base.isMage,
	}

	-- 所有职业都记下主天赋系：战/骑/德的「仅坦克」判定要用（泰坦合剂）
	local mainTab, mainTabName, mainTabPts, mainSource, specID = DetectPrimaryTalentTab()
	profile.tab = mainTab
	profile.tabName = mainTabName
	profile.source = mainSource
	if type(mainTabName) == "string" and mainTabName ~= "" then
		profile.specName = mainTabName
	end

	local hybrid = HYBRID_SPECS[classFile]
	if hybrid then
		local tabIdx, tabName = mainTab, mainTabName
		local chosen = nil
		-- 1) 原生 specID 精确匹配（正式服/正式服框架，含德鲁伊 4 系守护）
		if specID then
			local byID = SPEC_ID_SPEC[specID]
			if byID and byID.class == classFile then
				chosen = { specName = byID.specName, role = byID.role }
			end
		end
		-- 2) 按客户端返回的系名校准（平衡/野性战斗/恢复/守护/Elemental/...）
		if not chosen and type(tabName) == "string" then
			if tabName:find(L("恢复")) or tabName:find(L("神圣")) or tabName:find(L("戒律")) or tabName:find("Restoration") or tabName:find("Holy") or tabName:find("Discipline") then
				chosen = { specName = tabName, role = "healer" }
			elseif tabName:find(L("平衡")) or tabName:find(L("元素")) or tabName:find(L("暗影")) or tabName:find("Balance") or tabName:find("Elemental") or tabName:find("Shadow") then
				chosen = { specName = tabName, role = "caster" }
			elseif tabName:find(L("野性")) or tabName:find(L("增强")) or tabName:find(L("守护")) or tabName:find("Feral") or tabName:find("Enhancement") or tabName:find("Guardian") then
				chosen = { specName = tabName, role = "feral" }
			elseif tabName:find(L("惩戒")) or tabName:find(L("防护")) or tabName:find("Retribution") or tabName:find("Protection") then
				chosen = { specName = tabName, role = "warrior" }
			end
		end
		-- 3) 天赋系序号兜底
		if not chosen and tabIdx then
			chosen = hybrid[tabIdx]
		end
		if chosen then
			profile.role = chosen.role
			profile.specName = chosen.specName
			profile.label = base.label .. "·" .. chosen.specName
		end
	end

	return profile, classFile
end

-- 真正的坦克判定：防战 / 防骑 / 熊德
-- 优先看客户端给的天赋系名（防护/守护/Protection/Guardian），拿不到再退回天赋页序号
local function IsTankProfile(profile, classFile)
	local name = profile.specName or profile.tabName
	if type(name) == "string" and name ~= "" then
		if name:find(L("防护")) or name:find("Protection")
			or name:find(L("守护")) or name:find("Guardian") then
			return true
		end
	end
	if classFile == "WARRIOR" then return profile.tab == 3 end   -- 武器/狂暴/防护
	if classFile == "PALADIN" then return profile.tab == 2 end   -- 神圣/防护/惩戒
	if classFile == "DRUID"   then return profile.tab == 2 end   -- 平衡/野性（熊）/恢复
	return false
end

-- 供其他模块复用：返回主修天赋系序号、系名、投入点数、来源（trait/spec/tab）、原生 specID
function Prep.GetPrimaryTalentTab()
	local tab, tabName, pts, source, specID = DetectPrimaryTalentTab()
	return tab, tabName, pts, source, specID
end

-- 给 /tcd diag 输出当前职业/天赋识别结果（via = trait / spec / tab）
function Prep.GetProfileDebug()
	local ok, profile, classFile = pcall(GetClassProfile)
	if not ok or type(profile) ~= "table" then return "unknown" end
	return string.format("%s (class=%s, tab=%s, name=%s, role=%s, via=%s)",
		tostring(profile.label), tostring(classFile), tostring(profile.tab),
		tostring(profile.specName), tostring(profile.role), tostring(profile.source))
end

-- ===================== Auctionator 价格与一键搜索桥接 =====================
function Prep.HasPriceSource()
	return Auctionator and Auctionator.API and Auctionator.API.v1
		and type(Auctionator.API.v1.GetAuctionPriceByItemID) == "function"
end

function Prep.GetAHPrice(itemID)
	if not itemID then return nil end
	if Prep.HasPriceSource() then
		local ok, price = pcall(Auctionator.API.v1.GetAuctionPriceByItemID, ADDON_NAME, itemID)
		if ok and type(price) == "number" and price > 0 then
			return price
		end
	end
	return nil
end

function Prep.IsAHOpen()
	if AuctionHouseFrame and AuctionHouseFrame:IsShown() then return true end
	if AuctionFrame and AuctionFrame:IsShown() then return true end
	return false
end

function Prep.SearchAtAH(itemName, needQty)
	if not itemName or itemName == "" then return false end
	if not Prep.IsAHOpen() then return false end
	local api = Auctionator and Auctionator.API and Auctionator.API.v1
	if api and type(api.MultiSearchAdvanced) == "function" then
		local term = {
			searchString = itemName,
			isExact      = true,
		}
		if type(needQty) == "number" and needQty > 0 then
			term.quantity = math.floor(needQty)
		end
		local ok = pcall(api.MultiSearchAdvanced, ADDON_NAME, { term })
		if ok then return true end
	end
	if api and type(api.MultiSearchExact) == "function" then
		local ok = pcall(api.MultiSearchExact, ADDON_NAME, { itemName })
		if ok then return true end
	end
	if AuctionHouseFrame and AuctionHouseFrame.SearchBar and AuctionHouseFrame.SearchBar.SearchBox then
		local box = AuctionHouseFrame.SearchBar.SearchBox
		box:SetText(itemName)
		if AuctionHouseFrame.SearchBar.StartSearch then
			pcall(AuctionHouseFrame.SearchBar.StartSearch, AuctionHouseFrame.SearchBar)
			return true
		end
	end
	return false
end

-- 一键把当前所有不满1组的缺项（带精确补货数量）送入 Auctionator 临时购物清单
function Prep.SearchAllMissingAtAH(res)
	if not res or not Prep.IsAHOpen() then return false, 0 end
	local api = Auctionator and Auctionator.API and Auctionator.API.v1
	if not (api and type(api.MultiSearchAdvanced) == "function") then return false, 0 end

	local terms = {}
	local seen = {}
	local function addItem(name, count, stack, skipAH)
		if skipAH or not name or name == "" or seen[name] then return end
		local need = math.max(0, (stack or 1) - (count or 0))
		if need > 0 then
			seen[name] = true
			table.insert(terms, {
				searchString = name,
				isExact      = true,
				quantity     = math.floor(need),
			})
		end
	end

	for _, slot in ipairs(res.top3 or {}) do
		local primary = slot.items and slot.items[1]
		if primary and not slot.anyOk and not primary.ok then
			addItem(primary.name, primary.count, primary.stack, false)
		end
	end
	for _, e in ipairs(res.essentials or {}) do
		if not e.ok then
			-- 灵魂碎片不可交易，跳过拍卖行搜索
			local isShard = (e.name == L("灵魂碎片"))
			addItem(e.searchName or e.name, e.count, e.stack, isShard)
		end
	end
	for _, e in ipairs(res.raid or {}) do
		if not e.ok then addItem(e.searchName or e.name, e.count, e.carry, false) end
	end
	for _, c in ipairs(res.camp or {}) do
		if not c.ok then addItem(c.searchName or c.item, c.count, 1, false) end
	end

	if #terms == 0 then return true, 0 end
	local ok = pcall(api.MultiSearchAdvanced, ADDON_NAME, terms)
	return ok, #terms
end

function Prep.FormatMoney(copper)
	if not copper or copper <= 0 then return L("|cff7a8090待扫AH|r") end
	local g = math.floor(copper / 10000)
	local s = math.floor((copper % 10000) / 100)
	local c = math.floor(copper % 100)
	if g > 0 then
		return string.format(L("|cffffd700%d金|r|cffc7c7cf%02d银|r"), g, s)
	elseif s > 0 then
		return string.format(L("|cffc7c7cf%d银|r|cffeda55f%02d铜|r"), s, c)
	else
		return string.format(L("|cffeda55f%d铜|r"), c)
	end
end

function Prep.FormatMoneyCompact(copper)
	if not copper or copper <= 0 then return "--" end
	local g = math.floor(copper / 10000)
	local s = math.floor((copper % 10000) / 100)
	local c = math.floor(copper % 100)
	if g > 0 then
		return string.format(L("%d金%02d银"), g, s)
	elseif s > 0 then
		return string.format(L("%d银%02d铜"), s, c)
	else
		return string.format(L("%d铜"), c)
	end
end

-- NPC 商人固定价兜底（瓶子/香料/泉水，拍卖行没扫到时也能精确算材料成本）
local VENDOR_PRICES = {
	[3371] = 40,   -- 空瓶 40铜
	[3372] = 400,  -- 铅瓶 4银
	[8925] = 5000, -- 水晶瓶 50银
	[159]  = 5,    -- 清凉的泉水
	[2678] = 10,   -- 甜香料
	[2692] = 40,   -- 辣椒
	[3713] = 160,  -- 舒缓香料（Soothing Spices, 3713）
}

-- 配方材料表：itemID -> { yield = 产出个数, mats = { { id, qty, fallbackName }, ... } }
local RECIPE_MATS = {
	-- 烹饪食物
	[787]   = { yield = 1, mats = { { 6303, 1, L("新鲜的滑皮鲭鱼") } } },
	[5527]  = { yield = 1, mats = { { 5504, 1, L("有腥味的蚌肉") }, { 2692, 1, L("辣椒") } } },
	[21072] = { yield = 1, mats = { { 21071, 1, L("新鲜的鼠尾鱼") }, { 2678, 1, L("甜香料") } } },
	[8364]  = { yield = 1, mats = { { 8365, 1, L("新鲜的秘银冠鳟") } } },
	[21217] = { yield = 1, mats = { { 21153, 1, L("新鲜的大鼠尾鱼") }, { 2692, 1, L("辣椒") } } },
	[13927] = { yield = 1, mats = { { 13754, 1, L("新鲜的光滑大鱼") }, { 3713, 1, L("舒心草") } } },
	[6887]  = { yield = 1, mats = { { 4603, 1, L("新鲜的斑点黄尾鱼") } } },
	[13931] = { yield = 1, mats = { { 13759, 1, L("新鲜的夜鳍鲷鱼") }, { 159, 1, L("清凉的泉水") } } },
	[13928] = { yield = 1, mats = { { 13755, 1, L("新鲜的冬鱿鱼") }, { 3713, 1, L("舒心草") } } },
	[13932] = { yield = 1, mats = { { 13760, 1, L("新鲜的阳鳞鲑鱼") } } },
	[13929] = { yield = 1, mats = { { 13756, 1, L("新鲜的夏日鲈鱼") }, { 2692, 2, L("辣椒") } } },
	[18254] = { yield = 1, mats = { { 18255, 1, L("洛恩塔姆地薯") }, { 3713, 1, L("舒心草") } } },
	[20452] = { yield = 1, mats = { { 20424, 1, L("沙虫的肉") }, { 3713, 1, L("舒心草") } } },
	[13935] = { yield = 1, mats = { { 13889, 1, L("新鲜的白鳞鲑鱼") }, { 3713, 1, L("舒心草") } } },

	-- 敏捷 / 力量 / 法伤 / 回蓝药剂
	[2457]  = { yield = 1, mats = { { 765, 1, L("银叶草") }, { 2452, 1, L("迅蓟叶") }, { 3371, 1, L("空瓶") } } },
	[3390]  = { yield = 1, mats = { { 3355, 1, L("野钢花") }, { 2452, 1, L("迅蓟叶") }, { 3372, 1, L("铅瓶") } } },
	[8949]  = { yield = 1, mats = { { 3820, 1, L("荆棘藻") }, { 3821, 1, L("金棘草") }, { 3372, 1, L("铅瓶") } } },
	[9187]  = { yield = 1, mats = { { 8838, 1, L("太阳草") }, { 3821, 1, L("金棘草") }, { 8925, 1, L("水晶瓶") } } },
	[13452] = { yield = 1, mats = { { 13465, 2, L("山鼠草") }, { 13466, 2, L("瘟疫花") }, { 8925, 1, L("水晶瓶") } } },

	[2454]  = { yield = 1, mats = { { 2449, 1, L("地根草") }, { 765, 1, L("银叶草") }, { 3371, 1, L("空瓶") } } },
	[3391]  = { yield = 1, mats = { { 2449, 1, L("地根草") }, { 3356, 1, L("皇血草") }, { 3372, 1, L("铅瓶") } } },
	[9206]  = { yield = 1, mats = { { 8838, 1, L("太阳草") }, { 8846, 1, L("格罗姆之血") }, { 8925, 1, L("水晶瓶") } } },

	[3383]  = { yield = 1, mats = { { 785, 1, L("魔皇草") }, { 2450, 2, L("石南草") }, { 3371, 1, L("空瓶") } } },
	[9179]  = { yield = 1, mats = { { 8839, 1, L("盲目草") }, { 3358, 1, L("卡德加的胡须") }, { 8925, 1, L("水晶瓶") } } },
	[9155]  = { yield = 1, mats = { { 8839, 1, L("盲目草") }, { 3821, 1, L("金棘草") }, { 8925, 1, L("水晶瓶") } } },
	[13454] = { yield = 1, mats = { { 13463, 2, L("梦叶草") }, { 13465, 1, L("山鼠草") }, { 8925, 1, L("水晶瓶") } } },
	[20007] = { yield = 1, mats = { { 13463, 1, L("梦叶草") }, { 13466, 2, L("瘟疫花") }, { 8925, 1, L("水晶瓶") } } },

	-- 磨刀石 & 巫师/法力之油
	[2862]  = { yield = 1, mats = { { 2835, 1, L("劣质的石头") } } },
	[2863]  = { yield = 1, mats = { { 2836, 1, L("粗糙的石头") } } },
	[2871]  = { yield = 1, mats = { { 2838, 1, L("沉重的石头") } } },
	[7964]  = { yield = 1, mats = { { 7912, 1, L("坚固的石头") } } },
	[12404] = { yield = 1, mats = { { 12365, 1, L("厚重的石头") } } },
	[18262] = { yield = 1, mats = { { 7067, 2, L("元素之土") }, { 12365, 3, L("厚重的石头") } } },

	[20744] = { yield = 1, mats = { { 10940, 1, L("奇异之尘") }, { 17034, 1, L("枫树种子") }, { 3371, 1, L("空瓶") } } },
	[20746] = { yield = 1, mats = { { 11137, 1, L("幻象之尘") }, { 17035, 2, L("荆棘种子") }, { 3372, 1, L("铅瓶") } } },
	[20749] = { yield = 1, mats = { { 14344, 2, L("大块魔光碎片") }, { 4625, 3, L("火焰花") }, { 18256, 1, L("灌魔之瓶") } } },
	[20745] = { yield = 1, mats = { { 11083, 1, L("灵魂之尘") }, { 17034, 2, L("枫树种子") }, { 3372, 1, L("铅瓶") } } },
	[20747] = { yield = 1, mats = { { 11176, 1, L("梦境之尘") }, { 8831, 1, L("紫莲花") }, { 8925, 1, L("水晶瓶") } } },
	[20748] = { yield = 1, mats = { { 14344, 2, L("大块魔光碎片") }, { 8831, 3, L("紫莲花") }, { 18256, 1, L("灌魔之瓶") } } },

	-- 红瓶 & 蓝瓶
	[118]   = { yield = 1, mats = { { 2447, 1, L("宁神花") }, { 765, 1, L("银叶草") }, { 3371, 1, L("空瓶") } } },
	[858]   = { yield = 1, mats = { { 118, 1, L("初级治疗药水") }, { 2450, 1, L("石南草") } } },
	[929]   = { yield = 1, mats = { { 2453, 1, L("跌打草") }, { 2450, 1, L("石南草") }, { 3372, 1, L("铅瓶") } } },
	[1710]  = { yield = 1, mats = { { 3357, 1, L("活根草") }, { 3356, 1, L("皇血草") }, { 3372, 1, L("铅瓶") } } },
	[3928]  = { yield = 1, mats = { { 8838, 1, L("太阳草") }, { 3358, 1, L("卡德加的胡须") }, { 8925, 1, L("水晶瓶") } } },
	[13446] = { yield = 1, mats = { { 13464, 2, L("黄金参") }, { 13465, 1, L("山鼠草") }, { 8925, 1, L("水晶瓶") } } },

	[2455]  = { yield = 1, mats = { { 785, 1, L("魔皇草") }, { 2447, 1, L("宁神花") }, { 3371, 1, L("空瓶") } } },
	[3385]  = { yield = 1, mats = { { 785, 1, L("魔皇草") }, { 3820, 1, L("荆棘藻") }, { 3371, 1, L("空瓶") } } },
	[3827]  = { yield = 1, mats = { { 3820, 1, L("荆棘藻") }, { 3356, 1, L("皇血草") }, { 3372, 1, L("铅瓶") } } },
	[6149]  = { yield = 1, mats = { { 3358, 1, L("卡德加的胡须") }, { 3821, 1, L("金棘草") }, { 3372, 1, L("铅瓶") } } },
	[13443] = { yield = 1, mats = { { 8838, 1, L("太阳草") }, { 8839, 1, L("盲目草") }, { 8925, 1, L("水晶瓶") } } },
	[13444] = { yield = 1, mats = { { 13463, 2, L("梦叶草") }, { 13467, 1, L("冰盖草") }, { 8925, 1, L("水晶瓶") } } },

	-- 合剂（12/12 热修后：主料 20、副料 6、黑莲花 1）
	[13510] = { yield = 1, mats = { { 8846, 20, L("格罗姆之血") }, { 13423, 6, L("石鳞鱼油") }, { 13468, 1, L("黑莲花") }, { 8925, 1, L("水晶瓶") } } },
	[13511] = { yield = 1, mats = { { 13463, 20, L("梦叶草") }, { 13467, 6, L("冰盖草") }, { 13468, 1, L("黑莲花") }, { 8925, 1, L("水晶瓶") } } },
	[13512] = { yield = 1, mats = { { 13463, 20, L("梦叶草") }, { 13465, 6, L("山鼠草") }, { 13468, 1, L("黑莲花") }, { 8925, 1, L("水晶瓶") } } },
	[13513] = { yield = 1, mats = { { 13467, 20, L("冰盖草") }, { 13465, 6, L("山鼠草") }, { 13468, 1, L("黑莲花") }, { 8925, 1, L("水晶瓶") } } },

	-- 海加尔合剂（本服新增，配方见炼金 1293559~1293562）
	[274273] = { yield = 1, mats = { { 248822, 1, L("死亡莲花") }, { 248821, 12, L("恶魔贤者") }, { 13464, 9, L("黄金参") }, { 18256, 1, L("灌魔之瓶") } } },
	[274274] = { yield = 1, mats = { { 248822, 1, L("死亡莲花") }, { 248821, 18, L("恶魔贤者") }, { 13465, 6, L("山鼠草") }, { 18256, 1, L("灌魔之瓶") } } },
	[274275] = { yield = 1, mats = { { 248822, 1, L("死亡莲花") }, { 248823, 12, L("梦魇草") }, { 13463, 9, L("梦叶草") }, { 18256, 1, L("灌魔之瓶") } } },
	[274276] = { yield = 1, mats = { { 248822, 1, L("死亡莲花") }, { 248823, 18, L("梦魇草") }, { 13467, 6, L("冰盖草") }, { 18256, 1, L("灌魔之瓶") } } },
}

-- 计算单个成品的实时材料成本（返回 totalCost, detailList）
function Prep.GetMatCost(itemID)
	local recipe = RECIPE_MATS[itemID]
	if not recipe then return nil, nil end
	local total = 0
	local missingPrice = false
	local details = {}
	for _, m in ipairs(recipe.mats) do
		local mid, qty, fname = m[1], m[2], m[3]
		local unitPrice = Prep.GetAHPrice(mid) or VENDOR_PRICES[mid]
		if not unitPrice then
			missingPrice = true
		else
			total = total + unitPrice * qty
		end
		table.insert(details, {
			id    = mid,
			name  = ClientItemName(mid) or fname,
			qty   = qty,
			price = unitPrice,
		})
	end
	if missingPrice then
		return nil, details
	end
	local yield = recipe.yield or 1
	return math.floor(total / yield), details
end

-- ===================== 物品数量 & 图标辅助 =====================
local function GetBagCount(itemID)
	if not itemID then return 0 end
	if C_Item and C_Item.GetItemCount then
		local ok, n = pcall(C_Item.GetItemCount, itemID)
		if ok and type(n) == "number" then return n end
	end
	if GetItemCount then
		local ok, n = pcall(GetItemCount, itemID)
		if ok and type(n) == "number" then return n end
	end
	return 0
end

local function GetItemIconSafe(itemID, fallback)
	if itemID then
		if C_Item and C_Item.GetItemIconByID then
			local ok, icon = pcall(C_Item.GetItemIconByID, itemID)
			if ok and icon then return icon end
		end
		if GetItemIcon then
			local ok, icon = pcall(GetItemIcon, itemID)
			if ok and icon then return icon end
		end
	end
	return fallback or 134400
end

-- 读取物品真实「一组最大堆叠数」（1背包格），未缓存时用兜底值
local function GetStackSize(itemID, fallback)
	if itemID then
		local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
		if getInfo then
			local ok, _, _, _, _, _, _, _, stackCount = pcall(getInfo, itemID)
			if ok and type(stackCount) == "number" and stackCount > 0 then
				return stackCount
			end
		end
	end
	return fallback or 1
end

local function DefaultStackForGroup(group, id)
	if group == "food" then return 20 end
	if group == "elixir_agi" or group == "elixir_str" or group == "elixir_sp" or group == "elixir_regen" then return 5 end
	if group == "weapon" then
		-- 巫师/法力之油默认 5 个一组，磨刀石/平衡石默认 20 个一组
		if id and id >= 20744 and id <= 20749 then return 5 end
		return 20
	end
	return 5
end

local function GetRealItemName(itemID, fallback)
	if itemID then
		local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
		if getInfo then
			local ok, name = pcall(getInfo, itemID)
			if ok and type(name) == "string" and name ~= "" then
				return name
			end
		end
	end
	return fallback
end

-- 扫描背包中所有物品名称，用于关键词匹配无限服专属营地设施 & 职业耗材
local function ScanBagNames()
	local names = {}
	local numBags = NUM_BAG_SLOTS or 4
	local getNumSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
	local getItemInfo = (C_Container and C_Container.GetContainerItemInfo)
	local getItemLink = (C_Container and C_Container.GetContainerItemLink) or GetContainerItemLink

	if not getNumSlots then return names end
	for bag = 0, numBags do
		local slots = getNumSlots(bag) or 0
		for slot = 1, slots do
			local link, count
			if getItemInfo then
				local info = getItemInfo(bag, slot)
				if info then
					link = info.hyperlink
					count = info.stackCount or 1
				end
			elseif getItemLink then
				link = getItemLink(bag, slot)
				count = 1
				-- 老客户端没有 C_Container 时，用 GetContainerItemInfo 取真实堆叠数量，避免整叠只算 1 个
				if GetContainerItemInfo then
					local _, stackCount = GetContainerItemInfo(bag, slot)
					if type(stackCount) == "number" and stackCount > 0 then count = stackCount end
				end
			end
			if link then
				local itemName = link:match("%[(.-)%]")
				if itemName and itemName ~= "" then
					names[itemName] = (names[itemName] or 0) + (count or 1)
				end
			end
		end
	end
	return names
end

local function CountByKeywords(bagNames, keywords)
	local total = 0
	for itemName, cnt in pairs(bagNames) do
		for _, kw in ipairs(keywords) do
			if itemName:find(kw, 1, true) then
				total = total + cnt
				break
			end
		end
	end
	return total
end

-- 轻量弹药计数：只扫背包，不走整套备品/拍卖行计算，供主文件做「少于1000发」实时报警
function Prep.CountAmmo()
	local profile = GetClassProfile()
	if not profile or not profile.isHunter then return nil end
	local bagNames = ScanBagNames()
	return CountByKeywords(bagNames, { L("箭"), L("子弹"), L("弹丸"), L("铅弹") })
end

-- ===================== 无限服当前等级最实用消耗品库（严格按职业职责筛选，无冲突） =====================
-- 每个职责精准匹配 3 个可同时生效的顶级槽位，绝不推荐无用属性（如不给猎人推力量/回血）：
--   "food"         : 无限服改版战斗食物（+5%杀怪经验）
--   "elixir_agi"   : 敏捷/猫鼬药剂（猎人 / 盗贼 / 野德 / 增强萨 / 战士）
--   "elixir_str"   : 力量/巨人药剂（仅战士 / 惩戒防骑 / 盗贼 / 野德 / 增强萨；绝不给猎人！）
--   "elixir_sp"    : 法伤/智力药剂（法系 / 治疗；40级前猎人可用智力续航）
--   "elixir_regen" : 魔血药水（法系 / 治疗 / 40+猎人回蓝神器；已彻底移除巨魔之血与护甲！）
--   "weapon"       : 武器附魔（仅战士/惩戒防骑磨刀石；法系巫师油；治疗法力油）
local ALL_PHYS = { warrior = 1, rogue = 1, hunter = 1, feral = 1 }
local MELEE_STR = { warrior = 1, rogue = 1, feral = 1 } -- 力量转攻强的近战（不含猎人！）
local AGI_DPS = { hunter = 1, rogue = 1, feral = 1, warrior = 1 }

local VALUE_CATALOG = {
	-- ---------- 无限服改版烹饪食物（group = "food"） ----------
	{ id = 787,   name = L("滑皮鲭鱼"),       group = "food", groupLabel = L("食物"), roles = ALL_PHYS,                        req = 1,  max = 26, power = 30,  effect = L("+6攻强 +5%经验") },
	{ id = 5527,  name = L("地精芥末蘸蚌肉"), group = "food", groupLabel = L("食物"), roles = { warrior=1, rogue=1, hunter=1, feral=1, caster=1, healer=1 }, req = 15, max = 34, power = 34, effect = L("+5耐力 +5%经验") },
	{ id = 21072, name = L("烤鼠尾鱼"),     group = "food", groupLabel = L("食物"), roles = { caster = 1, healer = 1 },      req = 10, max = 34, power = 40,  effect = L("法系回蓝 +5%经验") },
	{ id = 8364,  name = L("秘银冠鳟"),       group = "food", groupLabel = L("食物"), roles = ALL_PHYS,                        req = 25, max = 42, power = 60,  effect = L("+20攻强 +5%经验") },
	{ id = 21217, name = L("美味鼠尾鱼"),     group = "food", groupLabel = L("食物"), roles = { caster = 1, healer = 1 },      req = 30, max = 42, power = 56,  effect = L("+7法伤/治疗 +5%经验") },
	{ id = 13927, name = L("煮熟的光滑大鱼"), group = "food", groupLabel = L("食物"), roles = ALL_PHYS,                        req = 35, max = 54, power = 82,  effect = L("+30攻强 +5%经验") },
	{ id = 6887,  name = L("斑点黄尾鱼"),     group = "food", groupLabel = L("食物"), roles = { caster = 1, healer = 1 },      req = 35, max = 60, power = 92,  effect = L("+22法伤/治疗 +5%经验") },
	{ id = 13931, name = L("夜鳞鱼汤"),       group = "food", groupLabel = L("食物"), roles = { healer = 1, caster = 1 },      req = 35, max = 60, power = 86,  effect = L("5秒回8蓝 +5%经验") },
	{ id = 13928, name = L("烤鱿鱼"),         group = "food", groupLabel = L("食物"), roles = ALL_PHYS,                        req = 35, max = 60, power = 85,  effect = L("+1%暴击 +5%经验") },
	{ id = 13932, name = L("水煮阳鳞鲑鱼"),   group = "food", groupLabel = L("食物"), roles = ALL_PHYS,                        req = 35, max = 60, power = 102, effect = L("+40攻强 +5%经验") },
	{ id = 13929, name = L("烟熏鲈鱼"),       group = "food", groupLabel = L("食物"), roles = { caster = 1 },                  req = 35, max = 60, power = 84,  effect = L("+1%法暴 +5%经验") },
	{ id = 18254, name = L("洛恩塔姆薯块"),   group = "food", groupLabel = L("食物"), roles = { caster = 1, healer = 1 },      req = 35, max = 60, power = 76,  effect = L("+10智力 +5%经验") },
	{ id = 20452, name = L("沙漠肉丸子"),     group = "food", groupLabel = L("食物"), roles = { warrior = 1, feral = 1 },      req = 45, max = 60, power = 98,  effect = L("+20力量 +5%经验") },
	{ id = 13935, name = L("烤鲑鱼"),         group = "food", groupLabel = L("食物"), roles = { caster = 1, healer = 1 },      req = 45, max = 60, power = 108, effect = L("+28法伤/治疗 +5%经验") },

	-- ---------- 敏捷 / 猫鼬药剂（group = "elixir_agi"，猎人/盗贼/野德/增强萨核心！） ----------
	{ id = 2457,  name = L("初级敏捷药剂"),   group = "elixir_agi", groupLabel = L("敏捷药剂"), roles = { hunter = 1, rogue = 1, feral = 1 }, req = 2,  max = 22, power = 40,  effect = L("+4敏捷") },
	{ id = 3390,  name = L("次级敏捷药剂"),   group = "elixir_agi", groupLabel = L("敏捷药剂"), roles = { hunter = 1, rogue = 1, feral = 1 }, req = 18, max = 34, power = 60,  effect = L("+8敏捷") },
	{ id = 8949,  name = L("敏捷药剂"),       group = "elixir_agi", groupLabel = L("敏捷药剂"), roles = AGI_DPS,                            req = 27, max = 45, power = 78,  effect = L("+15敏捷") },
	{ id = 9187,  name = L("强效敏捷药剂"),   group = "elixir_agi", groupLabel = L("敏捷药剂"), roles = AGI_DPS,                            req = 38, max = 60, power = 94,  effect = L("+25敏捷") },
	{ id = 13452, name = L("猫鼬药剂"),       group = "elixir_agi", groupLabel = L("敏捷药剂"), roles = AGI_DPS,                            req = 46, max = 60, power = 110, effect = L("+25敏 +2%暴击") },

	-- ---------- 力量 / 巨人药剂（group = "elixir_str"，仅近战物理，绝不推给猎人！） ----------
	{ id = 2454,  name = L("初级力量药剂"),   group = "elixir_str", groupLabel = L("力量药剂"), roles = MELEE_STR, req = 1,  max = 26, power = 36,  effect = L("+4力量") },
	{ id = 3391,  name = L("食人魔力量药剂"), group = "elixir_str", groupLabel = L("力量药剂"), roles = MELEE_STR, req = 20, max = 48, power = 62,  effect = L("+8力量") },
	{ id = 9206,  name = L("强效力量药剂"),       group = "elixir_str", groupLabel = L("力量药剂"), roles = MELEE_STR, req = 48, max = 60, power = 98,  effect = L("+25力量") },

	-- ---------- 法伤 / 智力药剂（group = "elixir_sp"） ----------
	{ id = 3383,  name = L("智慧药剂"),       group = "elixir_sp",  groupLabel = L("智力药剂"), roles = { caster = 1, healer = 1, hunter = 1 }, req = 10, max = 38, power = 48,  effect = L("+6智力") },
	{ id = 9179,  name = L("强效聪颖药剂"),   group = "elixir_sp",  groupLabel = L("智力药剂"), roles = { caster = 1, healer = 1, hunter = 1 }, req = 37, max = 60, power = 84,  effect = L("+25智力") },
	{ id = 9155,  name = L("奥法药剂"),       group = "elixir_sp",  groupLabel = L("法伤药剂"), roles = { caster = 1 },                         req = 37, max = 52, power = 90,  effect = L("+20法伤") },
	{ id = 13454, name = L("强效奥法药剂"),   group = "elixir_sp",  groupLabel = L("法伤药剂"), roles = { caster = 1 },                         req = 47, max = 60, power = 108, effect = L("+35法伤") },

	-- ---------- 回蓝续航药水（group = "elixir_regen"，法系 / 治疗 / 40+猎人） ----------
	{ id = 20007, name = L("魔血药剂"),       group = "elixir_regen", groupLabel = L("回蓝药剂"), roles = { caster = 1, healer = 1, hunter = 1 }, req = 40, max = 60, power = 92, effect = L("5秒回12蓝") },

	-- ---------- 武器临时附魔（group = "weapon"） ----------
	{ id = 2862,  name = L("劣质磨刀石"),     group = "weapon", groupLabel = L("武器附魔"), roles = { warrior = 1 }, req = 1,  max = 12, power = 32, effect = L("+2武器伤害") },
	{ id = 2863,  name = L("粗制磨刀石"),     group = "weapon", groupLabel = L("武器附魔"), roles = { warrior = 1 }, req = 5,  max = 22, power = 44, effect = L("+3武器伤害") },
	{ id = 2871,  name = L("重磨刀石"),       group = "weapon", groupLabel = L("武器附魔"), roles = { warrior = 1 }, req = 15, max = 32, power = 58, effect = L("+4武器伤害") },
	{ id = 7964,  name = L("坚固的磨刀石"),   group = "weapon", groupLabel = L("武器附魔"), roles = { warrior = 1 }, req = 25, max = 42, power = 72, effect = L("+6武器伤害") },
	{ id = 12404, name = L("致密磨刀石"),     group = "weapon", groupLabel = L("武器附魔"), roles = { warrior = 1 }, req = 35, max = 60, power = 88, effect = L("+8武器伤害") },
	{ id = 18262, name = L("元素磨刀石"),     group = "weapon", groupLabel = L("武器附魔"), roles = { warrior = 1 }, req = 50, max = 60, power = 100, effect = L("+2%近战暴击") },

	{ id = 20744, name = L("初级巫师之油"),   group = "weapon", groupLabel = L("武器附魔"), roles = { caster = 1 },             req = 5,  max = 35, power = 52,  effect = L("+8法伤") },
	{ id = 20746, name = L("次级巫师之油"),   group = "weapon", groupLabel = L("武器附魔"), roles = { caster = 1 },             req = 30, max = 50, power = 76,  effect = L("+16法伤") },
	{ id = 20749, name = L("卓越巫师之油"),   group = "weapon", groupLabel = L("武器附魔"), roles = { caster = 1 },             req = 45, max = 60, power = 102, effect = L("+36法伤 +1%暴") },
	{ id = 20745, name = L("初级法力之油"),   group = "weapon", groupLabel = L("武器附魔"), roles = { healer = 1 },             req = 20, max = 40, power = 54,  effect = L("5秒回4蓝") },
	{ id = 20747, name = L("次级法力之油"),   group = "weapon", groupLabel = L("武器附魔"), roles = { healer = 1 },             req = 40, max = 60, power = 78,  effect = L("5秒回8蓝") },
	{ id = 20748, name = L("卓越法力之油"),   group = "weapon", groupLabel = L("武器附魔"), roles = { healer = 1 },             req = 45, max = 60, power = 100, effect = L("5秒回12蓝 +25治疗") },
}

-- ===================== 团本必备（满级向：合剂 + 药剂） =====================
-- 与「出门备品 Top3」互补：Top3 是练级路上性价比最高的三件，这里是一次 Raid 的整套消耗。
--   flask  : 合剂，同时只能保有一种，死亡不掉（2 小时）
--   elixir : 药剂，30 分钟，可与合剂共存（战斗/守护各一）
-- roles  : 该条给哪些职责（warrior/rogue/hunter/feral/caster/healer）
-- classes: 可选，限定职业（如自然能量药剂只给萨满/德鲁伊）
-- tanksOnly: 可选，只给真正的坦克（防战 / 防骑 / 熊德，见 IsTankProfile）
-- req    : 需要等级，不够不显示；carry = 一晚上（2~3 小时，含 wipe 预留）建议携带数量
local RAID_ESSENTIALS = {
	-- ---------- 合剂 ----------
	{ id = 13510, name = L("泰坦合剂"), kind = "flask", req = 50, carry = 2, roles = { warrior = 1, feral = 1 }, tanksOnly = true, effect = L("+1200 血上限 · 2h") },
	{ id = 13511, name = L("精炼智慧合剂"), kind = "flask", req = 50, carry = 2, roles = { healer = 1 },                             effect = L("+2000 蓝上限 · 2h") },
	{ id = 13512, name = L("超级能量合剂"), kind = "flask", req = 50, carry = 2, roles = { caster = 1 },                             effect = L("+150 法伤 · 2h") },
	{ id = 13513, name = L("多重抗性合剂"), kind = "flask", req = 50, carry = 1, roles = { warrior = 1, healer = 1 },                effect = L("+25 全抗 · 2h") },
	{ id = 274273, name = L("自然精准合剂"), kind = "flask", req = 55, carry = 2, roles = { hunter = 1, caster = 1 },                effect = L("+30 耐 · 命中+2% · 2h") },
	{ id = 274274, name = L("自然侵攻合剂"), kind = "flask", req = 55, carry = 2, roles = { warrior = 1, rogue = 1, feral = 1 },     effect = L("+30 耐 · 爆击+2% · 2h") },
	{ id = 274275, name = L("自然精确合剂"), kind = "flask", req = 55, carry = 2, roles = { rogue = 1 },                             effect = L("+30 耐 · 被闪避-2% · 2h") },
	{ id = 274276, name = L("自然迅捷合剂"), kind = "flask", req = 55, carry = 2, roles = { hunter = 1 },                            effect = L("+30 耐 · 急速+2% · 2h") },

	-- ---------- 药剂（30 分钟，可与合剂共存） ----------
	{ id = 250329, name = L("密集阵药剂"), kind = "elixir", req = 55, carry = 5, roles = { warrior = 1, feral = 1 },               effect = L("+400 血 +500 甲 · 30m") },
	{ id = 250335, name = L("强效坚韧药剂"), kind = "elixir", req = 55, carry = 5, roles = { rogue = 1 },                            effect = L("+400 血上限 · 30m") },
	{ id = 250351, name = L("灰熊药剂"), kind = "elixir", req = 55, carry = 5, roles = { warrior = 1, rogue = 1 },               effect = L("+25 力 · 爆击+2% · 30m") },
	{ id = 250350, name = L("凶猛药剂"), kind = "elixir", req = 55, carry = 5, roles = { feral = 1 },                            effect = L("+18 力 +18 敏 · 30m") },
	{ id = 250328, name = L("狡诈药剂"), kind = "elixir", req = 55, carry = 5, roles = { hunter = 1 },                           effect = L("+25 敏 +25 智 · 30m") },
	{ id = 250337, name = L("夜枭药剂"), kind = "elixir", req = 55, carry = 5, roles = { caster = 1 },                           effect = L("+25 智 · 法暴+2% · 30m") },
	{ id = 250333, name = L("强效牧师药剂"), kind = "elixir", req = 55, carry = 5, roles = { healer = 1 },                           effect = L("+40 治疗 · 30m") },
	{ id = 250348, name = L("巨鲸药剂"), kind = "elixir", req = 55, carry = 5, roles = { healer = 1 },                           effect = L("+25 精神 · 爆击+2% · 30m") },
	{ id = 250341, name = L("强效魔血药剂"), kind = "elixir", req = 55, carry = 5, roles = { hunter = 1, caster = 1, healer = 1 },   effect = L("5秒回20蓝 · 30m") },
	{ id = 250343, name = L("自然能量药剂"), kind = "elixir", req = 55, carry = 5, roles = { caster = 1 }, classes = { SHAMAN = 1, DRUID = 1 }, effect = L("+40 自然法伤 · 30m") },
	{ id = 13452, name = L("猫鼬药剂"),     kind = "elixir", req = 46, carry = 5, roles = { rogue = 1, hunter = 1, feral = 1 }, effect = L("+25 敏 +2% 暴击 · 30m") },
	{ id = 9187,  name = L("强效敏捷药剂"), kind = "elixir", req = 38, carry = 5, roles = { rogue = 1, hunter = 1, feral = 1 }, effect = L("+25 敏 · 1h") },
}

local RAID_KIND_LABEL = {
	flask  = L("合剂"),
	elixir = L("药剂"),
}

-- ===================== 分等级必备补给（红瓶/蓝瓶/绷带） =====================
local HEAL_POTIONS = {
	{ req = 1,  max = 11, id = 118,   name = L("初级治疗药水") },
	{ req = 12, max = 20, id = 858,   name = L("次级治疗药水") },
	{ req = 21, max = 34, id = 929,   name = L("治疗药水") },
	{ req = 35, max = 44, id = 1710,  name = L("强效治疗药水") },
	{ req = 45, max = 52, id = 3928,  name = L("超强治疗药水") },
	{ req = 53, max = 60, id = 13446, name = L("特效治疗药水") },
}

local MANA_POTIONS = {
	{ req = 5,  max = 13, id = 2455,  name = L("初级法力药水") },
	{ req = 14, max = 21, id = 3385,  name = L("次级法力药水") },
	{ req = 22, max = 30, id = 3827,  name = L("法力药水") },
	{ req = 31, max = 40, id = 6149,  name = L("强效法力药水") },
	{ req = 41, max = 48, id = 13443, name = L("超强法力药水") },
	{ req = 49, max = 60, id = 13444, name = L("特效法力药水") },
}

local BANDAGES = {
	{ req = 1,  max = 14, ids = { 2581, 1251 },   name = L("亚麻绷带") },
	{ req = 15, max = 24, ids = { 3531, 3530 },   name = L("绒线绷带") },
	{ req = 25, max = 34, ids = { 6451, 6450 },   name = L("丝质绷带") },
	{ req = 35, max = 44, ids = { 8545, 8544 },   name = L("魔纹绷带") },
	{ req = 45, max = 60, ids = { 14530, 14529 }, name = L("符文布绷带") },
}

-- ===================== 全职业施法材料（按等级段精准触发） =====================
local CLASS_REAGENTS = {
	PALADIN = {
		{ req = 30, max = 60, id = 17033, name = L("神圣符印"), label = L("施法"), minCount = 2 },
		{ req = 52, max = 60, id = 21177, name = L("王者印记"), label = L("施法"), minCount = 10 },
	},
	DRUID = {
		{ req = 20, max = 29, id = 17034, name = L("枫树种子"),   label = L("战复"), minCount = 2 },
		{ req = 30, max = 39, id = 17035, name = L("荆棘种子"),   label = L("战复"), minCount = 2 },
		{ req = 40, max = 49, id = 17036, name = L("灰木种子"),   label = L("战复"), minCount = 2 },
		{ req = 50, max = 59, id = 17037, name = L("角树种子"),   label = L("战复"), minCount = 2 },
		{ req = 60, max = 60, id = 17038, name = L("铁木种子"),   label = L("战复"), minCount = 2 },
		{ req = 50, max = 59, id = 17021, name = L("野生浆果"),   label = L("群爪"), minCount = 5 },
		{ req = 60, max = 60, id = 17026, name = L("野生棘根草"), label = L("群爪"), minCount = 5 },
	},
	SHAMAN = {
		{ req = 30, max = 60, id = 17030, name = L("十字章"), label = L("复生"), minCount = 2 },
	},
	MAGE = {
		{ req = 12, max = 60, id = 17056, name = L("轻羽毛"),     label = L("缓落"), minCount = 3 },
		{ req = 20, max = 60, id = 17031, name = L("传送符文"),   label = L("传送"), minCount = 3 },
		{ req = 40, max = 60, id = 17032, name = L("传送门符文"), label = L("开门"), minCount = 2 },
		{ req = 56, max = 60, id = 17020, name = L("魔粉"),       label = L("群智"), minCount = 5 },
	},
	PRIEST = {
		{ req = 34, max = 60, id = 17056, name = L("轻羽毛"),   label = L("漂浮"), minCount = 3 },
		{ req = 48, max = 59, id = 17028, name = L("圣洁蜡烛"), label = L("群耐"), minCount = 5 },
		{ req = 60, max = 60, id = 17029, name = L("神圣蜡烛"), label = L("群耐"), minCount = 5 },
	},
	WARLOCK = {
		{ req = 10, max = 60, id = 6265, name = L("灵魂碎片"), label = L("施法"), minCount = 5 },
	},
	ROGUE = {
		{ req = 22, max = 60, id = 5140, name = L("闪光粉"), label = L("消失"), minCount = 3 },
		{ req = 34, max = 60, id = 5530, name = L("致盲粉"), label = L("致盲"), minCount = 3 },
	},
}

-- ===================== 无限服 11 大专业营地/帐篷设施 =====================
local TENT_TOY_ID = 288185 -- 冒险者帐篷（无限服玩具，客户端名称）

-- 名称与物品 ID 以客户端数据为准（Polestar / DungeonsForeverProf 同源）：
-- 每个设施都带真实物品 ID，防止中文名撞词（例如锻造设施的「磨刀石」与战士消耗品「劣质磨刀石」同名）
local CAMP_FACILITIES = {
	{ profID = 186, profNames = { L("采矿"), "Mining" },         item = L("磁石"),           buff = L("+90近战攻强"),    itemIDs = { 279960 },                    keywords = { L("磁石") } },
	{ profID = 356, profNames = { L("钓鱼"), "Fishing" },        item = L("鱼缸"),           buff = L("+8%全属性"),      itemIDs = { 279967 },                    keywords = { L("鱼缸") } },
	{ profID = 165, profNames = { L("制皮"), "Leatherworking" }, item = L("营地帐篷"),       buff = L("补充双倍经验"),   itemIDs = { 279978, 279941, 279945 },    keywords = { L("营地帐篷") }, checkTentToy = true },
	{ profID = 164, profNames = { L("锻造"), "Blacksmithing" },  item = L("磨刀石"),         buff = L("+34力量"),        itemIDs = { 279944 },                    keywords = {} },
	{ profID = 182, profNames = { L("草药"), "Herbalism" },      item = L("熏香蜡烛"),       buff = L("+25智力"),        itemIDs = { 279962 },                    keywords = { L("熏香蜡烛") } },
	{ profID = 333, profNames = { L("附魔"), "Enchanting" },     item = L("附魔的鲁特琴"),   buff = L("+全属性/护甲抗"), itemIDs = { 279976 },                    keywords = { L("附魔的鲁特琴") } },
	{ profID = 197, profNames = { L("裁缝"), "Tailoring" },      item = L("阵营旗帜"),       buff = L("+32精神"),        itemIDs = { 279972, 279973 },            keywords = { L("阵营旗帜") } },
	{ profID = 129, profNames = { L("急救"), "First Aid" },      item = L("急救包"),         buff = L("+56耐力"),        itemIDs = { 279968 },                    keywords = { L("急救包") } },
	{ profID = 171, profNames = { L("炼金"), "Alchemy" },        item = L("法力之井"),       buff = L("5秒回29蓝"),      itemIDs = { 279956 },                    keywords = { L("法力之井") } },
	{ profID = 202, profNames = { L("工程"), "Engineering" },    item = L("试剂机器人"),     buff = L("随身修装/买物"),  itemIDs = { 279950, 279949 },            keywords = { L("试剂机器人") } },
	{ profID = 393, profNames = { L("剥皮"), "Skinning" },       item = L("营地椅子"),       buff = L("+2%暴击率"),      itemIDs = { 279979 },                    keywords = { L("营地椅子") } },
	{ profID = 185, profNames = { L("烹饪"), "Cooking" },        item = L("基础营火工具包"), buff = L("生火摆设施"),     itemIDs = { 279981, 279961, 279974 },    keywords = { L("营火工具包") } },
}

-- ===================== 名称一律以客户端为准 =====================
-- 内置中文名只作兜底：只要客户端认识这件物品，就用客户端返回的名字覆盖。
-- 这样私服改名、本地化差异、补丁调整都不会让界面显示错名——ID 才是唯一真相。
function ClientItemName(itemID)
	if not itemID then return nil end
	local name
	if C_Item and C_Item.GetItemInfo then
		local ok, n = pcall(C_Item.GetItemInfo, itemID)
		if ok then name = n end
	end
	if not name and GetItemInfo then
		local ok, n = pcall(GetItemInfo, itemID)
		if ok then name = n end
	end
	if type(name) == "string" and name ~= "" then return name end
	return nil
end
Prep.GetItemName = ClientItemName

local function ApplyClientNames(list)
	if type(list) ~= "table" then return end
	for _, e in ipairs(list) do
		if type(e) == "table" and e.id then
			local n = ClientItemName(e.id)
			if n then e.name = n end
		end
	end
end
ApplyClientNames(VALUE_CATALOG)
ApplyClientNames(RAID_ESSENTIALS)
ApplyClientNames(HEAL_POTIONS)
ApplyClientNames(MANA_POTIONS)
for _, list in pairs(CLASS_REAGENTS) do ApplyClientNames(list) end

-- ===================== 检测当前角色所有主/副专业 =====================
local function DetectAllProfessions()
	local profIDs = {}
	local profNames = {}
	if GetProfessions and GetProfessionInfo then
		local p1, p2, p3, p4, p5 = GetProfessions()
		for _, idx in ipairs({ p1, p2, p3, p4, p5 }) do
			if idx then
				local ok, name, _, _, _, _, _, skillLine = pcall(GetProfessionInfo, idx)
				if ok then
					if skillLine then profIDs[skillLine] = true end
					if type(name) == "string" and name ~= "" then
						table.insert(profNames, name)
					end
				end
			end
		end
	elseif GetNumSkillLines and GetSkillLineInfo then
		local n = GetNumSkillLines() or 0
		for i = 1, n do
			local name, isHeader = GetSkillLineInfo(i)
			if not isHeader and type(name) == "string" and name ~= "" then
				table.insert(profNames, name)
			end
		end
	end
	return profIDs, profNames
end

local function HasProfession(profIDs, profNames, targetID, targetNames)
	if targetID and profIDs[targetID] then return true end
	if targetNames then
		for _, pn in ipairs(profNames) do
			for _, t in ipairs(targetNames) do
				if pn:find(t, 1, true) then return true end
			end
		end
	end
	return false
end

local function HasTentToy()
	if PlayerHasToy then
		local ok, has = pcall(PlayerHasToy, TENT_TOY_ID)
		if ok and has then return true end
	end
	return GetBagCount(TENT_TOY_ID) > 0
end

local function PickTier(list, level)
	local best = list[1]
	for _, entry in ipairs(list) do
		if level >= entry.req and level <= entry.max then
			return entry
		elseif level >= entry.req then
			best = entry
		end
	end
	return best
end

-- ===================== 核心评估引擎 =====================
-- 返回结构：
-- {
--   classLabel = "法师", level = 38, hasAH = true/false,
--   top3 = { { rank=1, id=..., name=..., groupLabel=..., effect=..., price=..., count=..., icon=... }, ... },
--   essentials = { { name=..., label=..., count=..., ok=bool, searchName=... }, ... },
--   camp = { { prof=..., item=..., buff=..., ok=bool, count=..., searchName=... }, ... },
--   missingSummary = { "斑点黄尾鱼", "强效治疗药水", "磁石" }
-- }
function Prep.Evaluate()
	local profile, classFile = GetClassProfile()
	local level = (UnitLevel and UnitLevel("player")) or 60
	if level < 1 then level = 1 end
	local profIDs, profNames = DetectAllProfessions()
	local bagNames = ScanBagNames()
	local hasAH = Prep.HasPriceSource()

	-- 1. 按当前等级为每个无冲突槽位挑出「前 2 最实用」的药剂/食物（优先属性强度，同档位看低价）
	local listByGroup = {}
	for _, item in ipairs(VALUE_CATALOG) do
		local roleOK = item.roles and item.roles[profile.role]
		if roleOK and level >= item.req and level <= item.max then
			local price = Prep.GetAHPrice(item.id)
			local cnt = GetBagCount(item.id)
			local stack = GetStackSize(item.id, DefaultStackForGroup(item.group, item.id))
			local realName = GetRealItemName(item.id, item.name)
			local matCost, matDetails = Prep.GetMatCost(item.id)

			listByGroup[item.group] = listByGroup[item.group] or {}
			table.insert(listByGroup[item.group], {
				id         = item.id,
				name       = realName,
				group      = item.group,
				groupLabel = item.groupLabel,
				effect     = item.effect,
				power      = item.power,
				price      = price,
				matCost    = matCost,
				matDetails = matDetails,
				count      = cnt,
				stack      = stack,
				ok         = cnt >= stack,
				icon       = GetItemIconSafe(item.id),
			})
		end
	end

	-- 每个槽位内部按实用强度排序，取前 2 名
	local rankedSlots = {}
	for group, items in pairs(listByGroup) do
		table.sort(items, function(a, b)
			if a.power ~= b.power then return a.power > b.power end
			return (a.price or 99999999) < (b.price or 99999999)
		end)
		local top2 = {}
		local anyOk = false
		for i = 1, math.min(2, #items) do
			table.insert(top2, items[i])
			if items[i].ok then anyOk = true end
		end
		table.insert(rankedSlots, {
			group      = group,
			groupLabel = top2[1].groupLabel,
			power      = top2[1].power,
			anyOk      = anyOk,
			items      = top2,
		})
	end

	-- 前两档：非食物槽位按首选实用强度排序；第三档固定为食物
	local foodSlot = nil
	local otherSlots = {}
	for _, s in ipairs(rankedSlots) do
		if s.group == "food" then
			foodSlot = s
		else
			table.insert(otherSlots, s)
		end
	end
	table.sort(otherSlots, function(a, b)
		if a.power ~= b.power then return a.power > b.power end
		return a.group < b.group
	end)

	local top3 = {}
	for i = 1, math.min(2, #otherSlots) do
		table.insert(top3, otherSlots[i])
	end
	if foodSlot then
		table.insert(top3, foodSlot) -- 食物永远排在最后一档
	end
	for i, s in ipairs(top3) do s.rank = i end

	-- 2. 必备消耗品检查（红瓶 / 蓝瓶 / 绷带 / 职业耗材）
	local essentials = {}
	local missingSummary = {}

	-- 治疗药水（全职业，不足1组提醒）
	local hpTier = PickTier(HEAL_POTIONS, level)
	if hpTier then
		local cnt = 0
		for _, p in ipairs(HEAL_POTIONS) do
			if p.req >= hpTier.req then cnt = cnt + GetBagCount(p.id) end
		end
		local stack = GetStackSize(hpTier.id, 5)
		local ok = cnt >= stack
		table.insert(essentials, {
			label      = L("红瓶"),
			name       = hpTier.name,
			id         = hpTier.id,
			price      = Prep.GetAHPrice(hpTier.id),
			matCost    = Prep.GetMatCost(hpTier.id),
			count      = cnt,
			stack      = stack,
			ok         = ok,
			searchName = hpTier.name,
		})
		if not ok then table.insert(missingSummary, hpTier.name) end
	end

	-- 法力药水（有蓝职业，5级以上，不足1组提醒）
	if profile.hasMana and level >= 5 then
		local mpTier = PickTier(MANA_POTIONS, level)
		if mpTier then
			local cnt = 0
			for _, p in ipairs(MANA_POTIONS) do
				if p.req >= mpTier.req then cnt = cnt + GetBagCount(p.id) end
			end
			local stack = GetStackSize(mpTier.id, 5)
			local ok = cnt >= stack
			table.insert(essentials, {
				label      = L("蓝瓶"),
				name       = mpTier.name,
				id         = mpTier.id,
				price      = Prep.GetAHPrice(mpTier.id),
				matCost    = Prep.GetMatCost(mpTier.id),
				count      = cnt,
				stack      = stack,
				ok         = ok,
				searchName = mpTier.name,
			})
			if not ok then table.insert(missingSummary, mpTier.name) end
		end
	end

	-- 急救绷带（仅学了急救，不足1组提醒）
	if HasProfession(profIDs, profNames, 129, { L("急救"), "First Aid" }) then
		local bTier = PickTier(BANDAGES, level)
		if bTier then
			local cnt = 0
			for _, bid in ipairs(bTier.ids) do cnt = cnt + GetBagCount(bid) end
			local stack = GetStackSize(bTier.ids[1], 20)
			local ok = cnt >= stack
			table.insert(essentials, {
				label      = L("绷带"),
				name       = bTier.name,
				count      = cnt,
				stack      = stack,
				ok         = ok,
				searchName = bTier.name,
			})
			if not ok then table.insert(missingSummary, bTier.name) end
		end
	end

	-- 盗贼毒药（20级以上，不足1组20个提醒）
	if profile.isRogue and level >= 20 then
		local cnt = CountByKeywords(bagNames, { L("毒药") })
		local stack = 20
		local ok = cnt >= stack
		table.insert(essentials, {
			label      = L("毒药"),
			name       = L("速效/致残毒药"),
			count      = cnt,
			stack      = stack,
			ok         = ok,
			searchName = L("速效毒药"),
		})
		if not ok then table.insert(missingSummary, L("毒药")) end
	end

	-- 猎人弹药（全等级，少于 1000 发提醒）
	if profile.isHunter then
		local cnt = CountByKeywords(bagNames, { L("箭"), L("子弹"), L("弹丸"), L("铅弹") })
		local stack = 1000
		local ok = cnt >= stack
		table.insert(essentials, {
			label      = L("弹药"),
			name       = L("箭矢/子弹"),
			count      = cnt,
			stack      = stack,
			ok         = ok,
			searchName = L("箭"),
		})
		if not ok then table.insert(missingSummary, L("箭矢/子弹")) end
	end

	-- 职业施法材料（全部按游戏内真实1组堆叠数判断；灵魂碎片单格不堆叠，默认按5个提醒）
	local reagents = CLASS_REAGENTS[classFile]
	if reagents then
		for _, rg in ipairs(reagents) do
			if level >= rg.req and level <= rg.max then
				local cnt = GetBagCount(rg.id)
				local fallbackStack = (rg.id == 6265) and 5 or (rg.id == 17030 and 5 or 20)
				local realStack = GetStackSize(rg.id, fallbackStack)
				local targetStack = (rg.id == 6265) and 5 or realStack
				local ok = cnt >= targetStack
				table.insert(essentials, {
					label      = rg.label or L("施法"),
					name       = rg.name,
					count      = cnt,
					stack      = targetStack,
					ok         = ok,
					searchName = rg.name,
				})
				if not ok then table.insert(missingSummary, rg.name) end
			end
		end
	end

	-- 3. 团本必备（满级整套消耗：合剂 / 药剂，按职责筛选）
	--    不满级根本进不了团本，整段直接隐藏；满级后仍按条目等级过滤
	local RAID_MIN_LEVEL = 60
	local RAID_MAX_ROWS = 6
	local isTank = IsTankProfile(profile, classFile)
	local raid = {}
	for _, e in ipairs(RAID_ESSENTIALS) do
		if level >= RAID_MIN_LEVEL and #raid < RAID_MAX_ROWS and e.roles and e.roles[profile.role]
			and (not e.classes or e.classes[classFile])
			and (not e.tanksOnly or isTank)
			and ((not e.req) or level >= e.req) then
			local cnt = GetBagCount(e.id)
			local carry = e.carry or 1
			local matCost, matDetails = Prep.GetMatCost(e.id)
			local realName = GetRealItemName(e.id, e.name or "")
			local ok = cnt >= carry
			table.insert(raid, {
				id         = e.id,
				name       = realName,
				kind       = e.kind,
				kindLabel  = RAID_KIND_LABEL[e.kind] or L("消耗品"),
				effect     = e.effect,
				carry      = carry,
				count      = cnt,
				price      = Prep.GetAHPrice(e.id),
				matCost    = matCost,
				matDetails = matDetails,
				ok         = ok,
				icon       = GetItemIconSafe(e.id),
				searchName = realName,
			})
			if not ok then table.insert(missingSummary, realName) end
		end
	end

	-- 4. 无限服营地/帐篷设施（严格只检查当前角色已学专业）
	local camp = {}
	for _, fac in ipairs(CAMP_FACILITIES) do
		if HasProfession(profIDs, profNames, fac.profID, fac.profNames) then
			local cnt = 0
			if fac.checkTentToy and HasTentToy() then
				cnt = 1
			else
				if fac.itemIDs and #fac.itemIDs > 0 then
					for _, id in ipairs(fac.itemIDs) do
						cnt = cnt + GetBagCount(id)
					end
				end
				-- 物品 ID 查不到时才退回关键词（避免与同名消耗品如「劣质磨刀石」撞词重复计数）
				if cnt == 0 and fac.keywords and #fac.keywords > 0 then
					cnt = CountByKeywords(bagNames, fac.keywords)
				end
			end
			local ok = cnt > 0
			table.insert(camp, {
				prof       = fac.profNames[1],
				item       = fac.item,
				buff       = fac.buff,
				count      = cnt,
				ok         = ok,
				searchName = fac.item,
			})
			if not ok then
				table.insert(missingSummary, fac.profNames[1] .. "·" .. fac.item)
			end
		end
	end

	-- Top 3 槽位中若首选与备选均未满 1 组，则以首选加入上线提醒
	for i = #top3, 1, -1 do
		local slot = top3[i]
		local primary = slot.items and slot.items[1]
		if primary and not slot.anyOk and not primary.ok then
			table.insert(missingSummary, 1, string.format("%s(%d/%d)", primary.name, primary.count, primary.stack))
		end
	end

	return {
		classLabel     = profile.label,
		level          = level,
		hasAH          = hasAH,
		top3           = top3,
		essentials     = essentials,
		raid           = raid,
		camp           = camp,
		missingSummary = missingSummary,
	}
end

-- ===================== 任务物品采购清单（2.8.0） =====================
-- 固定目录：全艾泽拉斯各地图「需要从拍卖行购买的任务物品」按地图等级从高到低列出（不看角色有没有接该任务），
-- 并联动 Auctionator 显示当前价格。所有 API 都做存在性判断 + pcall，旧客户端/受限环境不报错。
local Quest = {}
ns.QuestAdvisor = Quest

local itemMetaCache = {}      -- itemID -> { name, quality, icon, classID, bindType }
local itemInstantCache = {}   -- itemID -> { classID, icon }（GetItemInfoInstant，无需等服务器下发）
local requestedItemData = {}  -- 已请求过物品数据加载的 itemID
local nameIndex = nil         -- [本地化物品名] = itemID，由 Auctionator 价格库反查
local nameIndexEmpty = false
local questModelCache = nil
local questModelAt = 0
local pendingSince = nil      -- 首次发现「物品数据未加载」的时间（超时后照常出列表）
local zoneMapIDsCache = nil   -- Zone 类型地图 ID 列表（反查任务地图用）
local reverseMapCache = nil   -- questID -> uiMapID（由 C_QuestLog.GetQuestsOnMap 反查）
local reverseMapAt = 0
local questMapOnce = {}       -- questID -> uiMapID（本会话缓存）
local catalogItemIDCache = {} -- [目录物品名] = itemID 或 false（查不到的缓存结果）

local ITEM_DATA_WAIT_SECONDS = 1.6

local function PublicBool(v)
	if IsSecret(v) then return nil end
	if v == true then return true end
	if v == false then return false end
	return nil
end

local function GetItemNameById(itemID)
	if not itemID then return nil end
	if C_Item and type(C_Item.GetItemNameByID) == "function" then
		local ok, name = pcall(C_Item.GetItemNameByID, itemID)
		name = ok and PublicString(name) or nil
		if name then return name end
	end
	return nil
end

local function GetItemInfoSafe(itemID)
	if not itemID then return nil end
	local cached = itemMetaCache[itemID]
	if cached then return cached end
	local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	if type(getInfo) ~= "function" then return nil end
	local ok, name, link, quality, itemLevel, itemMinLevel, itemType, itemSubType, stackCount, equipLoc, texture, sellPrice, classID, subClassID, bindType = pcall(getInfo, itemID)
	if ok and name then
		local meta = {
			name = PublicString(name),
			link = PublicString(link),
			quality = PublicNumber(quality),
			icon = texture,
			classID = PublicNumber(classID),
			bindType = PublicNumber(bindType),
		}
		if meta.name then
			itemMetaCache[itemID] = meta
			return meta
		end
	end
	if not requestedItemData[itemID] then
		requestedItemData[itemID] = true
		if C_Item and type(C_Item.RequestLoadItemDataByID) == "function" then
			pcall(C_Item.RequestLoadItemDataByID, itemID)
		end
	end
	return nil
end

-- 客户端本地就能拿到的物品基础信息（类别 / 图标），不用等服务器下发，用来立刻排除任务物品
local function GetItemInfoInstantSafe(itemID)
	if not itemID then return nil end
	local cached = itemInstantCache[itemID]
	if cached then return cached end
	local fn = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
	if type(fn) ~= "function" then return nil end
	local ok, id, itemType, itemSubType, itemEquipLoc, icon, classID = pcall(fn, itemID)
	id = ok and PublicNumber(id) or nil
	if id then
		local inst = { id = id, classID = PublicNumber(classID), icon = icon }
		itemInstantCache[itemID] = inst
		return inst
	end
	return nil
end

-- 用 Auctionator 价格库里的物品 ID 反查本地化物品名，建立「名字 -> itemID」索引（只建一次）
local function BuildNameIndex()
	local idx, count = {}, 0
	local seenID = {}
	local db = Auctionator and Auctionator.Database and Auctionator.Database.db
	if type(db) == "table" then
		for key, entry in pairs(db) do
			if type(entry) == "table" then
				local id
				if type(key) == "string" then
					id = tonumber(key:match("^(%d+)"))
				elseif type(key) == "number" then
					id = key
				end
				if id and not seenID[id] then
					seenID[id] = true
					local name = GetItemNameById(id)
					if name and idx[name] == nil then
						idx[name] = id
						count = count + 1
					end
				end
			end
		end
	end
	nameIndex = idx
	nameIndexEmpty = (count == 0)
	return idx
end

local function NormalizeObjectiveName(name)
	if type(name) ~= "string" then return nil end
	name = name:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	name = name:gsub("^%s+", ""):gsub("%s+$", "")
	-- 只按完整 UTF-8 字符去尾部标点（Lua 字符集按字节匹配，不能把全角符号塞进 [...]）
	for _ = 1, 3 do
		local before = name
		name = name:gsub("：$", ""):gsub("。$", ""):gsub("[:%.]+$", ""):gsub("%s+$", "")
		if name == before then break end
	end
	if name == "" then return nil end
	return name
end

local function LookupItemByName(name)
	if not name then return nil end
	local found
	local api = C_Item and C_Item.GetItemIDForItemInfo
	if type(api) == "function" then
		local ok, res = pcall(api, name)
		res = ok and PublicNumber(res) or nil
		if res and res > 0 then
			local real = GetItemNameById(res)
			if not real or real == name then found = res end
		end
	end
	if not found and type(GetItemInfo) == "function" then
		-- 旧接口兜底：部分客户端只认英文名/已缓存物品，失败就继续往下
		local ok, infoName, link = pcall(GetItemInfo, name)
		if ok and type(link) == "string" then
			local id = tonumber(link:match("|Hitem:(%d+)"))
			if id and id > 0 then
				local real = GetItemNameById(id)
				if not real or real == name then found = id end
			end
		end
	end
	if not found then
		if not nameIndex then pcall(BuildNameIndex) end
		if nameIndex then found = nameIndex[name] end
	end
	return found
end

-- 判断一个任务物品能否在拍卖行购买：
--   返回 buyable(true/false/nil=数据未加载完待定), reason("bound"/"quest"/"unknown"/nil), pending(bool)
--   有 Auctionator 价格一定可购；否则按绑定类型 / 类别判断：
--   bindType 1=拾取绑定, 4/5=任务物品；classID 12=任务物品
local function ClassifyItem(itemID, price, meta, inst)
	if not itemID then return false, "unknown", false end
	if price and price > 0 then
		if meta == nil and not (inst and inst.classID == 12) then
			return true, nil, true -- 有价但物品数据还没到：先算可购，等数据补名称/图标
		end
		return true, nil, false
	end
	if meta then
		if meta.classID == 12 then return false, "quest", false end
		if meta.bindType == 1 then return false, "bound", false end
		if meta.bindType == 4 or meta.bindType == 5 then return false, "quest", false end
		return true, nil, false
	end
	if inst and inst.classID == 12 then return false, "quest", false end
	if inst then
		return nil, nil, true -- 只知道类别、还不知道绑定类型，等 GetItemInfo
	end
	return nil, nil, true
end

local function IsAuctionableItem(itemID, price)
	if not itemID then return false end
	local buyable, _, pending = ClassifyItem(itemID, price, GetItemInfoSafe(itemID), GetItemInfoInstantSafe(itemID))
	if pending then return false end
	return buyable == true
end

-- 枚举所有 Zone 类型的地图 ID（只建一次；用于 GetQuestsOnMap 反向查任务所属地图）
local function GetZoneMapIDs()
	if zoneMapIDsCache then return zoneMapIDsCache end
	local ids, seen = {}, {}
	local function add(id)
		id = PublicNumber(id)
		if id and id > 0 and not seen[id] then
			seen[id] = true
			ids[#ids + 1] = id
		end
	end
	if C_Map and type(C_Map.GetMapChildrenInfo) == "function" then
		for _, root in ipairs({ 0, 946 }) do
			local ok, children = pcall(C_Map.GetMapChildrenInfo, root, 3, true)
			if ok and type(children) == "table" then
				for _, ch in ipairs(children) do
					if type(ch) == "table" and PublicNumber(ch.mapType) == 3 then
						add(ch.mapID)
					end
				end
			end
		end
	end
	if #ids == 0 and C_Map and type(C_Map.GetMapInfo) == "function" then
		-- 兜底：枚举 uiMapID，只保留 Zone 类型
		for id = 1, 3200 do
			local ok, info = pcall(C_Map.GetMapInfo, id)
			if ok and type(info) == "table" and PublicNumber(info.mapType) == 3 then
				add(id)
			end
		end
	end
	zoneMapIDsCache = ids
	return ids
end

-- 反查：遍历各地图的任务 POI 列表，找到 questID 所在的地图（GetQuestsOnMap 只含玩家日志里的任务）
local function FindQuestMapByReverseScan(questID)
	local now = (type(GetTime) == "function" and GetTime()) or 0
	if not reverseMapCache or (now - reverseMapAt) > 20 then
		local index = {}
		if C_QuestLog and type(C_QuestLog.GetQuestsOnMap) == "function" then
			for _, mapID in ipairs(GetZoneMapIDs()) do
				local ok, quests = pcall(C_QuestLog.GetQuestsOnMap, mapID)
				if ok and type(quests) == "table" then
					for key, q in pairs(quests) do
						if type(q) == "table" then
							local qid = PublicNumber(q.questID)
							if qid and qid > 0 and index[qid] == nil then
								local qmap = PublicNumber(q.mapID)
								index[qid] = (qmap and qmap > 0) and qmap or mapID
							end
						elseif type(key) == "number" and type(q) == "number" and key > 0 then
							if index[key] == nil then index[key] = mapID end
						end
					end
				end
			end
		end
		reverseMapCache = index
		reverseMapAt = now
	end
	return reverseMapCache[questID]
end

-- 解析收集类目标文本：
--   "亚麻布: 3/10" / "亚麻布：3/10" / "3/10 亚麻布" / "Collect 10 Linen Cloth" / "收集 10 个亚麻布"
local function ParseItemObjective(text, numFulfilled, numRequired)
	local raw = PublicString(text)
	if not raw then return nil end
	local t = raw:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	t = t:gsub("：", ":"):gsub("／", "/")
	t = t:gsub("^%s+", ""):gsub("%s+$", "")
	if t == "" then return nil end

	local name, f, r
	local a, b, c = t:match("^(.-)%s*:%s*(%d+)%s*/%s*(%d+)%s*$")
	if a then
		name, f, r = a, tonumber(b), tonumber(c)
	else
		local f1, r1, n1 = t:match("^(%d+)%s*/%s*(%d+)%s+(.+)$")
		if f1 then name, f, r = n1, tonumber(f1), tonumber(r1) end
	end
	if not name then
		local stripped = t
		stripped = stripped:gsub("^[Cc]ollect%s+%d+%s+", "")
		stripped = stripped:gsub("^[Gg]ather%s+%d+%s+", "")
		stripped = stripped:gsub("^[Oo]btain%s+%d+%s+", "")
		stripped = stripped:gsub("^[Bb]ring%s+%d+%s+", "")
		stripped = stripped:gsub("^收集%s*%d+%s*个?%s*", "")
		stripped = stripped:gsub("^获得%s*%d+%s*个?%s*", "")
		stripped = stripped:gsub("^带回%s*%d+%s*个?%s*", "")
		name = stripped
	end
	name = NormalizeObjectiveName(name)
	if not name then return nil end

	local fulfilled = PublicNumber(numFulfilled) or f or 0
	local required = PublicNumber(numRequired) or r or 0
	return name, fulfilled, required
end

-- 任务所属地图：依次尝试多个官方来源，最后用任务日志表头 / GetQuestsOnMap 反查兜底
local function ResolveQuestMap(questID)
	local mapID
	local function tryID(v)
		v = PublicNumber(v)
		if v and v > 0 and not mapID then mapID = v end
	end
	if type(GetQuestUiMapID) == "function" then
		local ok, v = pcall(GetQuestUiMapID, questID)
		if ok then tryID(v) end
	end
	if not mapID and C_TaskQuest and type(C_TaskQuest.GetQuestZoneID) == "function" then
		local ok, v = pcall(C_TaskQuest.GetQuestZoneID, questID)
		if ok then tryID(v) end
	end
	if not mapID and C_QuestLog and type(C_QuestLog.GetQuestAdditionalHighlights) == "function" then
		local ok, v = pcall(C_QuestLog.GetQuestAdditionalHighlights, questID)
		if ok then tryID(v) end
	end
	if not mapID and C_QuestLog and type(C_QuestLog.GetNextWaypoint) == "function" then
		local ok, v = pcall(C_QuestLog.GetNextWaypoint, questID)
		if ok then tryID(v) end
	end
	if not mapID and questMapOnce[questID] then mapID = questMapOnce[questID] end
	if not mapID then
		local ok, v = pcall(FindQuestMapByReverseScan, questID)
		v = ok and PublicNumber(v) or nil
		if v and v > 0 then
			mapID = v
			questMapOnce[questID] = v
		end
	end
	local name
	if mapID and C_Map and type(C_Map.GetMapInfo) == "function" then
		local ok, info = pcall(C_Map.GetMapInfo, mapID)
		if ok and type(info) == "table" then
			name = PublicString(info.name)
		end
	end
	if not name then
		-- 最后兜底：任务日志的表头就是按区域/地图分组的，用表头标题当地图名
		local QL = C_QuestLog
		if QL and type(QL.GetHeaderIndexForQuest) == "function" and type(QL.GetInfo) == "function" then
			local okH, hidx = pcall(QL.GetHeaderIndexForQuest, questID)
			hidx = okH and PublicNumber(hidx) or nil
			if hidx and hidx > 0 then
				local okI, hinfo = pcall(QL.GetInfo, hidx)
				if okI and type(hinfo) == "table" then
					local hname = PublicString(hinfo.title)
					if hname and hname ~= "" then name = hname end
				end
			end
		end
	end
	return mapID, name
end

-- ============================================================================
-- 任务可购买物品目录（按地图等级从高到低）
-- 数据来源：wowhandbook《魔兽世界：无限》各地区「拍卖行采购清单」（含无限服新增任务如「收割傀儡被收割」）、
--           17173《立即在拍卖行购买这些物品》（TBC 前夕任务购物清单）等公开攻略整理。
-- 只收录「可以交易、需要提前去拍卖行买」的任务物品；拾取绑定 / 任务专属掉落不收录。
-- 不用管角色有没有接这个任务：这是「全艾泽拉斯有哪些地图、哪些任务要买什么」的固定清单。
-- 每张地图：name=地图名, minLevel/maxLevel=地图等级范围, quests={ {title=任务名, items={ {name=物品名, need=数量} }} }
-- 地图列表按 maxLevel 从高到低排，同 maxLevel 再按 minLevel 从高到低。
-- ============================================================================
local QUEST_ITEM_CATALOG = {
	{ name = "东瘟疫之地", minLevel = 54, maxLevel = 59, quests = {
		{ title = "要求太多了", items = {
			{ name = "瑟银锭", need = 2 },
			{ name = "金棒", need = 1 },
			{ name = "高效炸弹", need = 8 },
			{ name = "不稳定的触发器", need = 8 },
		} },
	} },
	{ name = "辛特兰", minLevel = 41, maxLevel = 56, quests = {
		{ title = "巨魔部族项链", items = {
			{ name = "巨魔部族项链", need = 5 },
		} },
		{ title = "又一个给蛮锤部族的警告", items = {
			{ name = "细长的狮鹫羽毛", need = 10 },
		} },
	} },
	{ name = "安戈洛环形山", minLevel = 48, maxLevel = 55, quests = {
		{ title = "能量水晶", items = {
			{ name = "红色能量水晶", need = 7 },
			{ name = "蓝色能量水晶", need = 7 },
			{ name = "绿色能量水晶", need = 7 },
			{ name = "黄色能量水晶", need = 7 },
		} },
		{ title = "寻找 A-Me 01", items = {
			{ name = "秘银外壳", need = 1 },
		} },
		{ title = "安戈洛的泥土（达纳苏斯/雷霆崖接）", items = {
			{ name = "安戈洛的泥土", need = 20 },
		} },
	} },
	{ name = "诅咒之地", minLevel = 45, maxLevel = 55, quests = {
		{ title = "秃鹫的活力", items = {
			{ name = "秃鹫的胗", need = 10 },
			{ name = "大口咬噬者的颚骨", need = 2 },
		} },
		{ title = "蜥蜴的咬噬", items = {
			{ name = "蜥蜴的大脑", need = 10 },
			{ name = "秃鹫的胗", need = 2 },
		} },
		{ title = "野猪的活力", items = {
			{ name = "野猪肺", need = 6 },
			{ name = "蝎子的钳子", need = 6 },
			{ name = "蜥蜴的大脑", need = 1 },
		} },
		{ title = "决定性的打击", items = {
			{ name = "蝎子的钳子", need = 3 },
			{ name = "秃鹫的胗", need = 2 },
			{ name = "野猪肺", need = 1 },
		} },
		{ title = "积少成多", items = {
			{ name = "不完美的德拉诺水晶碎片", need = 1 },
		} },
		{ title = "一切为了库米沙", items = {
			{ name = "无瑕的德拉诺水晶球", need = 1 },
		} },
	} },
	{ name = "费伍德森林", minLevel = 47, maxLevel = 54, quests = {
		{ title = "符文布（木喉要塞的梅罗什）", items = {
			{ name = "符文布", need = 30 },
		} },
	} },
	{ name = "灼热峡谷", minLevel = 43, maxLevel = 50, quests = {
		{ title = "被抓住了！", items = {
			{ name = "丝绸", need = 15 },
		} },
	} },
	{ name = "塔纳利斯", minLevel = 40, maxLevel = 50, quests = {
		{ title = "悬赏水袋", items = {
			{ name = "废土水袋", need = 5 },
		} },
	} },
	{ name = "荆棘谷", minLevel = 30, maxLevel = 50, quests = {
		{ title = "库尔森的药物", items = {
			{ name = "密林药剂", need = 7 },
		} },
		{ title = "克拉兹克的要求", items = {
			{ name = "次级血石矿", need = 4 },
		} },
		{ title = "荆棘谷热", items = {
			{ name = "大猩猩的牙齿", need = 10 },
		} },
		{ title = "舒心龟汤", items = {
			{ name = "海龟肉", need = 10 },
			{ name = "舒心草", need = 1 },
		} },
		{ title = "荆棘谷的青山", items = {
			{ name = "荆棘谷的青山（书页 1/4/6/8/10/11/14/16/18/20/21/24/25/26/27）", need = 15 },
		} },
	} },
	{ name = "荒芜之地", minLevel = 36, maxLevel = 45, quests = {
		{ title = "烧烤秃鹰翅膀", items = {
			{ name = "秃鹫的翅膀", need = 4 },
		} },
		{ title = "潜水采珍珠", items = {
			{ name = "蓝珍珠", need = 9 },
		} },
	} },
	{ name = "尘泥沼泽", minLevel = 36, maxLevel = 43, quests = {
		{ title = "舒心草", items = {
			{ name = "舒心草", need = 3 },
		} },
		{ title = "加尔的剑", items = {
			{ name = "月钢宽剑", need = 1 },
		} },
	} },
	{ name = "希尔斯布莱德丘陵", minLevel = 20, maxLevel = 31, quests = {
		{ title = "海龟汤", items = {
			{ name = "海龟肉", need = 10 },
		} },
		{ title = "舒心龟汤", items = {
			{ name = "舒心草", need = 1 },
		} },
		{ title = "仆从瓦里克", items = {
			{ name = "南海镇烈酒", need = 1 },
		} },
	} },
	{ name = "湿地", minLevel = 20, maxLevel = 30, quests = {
		{ title = "第三舰队", items = {
			{ name = "壶装矮人蜜酒", need = 1 },
		} },
	} },
	{ name = "暮色森林", minLevel = 19, maxLevel = 30, quests = {
		{ title = "仰望星空", items = {
			{ name = "青铜管", need = 1 },
		} },
	} },
	{ name = "赤脊山", minLevel = 15, maxLevel = 25, quests = {
		{ title = "鱼人偷猎者", items = {
			{ name = "鱼人的鳍", need = 8 },
		} },
		{ title = "赤脊山炖肉", items = {
			{ name = "硬秃鹫肉", need = 5 },
			{ name = "香脆蜘蛛肉", need = 5 },
		} },
	} },
	{ name = "贫瘠之地", minLevel = 10, maxLevel = 25, quests = {
		{ title = "狂暴的镰爪龙", items = {
			{ name = "赤鳞迅猛龙的羽毛", need = 3 },
		} },
		{ title = "阿迦玛甘的血岩碎片", items = {
			{ name = "血岩碎片", need = 1 },
		} },
	} },
	{ name = "黑海岸", minLevel = 11, maxLevel = 19, quests = {
		{ title = "钓鱼世家", items = {
			{ name = "黑海岸石斑鱼", need = 6 },
		} },
	} },
	{ name = "洛克莫丹", minLevel = 10, maxLevel = 18, quests = {
		{ title = "塞尔萨玛血肠", items = {
			{ name = "猪大肠", need = 3 },
			{ name = "熊肉", need = 3 },
			{ name = "蜘蛛的毒液", need = 3 },
		} },
		{ title = "捕猎鳄鱼", items = {
			{ name = "鳄鱼肉", need = 5 },
		} },
	} },
	{ name = "西部荒野", minLevel = 9, maxLevel = 18, quests = {
		{ title = "杂味炖肉", items = {
			{ name = "秃鹫肉条", need = 3 },
			{ name = "鱼人的眼球", need = 3 },
			{ name = "血牙野猪的头", need = 3 },
			{ name = "秋葵", need = 3 },
		} },
		{ title = "猪肝馅饼", items = {
			{ name = "血牙野猪的肝", need = 8 },
		} },
		{ title = "长明的灯塔", items = {
			{ name = "灯油", need = 5 },
		} },
		{ title = "收割傀儡被收割（无限版新增）", items = {
			{ name = "魔像同位弹簧", need = 14 },
		} },
	} },
	{ name = "艾尔文森林", minLevel = 1, maxLevel = 10, quests = {
		{ title = "比利的馅饼", items = {
			{ name = "大块野猪肉", need = 4 },
		} },
	} },
}

-- 解析目录物品名 -> itemID 的缓存：成功或「索引已建好但确实查不到」才缓存，避免索引没建好时把失败结果钉死
local function ResolveCatalogItemID(name)
	local cached = catalogItemIDCache[name]
	if cached ~= nil then
		if cached == false then return nil end
		return cached
	end
	local itemID = LookupItemByName(name)
	if itemID then
		catalogItemIDCache[name] = itemID
		return itemID
	end
	if nameIndex ~= nil then catalogItemIDCache[name] = false end
	return nil
end

-- 构建静态目录（全艾泽拉斯地图 → 任务 → 可购物品），并联动 Auctionator 价格 / 背包数量
function Quest.Scan()
	local now = (type(GetTime) == "function" and GetTime()) or 0
	local res = {
		maps = {}, mapCount = 0, questCount = 0,
		itemCount = 0, pricedCount = 0, unpricedCount = 0, blockedCount = 0, totalCost = 0,
		catalog = true,
		hasAH = Prep.HasPriceSource() and Auctionator ~= nil and Auctionator.Database ~= nil,
		hasDB = false,
		pending = false, pendingCount = 0,
		scannedAt = (type(time) == "function" and time()) or 0,
	}

	local db = Auctionator and Auctionator.Database and Auctionator.Database.db
	if type(db) == "table" and next(db) ~= nil then res.hasDB = true end

	if not nameIndex or (nameIndexEmpty and res.hasDB) then
		pcall(BuildNameIndex)
	end

	local pendingCount = 0
	local orderedMaps = {}

	for _, cat in ipairs(QUEST_ITEM_CATALOG) do
		local map = {
			key = "cat:" .. cat.name,
			name = cat.name,
			minLevel = cat.minLevel, maxLevel = cat.maxLevel,
			quests = {}, questCount = 0, itemCount = 0,
			pricedCount = 0, unpricedCount = 0, blockedCount = 0, totalCost = 0,
			searchParts = {},
		}
		map.searchParts[#map.searchParts + 1] = tostring(cat.name):lower()
		for _, cq in ipairs(cat.quests) do
			local items = {}
			local qItemCount, qPriced, qUnpriced, qCost = 0, 0, 0, 0
			for _, ci in ipairs(cq.items) do
				local need = ci.need or 1
				local itemID = ResolveCatalogItemID(ci.name)
				local price = itemID and Prep.GetAHPrice(itemID) or 0
				local meta = itemID and GetItemInfoSafe(itemID) or nil
				local inst = itemID and GetItemInfoInstantSafe(itemID) or nil
				if itemID and not meta then
					pendingCount = pendingCount + 1 -- 物品数据还在异步加载
				end

				local item = {
					itemID = itemID,
					name = ci.name,
					searchName = ci.name,
					icon = (meta and meta.icon) or (inst and inst.icon) or (itemID and GetItemIconSafe(itemID)) or nil,
					quality = meta and meta.quality or nil,
					fulfilled = 0, required = 0,
					owned = itemID and GetBagCount(itemID) or 0,
					need = need,
					price = price > 0 and price or 0,
					total = price > 0 and (price * need) or nil,
					buyable = true, blockReason = nil,
				}
				items[#items + 1] = item
				map.searchParts[#map.searchParts + 1] = tostring(ci.name):lower()
				qItemCount = qItemCount + 1
				if item.price > 0 then
					qPriced = qPriced + 1
					qCost = qCost + item.total
				else
					qUnpriced = qUnpriced + 1
				end
			end
			if #items > 0 then
				map.searchParts[#map.searchParts + 1] = tostring(cq.title):lower()
				map.quests[#map.quests + 1] = {
					questID = 0, title = cq.title, level = 0, items = items,
					buyableCount = #items, blockedCount = 0,
				}
				map.questCount = map.questCount + 1
				map.itemCount = map.itemCount + qItemCount
				map.pricedCount = map.pricedCount + qPriced
				map.unpricedCount = map.unpricedCount + qUnpriced
				map.totalCost = map.totalCost + qCost
				res.questCount = res.questCount + 1
				res.itemCount = res.itemCount + qItemCount
				res.pricedCount = res.pricedCount + qPriced
				res.unpricedCount = res.unpricedCount + qUnpriced
				res.totalCost = res.totalCost + qCost
			end
		end
		map.searchText = table.concat(map.searchParts, "\n")
		map.searchParts = nil
		orderedMaps[#orderedMaps + 1] = map
	end

	-- 物品数据还在异步加载时先等一小会儿（最多 1.6 秒），让列表一次成型而不是一件一件往外跳
	if pendingCount > 0 then
		if not pendingSince then pendingSince = now end
		if (now - pendingSince) < ITEM_DATA_WAIT_SECONDS then
			res.pending = true
			res.pendingCount = pendingCount
			return res
		end
	else
		pendingSince = nil
	end

	-- 地图按地图等级从高到低排序（同最高等级按最低等级、名称）
	table.sort(orderedMaps, function(a, b)
		local al, bl = a.maxLevel or 0, b.maxLevel or 0
		if al ~= bl then return al > bl end
		local amin, bmin = a.minLevel or 0, b.minLevel or 0
		if amin ~= bmin then return amin > bmin end
		return tostring(a.name) < tostring(b.name)
	end)

	res.maps = orderedMaps
	res.mapCount = #orderedMaps
	if pendingCount == 0 then pendingSince = nil end
	return res
end

-- 短缓存：面板每秒刷新时不必反复读任务日志（等待物品数据时 0.2 秒，其他 0.8 秒）
function Quest.GetModel(force)
	local now = (type(GetTime) == "function" and GetTime()) or 0
	local ttl = (questModelCache and questModelCache.pending) and 0.2 or 0.8
	if force or not questModelCache or (now - questModelAt) > ttl then
		questModelCache = Quest.Scan()
		questModelAt = now
	end
	return questModelCache
end

-- 登录后预热：提前请求任务物品数据并建好索引，第一次打开「任务」页就能一次成型、不闪烁
function Quest.Prewarm()
	local ok, res = pcall(Quest.GetModel, false)
	return ok and res or nil
end

function Quest.Invalidate(rebuildIndex)
	if rebuildIndex then
		nameIndex = nil
		nameIndexEmpty = false
		requestedItemData = {}
		catalogItemIDCache = {}
		zoneMapIDsCache = nil
		reverseMapCache = nil
		reverseMapAt = 0
		questMapOnce = {}
	end
	questModelCache = nil
	questModelAt = 0
end

-- /tcd quest debug：逐条打印目录物品的名字解析 / 价格结果，便于排查物品名对不上的条目
function Quest.GetDebugReport()
	local lines = {}
	local db = Auctionator and Auctionator.Database and Auctionator.Database.db
	local dbCount, idxCount = 0, 0
	if type(db) == "table" then for _ in pairs(db) do dbCount = dbCount + 1 end end
	if type(nameIndex) == "table" then for _ in pairs(nameIndex) do idxCount = idxCount + 1 end end
	lines[#lines + 1] = string.format("  Auctionator: api=%s dbKeys=%d nameIndex=%d",
		Prep.HasPriceSource() and "yes" or "no", dbCount, idxCount)
	lines[#lines + 1] = string.format("  采购目录：%d 张地图（按地图等级从高到低）", #QUEST_ITEM_CATALOG)
	local missing, total = 0, 0
	for _, cat in ipairs(QUEST_ITEM_CATALOG) do
		lines[#lines + 1] = string.format("  [%s] lv=%d-%d 任务=%d", cat.name, cat.minLevel, cat.maxLevel, #cat.quests)
		for _, cq in ipairs(cat.quests) do
			for _, ci in ipairs(cq.items) do
				total = total + 1
				local itemID = LookupItemByName(ci.name)
				local price = itemID and Prep.GetAHPrice(itemID) or nil
				if not itemID then missing = missing + 1 end
				lines[#lines + 1] = string.format("      %s x%d | %s | id=%s price=%s",
					ci.name, ci.need or 1, cq.title, tostring(itemID), tostring(price))
			end
		end
	end
	lines[#lines + 1] = string.format("  共 %d 项，未匹配到物品 ID：%d 项（多为译名/新物品差异，不影响清单显示）", total, missing)
	return lines
end

function Quest.PrintDebug()
	local ok, lines = pcall(Quest.GetDebugReport)
	print(L("|cffffd154[转化CD]|r 任务物品诊断（/tcd quest debug）："))
	if ok and type(lines) == "table" then
		for _, line in ipairs(lines) do print(line) end
	else
		print("  debug failed: " .. tostring(lines))
	end
end
