--[[
	TransmuteCD - 转换冷却监控 / 战斗中缺增益报警 / 出门备品 & 团本必备
	多角色独立记录、提前2分钟弹窗+声音报警、精美暗金UI面板
	适配 无限服 (WoW Forever, 正式服框架 build 16001) 及 Retail
]]

local ADDON_NAME, ns = ...
-- 本地化：Locale.lua 提供 ns.L；缺失时退化为原文
local L = ns.L or function(s) return s end

local ADDON_VERSION = "2.7.6" -- 与 TransmuteCD.toc 的 ## Version 保持一致
ns.version = ADDON_VERSION

-- ===================== 诊断日志 =====================
local DEBUG = false
local function dbg(msg)
	if DEBUG then
		print(L("|cff00ccff[转化CD-调试]|r ") .. tostring(msg))
	end
end

-- ===================== 监控配置 =====================
local WARN_BUFFER = 120 -- 提前报警时间：冷却结束前 2 分钟（120秒）

local CD_ORDER = { "arcanite", "salt", "mooncloth", "research" }

local CD_META = {
	arcanite = {
		label        = L("奥金锭"),
		short        = L("奥金"),
		tag          = "47h",
		desc         = L("炼金转化 · 47小时冷却"),
		spellID      = 17187,
		-- 炼金转化系法术共用冷却：本服还有军团石 1317279、点气成火等 17559~17566、25146
		-- 已有CD读取时要逐个查、取最长剩余，否则学了别的转化配方时读不到
		spellIDs     = { 17187, 1317279, 17559, 17560, 17561, 17562, 17563, 17564, 17565, 17566, 25146 },
		profID       = 171, -- 炼金术
		profNames    = { L("炼金"), "Alchemy" },
		defaultCD    = 47 * 3600,
		fallbackIcon = 133223, -- INV_Ingot_05
		accent       = { 0.95, 0.76, 0.24 }, -- 鎏金
	},
	salt = {
		label        = L("精炼石中盐"),
		short        = L("石中盐"),
		tag          = "71h",
		desc         = L("筛盐器 · 71小时冷却"),
		spellID      = 19566,
		itemID       = 15846,
		profID       = 165, -- 制皮
		profNames    = { L("制皮"), "Leatherworking" },
		defaultCD    = 71 * 3600,
		fallbackIcon = 133848, -- INV_Misc_Dust_02
		accent       = { 0.36, 0.78, 0.96 }, -- 冰蓝
	},
	mooncloth = {
		label        = L("月布"),
		short        = L("月布"),
		tag          = "95h",
		desc         = L("裁缝净化 · 95小时冷却"),
		spellID      = 18560,
		profID       = 197, -- 裁缝
		profNames    = { L("裁缝"), "Tailoring" },
		defaultCD    = 95 * 3600,
		fallbackIcon = 132896, -- INV_Fabric_MoonRag_01
		accent       = { 0.56, 0.92, 0.84 }, -- 月华银青
	},
	research = {
		label        = L("潜心研究"),
		short        = L("潜心"),
		tag          = "23h",
		desc         = L("专业传承 · 23小时冷却"),
		spellID      = 1225469,
		requireSpell = true, -- 按是否学会该传承技能判定
		defaultCD    = 23 * 3600,
		fallbackIcon = 133740, -- 潜心研究 IconID
		accent       = { 0.74, 0.54, 0.98 }, -- 秘法紫
	},
}

-- 运行时冷却总时长（允许从游戏 API 校准）
local CD = {}
local SPELL_TO_TYPE = {}
local TYPE_TO_SPELL = {}
for _, cdType in ipairs(CD_ORDER) do
	local m = CD_META[cdType]
	CD[cdType] = m.defaultCD
	for _, spellID in ipairs(m.spellIDs or { m.spellID }) do
		SPELL_TO_TYPE[spellID] = cdType
	end
	TYPE_TO_SPELL[cdType] = m.spellID
end
local SALT_ITEM_ID = 15846

-- 聊天记录兜底识别（表键不参与 L() 本地化，故英文客户端额外登记英文名）
local PRODUCTS = {
	["奥金锭"]     = "arcanite",
	["精炼石中盐"] = "salt",
	["月布"]       = "mooncloth",
	["Arcanite Bar"]          = "arcanite",
	["Refined Deeprock Salt"] = "salt",
	["Mooncloth"]             = "mooncloth",
}

-- 音效配置
local ALERT_SOUNDS = {
	warning = {
		kit  = (SOUNDKIT and (SOUNDKIT.ALARM_CLOCK_WARNING_3 or SOUNDKIT.RAID_WARNING)) or 8959,
		file = 567397, -- RaidWarning
	},
	ready = {
		kit  = (SOUNDKIT and (SOUNDKIT.READY_CHECK or SOUNDKIT.RAID_WARNING)) or 8960,
		file = 567407, -- ReadyCheck
	},
}

-- ===================== 数据存储 =====================
-- TransmuteCDDB[charKey][cdType] = epochStart
-- TransmuteCDDB._settings = { soundEnabled = true, showAlts = false, pos = { ... } }

local function IsCharEntry(key, val)
	return type(key) == "string" and key ~= "_settings" and type(val) == "table"
end

local function ExtractCharName(charKey)
	if type(charKey) ~= "string" then return "" end
	local _, name = charKey:match("^(.-)%s*%-%s*(.+)$")
	return (name or charKey):gsub("^%s+", ""):gsub("%s+$", "")
end

local function ExtractRealmName(charKey)
	if type(charKey) ~= "string" then return "" end
	local realm = charKey:match("^(.-)%s*%-%s*.+$")
	return (realm or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function IsValidRealm(r)
	return type(r) == "string" and r ~= "" and r:lower() ~= "realm"
end

local function GetRealmSafe()
	local r = GetRealmName and GetRealmName()
	if IsValidRealm(r) then return r end
	r = GetCVar and GetCVar("realmName")
	if IsValidRealm(r) then return r end
	return nil
end

-- 当前服务器名：接口暂时取不到时，用存档里出现最多的服务器名兜底（本服只有一个服，足够稳）
local function GuessOurRealm()
	local counts, best, bestN = {}, nil, 0
	for k, v in pairs(TransmuteCDDB or {}) do
		if IsCharEntry(k, v) then
			local rr = ExtractRealmName(k)
			if IsValidRealm(rr) then
				counts[rr] = (counts[rr] or 0) + 1
				if counts[rr] > bestN then best, bestN = rr, counts[rr] end
			end
		end
	end
	return best
end

local function GetOurRealm()
	return GetRealmSafe() or GuessOurRealm()
end

-- 角色显示名：调用 ResolveDisplayName（在 GetCharKey 之后实现），保证任何地方都输出完整角色名
local ResolveDisplayName
local function CharDisplayName(charKey)
	if ResolveDisplayName then return ResolveDisplayName(charKey) end
	local name = ExtractCharName(charKey)
	if name == "" then name = tostring(charKey or "") end
	local realm = ExtractRealmName(charKey)
	local curRealm = GetRealmSafe()
	if IsValidRealm(realm) and IsValidRealm(curRealm) and realm ~= curRealm then
		return name .. "·" .. realm
	end
	return name
end

-- 本服角色名是「名 + 姓」两段（各 6 字节）：UnitName 只给前半段，
-- GetUnitName("player", true) 才是完整名。登录瞬间姓可能还没下发，此时会短暂返回前半段。
local function GetPlayerFullName()
	local short = UnitName("player")
	if not short or short == "" or short == "Unknown" then return nil end
	local full = (GetUnitName and GetUnitName("player", true)) or short
	if type(full) ~= "string" or full == "" then full = short end
	-- 少数客户端该接口会带「-服务器」，去掉，服务器统一由 charKey 拼
	local realm = GetRealmSafe()
	if realm then
		local suffix = "-" .. realm
		if #full > #suffix and full:sub(-#suffix) == suffix then
			full = full:sub(1, #full - #suffix)
		end
	end
	return full
end

-- 键里没写服务器名的一律按当前服务器算，避免「碇真嗣 初號机」和「服务器 - 碇真嗣」被当成两个服
local function RealmKeyOf(charKey)
	local r = ExtractRealmName(charKey)
	if IsValidRealm(r) then return r end
	return GetOurRealm() or ""
end

-- 两个键是否指向同一个角色（兼容只有名字前半段的旧键）
local function IsSameChar(keyA, keyB)
	if not keyA or not keyB then return false end
	if keyA == keyB then return true end
	if RealmKeyOf(keyA) ~= RealmKeyOf(keyB) then return false end
	local a, b = ExtractCharName(keyA), ExtractCharName(keyB)
	if a == "" or b == "" then return false end
	if a == b then return true end
	local aHas, bHas = a:find(" ", 1, true) ~= nil, b:find(" ", 1, true) ~= nil
	if aHas and not bHas then
		return (a:match("^(.-)%s") or "") == b
	elseif bHas and not aHas then
		return (b:match("^(.-)%s") or "") == a
	end
	return false
end

-- 把旧键的数据并进规范键，逐项保留较新的时间戳（登录初期只有前半段名字 / 老版本存下的键）
local function MergeCharKeyInto(oldKey, newKey)
	if not TransmuteCDDB or oldKey == newKey then return false end
	if type(oldKey) ~= "string" or type(newKey) ~= "string" then return false end
	local src = TransmuteCDDB[oldKey]
	if type(src) ~= "table" then return false end
	local dst = TransmuteCDDB[newKey]
	if type(dst) ~= "table" then
		dst = {}
		TransmuteCDDB[newKey] = dst
	end
	for _, cdType in ipairs(CD_ORDER) do
		local ts = src[cdType]
		if type(ts) == "number" and (not dst[cdType] or ts > dst[cdType]) then
			dst[cdType] = ts
		end
	end
	TransmuteCDDB[oldKey] = nil
	return true
end

-- 按名字找回存档里已有的规范键：完全同名，或「只有名字前半段」时唯一对应的完整名键。
-- 登录初期姓还没下发，靠它直接复用上次存下的完整名键，不会再生成短名记录。
local function FindFullCharKey(name, realm)
	if not TransmuteCDDB or type(name) ~= "string" or name == "" then return nil end
	local wantRealm = realm or GetOurRealm() or ""
	local exact, prefix, prefixCount = nil, nil, 0
	local hasSpace = name:find(" ", 1, true) ~= nil
	for k, v in pairs(TransmuteCDDB) do
		if IsCharEntry(k, v) and RealmKeyOf(k) == wantRealm then
			local cname = ExtractCharName(k)
			if cname == name then
				exact = exact or k
			elseif not hasSpace and cname:sub(1, #name + 1) == name .. " " then
				prefixCount = prefixCount + 1
				prefix = k
			end
		end
	end
	-- 只有前半段名字时，唯一对应的完整名键优先（登录初期姓还没下发就走这条）
	if not hasSpace and prefixCount == 1 then return prefix end
	if exact then return exact end
	return nil
end

local function GetCharKey()
	local name = GetPlayerFullName()
	if not name then return nil end
	local realm = GetOurRealm()
	if realm then
		local key = realm .. " - " .. name
		if TransmuteCDDB then
			-- 登录初期只有名字前半段时，直接复用存档里已有的完整名键
			local fullKey = FindFullCharKey(name, realm)
			if fullKey and fullKey ~= key then
				MergeCharKeyInto(key, fullKey)
				return fullKey
			end
			MergeCharKeyInto(name, key)                    -- 更早期「没服务器名」的键
			local first = name:match("^(.-)%s")            -- 6+6 服的第一段（名）
			if first and first ~= "" and first ~= name then
				MergeCharKeyInto(realm .. " - " .. first, key)
				MergeCharKeyInto(first, key)
			end
		end
		return key
	end
	-- 若刚加载时尚未拿到服务器名，优先复用存档中该角色已有的规范 key
	local found = FindFullCharKey(name, nil)
	if found then return found end
	return name
end

local function GetDB()
	TransmuteCDDB = TransmuteCDDB or {}
	local key = GetCharKey()
	if not key then return {} end
	TransmuteCDDB[key] = TransmuteCDDB[key] or {}
	return TransmuteCDDB[key]
end

-- 显示用角色名：所有界面、弹窗、聊天提示统一走这里，永远给完整角色名
-- （当前角色实时取；其它角色优先用存档里已有的完整名键）
ResolveDisplayName = function(charKey)
	if not charKey then return "" end
	local name = ExtractCharName(charKey)
	if name == "" then name = tostring(charKey) end
	local curKey = GetCharKey()
	if curKey and IsSameChar(charKey, curKey) then
		local full = GetPlayerFullName()
		if full and #full > #name then name = full end
		-- 姓还没下发时，就用存档里已有的完整名键补全，保证界面从一开始就是全名
		local fk = FindFullCharKey(name, ExtractRealmName(charKey))
		if fk then
			local fn = ExtractCharName(fk)
			if #fn > #name then name = fn end
		end
	else
		local fullKey = FindFullCharKey(name, ExtractRealmName(charKey))
		if fullKey then name = ExtractCharName(fullKey) end
	end
	local realm, ourRealm = ExtractRealmName(charKey), GetOurRealm()
	if IsValidRealm(realm) and IsValidRealm(ourRealm) and realm ~= ourRealm then
		return name .. "·" .. realm
	end
	return name
end

local function GetSettings()
	TransmuteCDDB = TransmuteCDDB or {}
	local s = TransmuteCDDB._settings
	if type(s) ~= "table" then
		s = {}
		TransmuteCDDB._settings = s
	end
	if s.soundEnabled == nil then s.soundEnabled = true end
	if s.showAlts == nil then s.showAlts = false end
	if s.minimapButton == nil then s.minimapButton = true end
	if s.showOnLogin == nil then s.showOnLogin = true end
	-- 2.7.1 起「战斗中缺增益报警」默认关闭：旧版默认开启的存档一次性改为关闭，之后以用户手动开关为准
	if s.buffAlertDefaultOff ~= true then
		s.buffAlertDefaultOff = true
		s.buffAlertEnabled = false
	end
	if s.buffAlertEnabled == nil then s.buffAlertEnabled = false end
	return s
end

-- 分离"2分钟提前报警"和"完全就绪报警"标记，互不吞掉
local warnedPre = {}
local warnedReady = {}
local lastRecordTime = {} -- 防抖：避免同一次施法触发多次打印
local activeAlerts = {}   -- 当前弹窗展示的报警列表
local playerLearned = {}  -- 当前角色是否拥有各项专业/技能
local skillsDetected = false

-- 前置声明（严格使用 local，绝不污染全局 ToggleFrame，避免影响无限服 Y/K 快捷键）
local ToggleFrame
local UpdateStatusFrame
local ShowAlertPopup
local UpdateAlertPopup
local DismissAlertFor
local RefreshOptionsPanel
local OpenOptionsPanel

-- ===================== 图标获取 =====================
local function GetCDIcon(cdType)
	local meta = CD_META[cdType]
	if not meta then return 134400 end
	if meta.itemID then
		if C_Item and C_Item.GetItemIconByID then
			local ok, icon = pcall(C_Item.GetItemIconByID, meta.itemID)
			if ok and icon then return icon end
		end
		if GetItemIcon then
			local ok, icon = pcall(GetItemIcon, meta.itemID)
			if ok and icon then return icon end
		end
	end
	if meta.spellID then
		if C_Spell and C_Spell.GetSpellTexture then
			local ok, icon = pcall(C_Spell.GetSpellTexture, meta.spellID)
			if ok and icon then return icon end
		end
		if GetSpellTexture then
			local ok, icon = pcall(GetSpellTexture, meta.spellID)
			if ok and icon then return icon end
		end
	end
	return meta.fallbackIcon
end

-- ===================== 读取游戏真实CD =====================
local CLOCK_WRAP_SECONDS = 4294967.296 -- GetTime 时钟 2^32 毫秒回绕周期（约 49.7 天）
local TEN_DAYS = 10 * 24 * 3600

-- 个别客户端（TWW 起）冷却数据在战斗等场景会是「secret value」：
-- 直接比较/算术会抛错，这里统一转成普通数字，读不到就返回 nil 交由其他来源。
local function IsSecretValue(v)
	if v == nil then return false end
	if issecretvalue then
		local ok, s = pcall(issecretvalue, v)
		if ok and s == true then return true end
	end
	if canaccessvalue then
		local ok, a = pcall(canaccessvalue, v)
		if ok and a == false then return true end
	end
	return false
end

local function SafeNum(v)
	if type(v) ~= "number" then return nil end
	if IsSecretValue(v) then return nil end
	return v
end

local function GetSpellCandidates(cdType)
	local meta = CD_META[cdType]
	if meta and meta.spellIDs then return meta.spellIDs end
	local id = meta and meta.spellID or TYPE_TO_SPELL[cdType]
	if id then return { id } end
	return {}
end

local function NormalizeStart(start)
	local s = SafeNum(start)
	if not s or s == 0 then return nil end
	local gt = GetTime and GetTime() or 0
	local tm = time and time() or 0

	-- 关键：角色在客户端启动前就已经在CD中（例如重启/隔天登录），
	-- GetTime 原点比冷却开始时间晚，客户端会以 2^32ms 回绕把 start 丢到未来。
	-- 旧代码把它当异常丢弃 ->「已经有CD的角色读不到冷却」。先减一圈再算。
	if s > gt and (s - gt) > 60 then
		local unwrapped = s - CLOCK_WRAP_SECONDS
		if math.abs(unwrapped - gt) <= TEN_DAYS then
			return tm - gt + unwrapped
		end
	end
	if math.abs(s - gt) <= TEN_DAYS then
		return tm - gt + s
	elseif math.abs(s - tm) <= TEN_DAYS then
		return s
	end
	return nil
end

-- 直接算剩余时间（不要求 start > 0：回绕解开后 start 可能是负数）
local function ComputeRemaining(start, duration)
	local s, du = SafeNum(start), SafeNum(duration)
	if not s or not du or du <= 0 then return nil end
	local gt = GetTime and GetTime() or 0
	local tm = time and time() or 0

	if s > gt and (s - gt) > 60 then
		local unwrapped = s - CLOCK_WRAP_SECONDS
		if math.abs(unwrapped - gt) <= TEN_DAYS then
			return unwrapped + du - gt
		end
	end
	if math.abs(s - gt) <= TEN_DAYS then
		return s + du - gt
	end
	if math.abs(s - tm) <= TEN_DAYS then
		return s + du - tm
	end
	if GetServerTime then
		local ok, v = pcall(GetServerTime)
		local srvNow = ok and SafeNum(v) or nil
		if srvNow and srvNow > 0 and math.abs(s - srvNow) <= 30 * 24 * 3600 then
			return s + du - srvNow
		end
	end
	return nil
end

-- 返回：start（GetTime 基准，可能为负/回绕）、duration、remainingHint（仅 duration API 能给）
local function QuerySpellCooldown(spellID)
	if not spellID then return nil, nil, nil end

	-- 1) 新客户端 C_Spell.GetSpellCooldownDuration：直接给「剩余 / 总时长」
	if C_Spell and type(C_Spell.GetSpellCooldownDuration) == "function" then
		local ok, obj = pcall(C_Spell.GetSpellCooldownDuration, spellID, true)
		if ok and obj ~= nil and not IsSecretValue(obj) then
			local rem, tot
			if type(obj) == "table" then
				if type(obj.GetRemainingDuration) == "function" then
					local okR, r = pcall(obj.GetRemainingDuration, obj)
					rem = okR and SafeNum(r) or nil
				end
				if type(obj.GetTotalDuration) == "function" then
					local okT, t = pcall(obj.GetTotalDuration, obj)
					tot = okT and SafeNum(t) or nil
				end
			else
				local n = SafeNum(obj)
				if n and n > 0 then tot = n end
			end
			if rem and tot and rem > 0 and tot > 0 and rem <= tot + 60 then
				return nil, tot, rem
			end
		end
	end

	-- 2) 新客户端 C_Spell.GetSpellCooldown：结构表
	if C_Spell and type(C_Spell.GetSpellCooldown) == "function" then
		local ok, info = pcall(C_Spell.GetSpellCooldown, spellID)
		if ok and info ~= nil and not IsSecretValue(info) then
			local onGCD, disabled = false, false
			if not IsSecretValue(info.isOnGCD) and info.isOnGCD == true then onGCD = true end
			if not IsSecretValue(info.isEnabled) and info.isEnabled == false then disabled = true end
			local st, du = SafeNum(info.startTime), SafeNum(info.duration)
			if not onGCD and not disabled and st and du and du > 0 then
				return st, du, nil
			end
		end
	end

	-- 3) 旧接口 GetSpellCooldown
	if GetSpellCooldown then
		local ok, start, duration, enabled = pcall(GetSpellCooldown, spellID)
		if ok then
			local st, du = SafeNum(start), SafeNum(duration)
			local enOk = true
			if enabled ~= nil then
				if IsSecretValue(enabled) or enabled == 0 or enabled == false then enOk = false end
			end
			if enOk and st and du and du > 0 then
				return st, du, nil
			end
		end
	end
	return nil, nil, nil
end

local function QueryItemCooldown(itemID)
	if not itemID then return nil, nil end
	local function accept(s, d, en)
		local st, du = SafeNum(s), SafeNum(d)
		if not st or not du or du <= 0 then return nil end
		if en ~= nil then
			if IsSecretValue(en) or en == 0 or en == false then return nil end
		end
		return st, du
	end
	-- 本服读物品冷却的顺序：C_Container -> C_Item -> 旧接口
	if C_Container and type(C_Container.GetItemCooldown) == "function" then
		local ok, s, d, en = pcall(C_Container.GetItemCooldown, itemID)
		if ok then
			local st, du = accept(s, d, en)
			if st then return st, du end
		end
	end
	if C_Item and type(C_Item.GetItemCooldown) == "function" then
		local ok, s, d, en = pcall(C_Item.GetItemCooldown, itemID)
		if ok then
			local st, du = accept(s, d, en)
			if st then return st, du end
		end
	end
	if GetItemCooldown then
		local ok, s, d, en = pcall(GetItemCooldown, itemID)
		if ok then
			local st, du = accept(s, d, en)
			if st then return st, du end
		end
	end
	return nil, nil
end

-- 部分专业配方冷却只通过 C_TradeSkillUI.GetRecipeCooldown 暴露（返回剩余秒数）
local function QueryRecipeRemaining(spellID)
	if not spellID then return nil end
	local api = C_TradeSkillUI
	if type(api) == "table" and type(api.GetRecipeCooldown) == "function" then
		local ok, sec = pcall(api.GetRecipeCooldown, spellID)
		local rem = ok and SafeNum(sec) or nil
		if rem and rem > 0 then return rem end
	end
	return nil
end

-- ===================== 专业与技能检测 =====================
local function IsSpellLearned(spellID)
	if not spellID then return false end
	if C_SpellBook then
		if type(C_SpellBook.IsSpellKnown) == "function" then
			local ok, known = pcall(C_SpellBook.IsSpellKnown, spellID)
			if ok and known then return true end
		end
		if type(C_SpellBook.IsSpellInSpellBook) == "function" then
			local ok, known = pcall(C_SpellBook.IsSpellInSpellBook, spellID,
				(Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player) or 0, false)
			if ok and known then return true end
		end
		if type(C_SpellBook.IsSpellKnownOrInSpellBook) == "function" then
			local ok, known = pcall(C_SpellBook.IsSpellKnownOrInSpellBook, spellID)
			if ok and known then return true end
		end
	end
	if IsPlayerSpell then
		local ok, known = pcall(IsPlayerSpell, spellID)
		if ok and known then return true end
	end
	if IsSpellKnownOrOverridesKnown then
		local ok, known = pcall(IsSpellKnownOrOverridesKnown, spellID)
		if ok and known then return true end
	end
	if IsSpellKnown then
		local ok, known = pcall(IsSpellKnown, spellID)
		if ok and known then return true end
	end
	return false
end

local lastProfNames = {}

local function GetBagItemCount(itemID)
	if not itemID then return 0 end
	if C_Item and C_Item.GetItemCount then
		local ok, n = pcall(C_Item.GetItemCount, itemID, true, false, true)
		if ok and type(n) == "number" then return n end
	end
	if GetItemCount then
		local ok, n = pcall(GetItemCount, itemID, true, false, true)
		if ok and type(n) == "number" then return n end
	end
	return 0
end

local function UpdatePlayerSkills()
	local profIDs = {}
	local profNames = {}
	local apiAvailable = false

	-- 方式1：正式服 / 无限服标准 API GetProfessions + GetProfessionInfo
	-- 整个调用 pcall 包住：个别客户端接口存在但会抛错/返回 nil，
	-- 不能让方式1 卡死后面方式2 的兜底（2.5.1 玩家反馈：已有CD读不出来）
	if GetProfessions and GetProfessionInfo then
		local okList, p1, p2, p3, p4, p5, p6 = pcall(GetProfessions)
		if okList then
			for _, idx in ipairs({ p1, p2, p3, p4, p5, p6 }) do
				if idx then
					local ok, name, _, _, _, _, _, skillLine = pcall(GetProfessionInfo, idx)
					if ok then
						if skillLine then
							profIDs[skillLine] = true
							apiAvailable = true
						end
						if type(name) == "string" and name ~= "" then
							table.insert(profNames, name)
							apiAvailable = true
						end
					end
				end
			end
		end
	end

	-- 方式2：兜底旧版技能栏 API（不管方式1有没有结果都再扫一遍，两路结果合并）
	if GetNumSkillLines and GetSkillLineInfo then
		local okN, n = pcall(GetNumSkillLines)
		if okN and type(n) == "number" and n > 0 then
			for i = 1, n do
				local ok, name, isHeader = pcall(GetSkillLineInfo, i)
				if ok and not isHeader and type(name) == "string" and name ~= "" then
					table.insert(profNames, name)
					apiAvailable = true
				end
			end
		end
	end
	lastProfNames = profNames

	local function hasProf(meta)
		if meta.profID and profIDs[meta.profID] then return true end
		if meta.profNames then
			for _, pn in ipairs(profNames) do
				for _, target in ipairs(meta.profNames) do
					if pn:find(target, 1, true) then return true end
				end
			end
		end
		return false
	end

	local db = GetDB()
	for _, cdType in ipairs(CD_ORDER) do
		local meta = CD_META[cdType]
		if cdType == "salt" then
			-- 筛盐器（15846）是工程制造的道具，任何职业拿到都能用，不按制皮专业卡
			local s, d = QuerySpellCooldown(meta.spellID)
			local onSpellCD = (s and d and d >= 600 and d <= 864000)
			local is, idur = QueryItemCooldown(SALT_ITEM_ID)
			local onItemCD = (is and idur and idur >= 600 and idur <= 864000)
			playerLearned[cdType] = hasProf(meta) or onSpellCD or onItemCD
				or GetBagItemCount(SALT_ITEM_ID) > 0 or db[cdType] ~= nil or IsSpellLearned(meta.spellID)
		elseif meta.requireSpell then
			-- 潜心研究：学会该传承法术，或正在冷却中，或已有有效施法记录
			local s, d = QuerySpellCooldown(meta.spellID)
			local onRealCD = (s and d and d >= 600 and d <= 864000)
			playerLearned[cdType] = IsSpellLearned(meta.spellID) or onRealCD or (db[cdType] ~= nil)
		else
			-- 专业类（奥金/月布）：必须拥有对应专业，或学会该专业法术
			local okProf = hasProf(meta)
			local okSpell = IsSpellLearned(meta.spellID)
			playerLearned[cdType] = okProf or okSpell
		end
	end
	skillsDetected = apiAvailable

	-- 注意：不再自动删除「检测为未学会」的存档记录。
	-- 专业接口在登录初期/部分客户端可能拿不到数据，误删会把玩家正在走的CD直接抹掉；
	-- 是否显示卡片由界面层按 playerLearned / 现有记录决定即可。
end

local function SyncFromGame(cdType)
	local meta = CD_META[cdType]
	if not meta then return false end
	-- 游戏 API 报出真实冷却就是最权威的证据，不再按「专业检测」拦同步：
	-- 接口抽风、刚重启客户端（GetTime 回绕）、学了同系其他转化配方时，已有CD都能读出来。
	local MAX_DUR = 10 * 24 * 3600 -- 10天
	local MIN_DUR = 10 * 60        -- 10分钟（过滤掉 1.5s GCD）
	local now = time()

	local bestDur, bestRemain = nil, nil
	local function consider(rem, dur)
		rem, dur = SafeNum(rem), SafeNum(dur)
		if not rem or not dur or dur < MIN_DUR or dur > MAX_DUR then return end
		if rem < -WARN_BUFFER or rem > MAX_DUR then return end
		if not bestRemain or rem > bestRemain then
			bestRemain, bestDur = rem, dur
		end
	end

	-- 筛盐器：物品冷却（15846）+ 法术冷却（19566）都查
	if cdType == "salt" then
		local istart, idur = QueryItemCooldown(SALT_ITEM_ID)
		if istart and idur then
			consider(ComputeRemaining(istart, idur), idur)
		end
	end

	-- 法术冷却：同系多个法术逐个查（如炼金转化共用冷却），取剩余时间最长的那个
	for _, spellID in ipairs(GetSpellCandidates(cdType)) do
		local start, duration, remHint = QuerySpellCooldown(spellID)
		if duration and duration >= MIN_DUR and duration <= MAX_DUR then
			if remHint then
				consider(remHint, duration)
			elseif start then
				local rem = ComputeRemaining(start, duration)
				if rem then
					consider(rem, duration)
				else
					dbg(string.format(L("无法判断 %s 的 start 基准（start=%s GetTime=%s time=%s），放弃同步"),
						cdType, tostring(start), tostring(GetTime and GetTime()), tostring(now)))
				end
			end
		end
		-- 配方冷却兜底：C_TradeSkillUI.GetRecipeCooldown 只给剩余秒数，按默认总时长反推开始时间
		if not bestRemain then
			local rem = QueryRecipeRemaining(spellID)
			if rem then
				consider(rem, meta.defaultCD)
			end
		end
		if bestRemain then break end -- 同系共用冷却，拿到一个有效剩余时间即可
	end

	if not bestRemain then return false end
	local duration = bestDur or meta.defaultCD
	local epochStart = now + bestRemain - duration
	local remaining = (epochStart + duration) - now
	if remaining < -WARN_BUFFER or remaining > MAX_DUR then
		dbg(string.format(L("%s 剩余时间异常（%.1f 小时），放弃同步"), cdType, remaining / 3600))
		return false
	end

	CD[cdType] = duration
	local charKey = GetCharKey()
	if not charKey then return false end
	local db = GetDB()
	local prev = db[cdType]
	db[cdType] = epochStart
	playerLearned[cdType] = true
	-- 若检测到新一轮冷却（开始时间明显更新），重置该项提醒状态
	if prev and math.abs(epochStart - prev) > 60 and remaining > WARN_BUFFER then
		local warnKey = charKey .. "|" .. cdType
		warnedPre[warnKey] = nil
		warnedReady[warnKey] = nil
		if DismissAlertFor then DismissAlertFor(charKey, cdType) end
	end
	return true
end

-- ===================== 时间格式化工具 =====================
local function FormatRemaining(seconds)
	if seconds <= 0 then return L("已就绪") end
	local h = math.floor(seconds / 3600)
	local m = math.floor((seconds % 3600) / 60)
	local s = math.floor(seconds % 60)
	if h > 0 then
		return string.format(L("%d时%02d分%02d秒"), h, m, s)
	elseif m > 0 then
		return string.format(L("%d分%02d秒"), m, s)
	else
		return string.format(L("%d秒"), s)
	end
end

local function FormatCompact(seconds)
	if seconds <= 0 then return L("|cff34eb7a就绪|r") end
	local h = math.floor(seconds / 3600)
	local m = math.floor((seconds % 3600) / 60)
	local s = math.floor(seconds % 60)
	if h > 0 then
		return string.format("%dh%02dm", h, m)
	elseif m > 0 then
		return string.format("%dm%02ds", m, s)
	else
		return string.format("%ds", s)
	end
end

local function FormatReadyTime(readyTime)
	local now = time()
	local targetDay = date("%Y%m%d", readyTime)
	local today     = date("%Y%m%d", now)
	local tomorrow  = date("%Y%m%d", now + 86400)
	local dayAfter  = date("%Y%m%d", now + 172800)
	local hm        = date("%H:%M", readyTime)

	if targetDay == today then
		return L("今天 ") .. hm
	elseif targetDay == tomorrow then
		return L("明天 ") .. hm
	elseif targetDay == dayAfter then
		return L("后天 ") .. hm
	else
		return date("%m/%d %H:%M", readyTime)
	end
end

local function GetRemaining(cdType, charData)
	local db = charData or GetDB()
	local startTime = db[cdType]
	if not startTime then return nil end
	return (startTime + CD[cdType]) - time()
end

local function GetReadyTime(cdType, charData)
	local db = charData or GetDB()
	local startTime = db[cdType]
	if not startTime then return nil end
	return startTime + CD[cdType]
end

-- ===================== 记录逻辑 =====================
local function RecordCD(cdType, silent)
	local meta = CD_META[cdType]
	if not meta then return end

	local now = time()
	local charKey = GetCharKey()
	if not charKey then return end
	local debounceKey = charKey .. "|" .. cdType
	if not silent and lastRecordTime[debounceKey] and (now - lastRecordTime[debounceKey]) < 3 then
		return
	end
	lastRecordTime[debounceKey] = now

	local db = GetDB()
	local start, duration, remHint
	if cdType == "salt" then
		local st, du = QueryItemCooldown(SALT_ITEM_ID)
		if du and du >= 600 and du <= 864000 then
			start, duration = st, du
		else
			start, duration, remHint = QuerySpellCooldown(meta.spellID)
		end
	else
		for _, spellID in ipairs(GetSpellCandidates(cdType)) do
			local st, du, hint = QuerySpellCooldown(spellID)
			if du then
				start, duration, remHint = st, du, hint
				break
			end
		end
	end

	if duration and duration >= 600 and duration <= 864000 then
		CD[cdType] = duration
		local epochStart
		if remHint and remHint > 0 then
			epochStart = now + remHint - duration
		elseif start then
			epochStart = NormalizeStart(start)
			if not epochStart then
				local rem = ComputeRemaining(start, duration)
				if rem then epochStart = now + rem - duration end
			end
		end
		db[cdType] = epochStart or now
	else
		db[cdType] = now
	end

	warnedPre[debounceKey] = nil
	warnedReady[debounceKey] = nil
	playerLearned[cdType] = true
	if DismissAlertFor then
		DismissAlertFor(charKey, cdType)
	end

	if not silent then
		print(string.format(L("|cffffd154[转化CD]|r 已记录 |cff34eb7a%s|r 冷却，%s 后就绪（%s）。"),
			meta.label, FormatRemaining(CD[cdType]), FormatReadyTime(db[cdType] + CD[cdType])))
	end
	if UpdateStatusFrame and TransmuteCDStatusFrame and TransmuteCDStatusFrame:IsShown() then
		UpdateStatusFrame()
	end
end

local function SyncAllFromGame()
	local synced = 0
	for _, cdType in ipairs(CD_ORDER) do
		local ok = SyncFromGame(cdType)
		if ok then
			synced = synced + 1
			local remaining = GetRemaining(cdType)
			dbg(string.format(L("从游戏同步到 %s 的CD：时长 %.1f 小时，剩余 %.1f 小时"),
				CD_META[cdType].label, CD[cdType] / 3600, (remaining or 0) / 3600))
		end
	end
	return synced
end

-- 自动合并重复角色记录：同名（含只有前半段的旧键）合成一条，逐项保留最新的 CD 时间戳，
-- 旧键直接删掉，所以多角色面板只显示真正的另一个号。
local function DeduplicateDB()
	if not TransmuteCDDB then return 0 end
	local currentRealm = GetOurRealm()
	local mergedCount = 0

	-- 0) 丢掉空壳记录（只剩表头、没有任何计时）
	for k, v in pairs(TransmuteCDDB) do
		if IsCharEntry(k, v) and next(v) == nil then
			TransmuteCDDB[k] = nil
		end
	end

	-- 1) 同名同服合成一条（键里漏了服务器名的按当前服务器算）
	local byName = {}
	for k, v in pairs(TransmuteCDDB) do
		if IsCharEntry(k, v) then
			local cname = ExtractCharName(k)
			if cname == "" or cname == "Unknown" then
				TransmuteCDDB[k] = nil
			else
				local id = RealmKeyOf(k) .. "\0" .. cname
				byName[id] = byName[id] or {}
				table.insert(byName[id], k)
			end
		end
	end
	for _, list in pairs(byName) do
		if #list > 1 then
			table.sort(list, function(x, y)
				local xr, yr = IsValidRealm(ExtractRealmName(x)), IsValidRealm(ExtractRealmName(y))
				if xr ~= yr then return xr end
				return #x > #y
			end)
			local target = list[1]
			for i = 2, #list do
				if MergeCharKeyInto(list[i], target) then
					mergedCount = mergedCount + 1
				end
			end
		end
	end

	-- 2) 6+6 服：旧版只存了名字第一段。若它只对应唯一一个「第一段 + 空格 + 姓」的完整键就并过去；
	--    同前缀有多个完整名时保持原样，宁可多一条也不把两个号并错。
	local fullByShort = {}
	for k, v in pairs(TransmuteCDDB) do
		if IsCharEntry(k, v) then
			local cname = ExtractCharName(k)
			local first = cname:find(" ", 1, true) and cname:match("^(.-)%s")
			if first and first ~= "" then
				local id = RealmKeyOf(k) .. "\0" .. first
				fullByShort[id] = fullByShort[id] or {}
				table.insert(fullByShort[id], k)
			end
		end
	end
	local shortKeys = {}
	for k, v in pairs(TransmuteCDDB) do
		if IsCharEntry(k, v) and not ExtractCharName(k):find(" ", 1, true) then
			table.insert(shortKeys, k)
		end
	end
	for _, k in ipairs(shortKeys) do
		local list = fullByShort[RealmKeyOf(k) .. "\0" .. ExtractCharName(k)]
		if list and #list == 1 and list[1] ~= k and MergeCharKeyInto(k, list[1]) then
			mergedCount = mergedCount + 1
		end
	end

	-- 3) 规范键统一带上服务器前缀（老版本偶尔存成没有服务器名的「碇真嗣 初號机」）
	if IsValidRealm(currentRealm) then
		for k, v in pairs(TransmuteCDDB) do
			if IsCharEntry(k, v) and not IsValidRealm(ExtractRealmName(k)) then
				local newKey = currentRealm .. " - " .. ExtractCharName(k)
				if not TransmuteCDDB[newKey] then
					TransmuteCDDB[newKey] = v
					TransmuteCDDB[k] = nil
					mergedCount = mergedCount + 1
				elseif MergeCharKeyInto(k, newKey) then
					mergedCount = mergedCount + 1
				end
			end
		end
	end

	return mergedCount
end

local function CleanInvalidData()
	local MAX_DUR = 10 * 24 * 3600
	local cleaned = false
	for charKey, data in pairs(TransmuteCDDB or {}) do
		if IsCharEntry(charKey, data) then
			for _, cdType in ipairs(CD_ORDER) do
				local startTime = data[cdType]
				if startTime then
					local remaining = (startTime + CD[cdType]) - time()
					if remaining > MAX_DUR or remaining < -MAX_DUR then
						data[cdType] = nil
						cleaned = true
						dbg(L("清理异常数据：") .. charKey .. L(" 的 ") .. CD_META[cdType].label)
					end
				end
			end
		end
	end
	return cleaned
end

-- 聊天消息在新客户端的部分场景下是秘密字符串（secret string），不能直接调用 :find/:sub 等方法，
-- 否则会报「尝试索引秘密字符串值」。先判断再查找，并用 pcall 兜底。
local function SafeStringFind(text, pattern)
	if type(text) ~= "string" or type(pattern) ~= "string" then return nil end
	if IsSecretValue(text) or IsSecretValue(pattern) then return nil end
	local ok, pos = pcall(string.find, text, pattern, 1, true)
	if ok then return pos end
	return nil
end

local function OnChatMessage(self, event, ...)
	local text = ...
	if not text or IsSecretValue(text) then return end
	local isCraftMsg = SafeStringFind(text, L("制造")) or SafeStringFind(text, L("获得")) or SafeStringFind(text, L("转化"))
	if not isCraftMsg then return end
	for product, cdType in pairs(PRODUCTS) do
		if SafeStringFind(text, product) then
			RecordCD(cdType)
			return
		end
	end
end

-- 注：COMBAT_LOG_EVENT_UNFILTERED 在 2.6.1 曾因个别客户端判成受保护而移除；
-- 2.7.6 起仅用于战斗缺增益报警的影子状态更新，并且走 SafeRegister（注册失败只记入
-- failedEvents 不影响加载），另外施法成功还有 UNIT_SPELLCAST_SUCCEEDED 兜底。

-- ===================== 声音与屏幕提示 =====================
-- 不用 UIErrorsFrame / RaidNotice_AddMessage(RaidWarningFrame)：这两个是暴雪受保护 UI，
-- 从插件调用会被判定「该功能只对暴雪的UI开放」并弹「TransmuteCD 已被禁用」对话框（日誌、弹药提醒都会触发）。
-- 改为自绘屏幕中上方提示条，4 秒自动消失。
local centerMsgFrame
local centerMsgSeq = 0
local function EnsureCenterMsgFrame()
	if centerMsgFrame then return centerMsgFrame end
	local f = CreateFrame("Frame", "TransmuteCDCenterMessage", UIParent)
	f:SetSize(600, 52)
	f:SetPoint("CENTER", UIParent, "CENTER", 0, 165)
	f:SetFrameStrata("HIGH")
	f:SetFrameLevel(60)
	f:Hide()
	local bg = f:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(f)
	bg:SetColorTexture(0.06, 0.05, 0.03, 0.82)
	local topLine = f:CreateTexture(nil, "ARTWORK")
	topLine:SetPoint("TOPLEFT")
	topLine:SetPoint("TOPRIGHT")
	topLine:SetHeight(1)
	topLine:SetColorTexture(0.85, 0.68, 0.28, 0.85)
	local bottomLine = f:CreateTexture(nil, "ARTWORK")
	bottomLine:SetPoint("BOTTOMLEFT")
	bottomLine:SetPoint("BOTTOMRIGHT")
	bottomLine:SetHeight(1)
	bottomLine:SetColorTexture(0.85, 0.68, 0.28, 0.85)
	local fs = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	fs:SetPoint("CENTER", f, "CENTER", 0, 0)
	fs:SetWidth(580)
	fs:SetJustifyH("CENTER")
	fs:SetShadowOffset(1, -1)
	fs:SetShadowColor(0, 0, 0, 1)
	f.text = fs
	centerMsgFrame = f
	return f
end

local function ShowCenterMessage(msg, r, g, b)
	if not msg or msg == "" then return end
	local f = EnsureCenterMsgFrame()
	f.text:SetText(msg)
	f.text:SetTextColor(r or 1.0, g or 0.82, b or 0.15)
	f:Show()
	centerMsgSeq = centerMsgSeq + 1
	local seq = centerMsgSeq
	if C_Timer and C_Timer.After then
		C_Timer.After(4, function()
			if seq == centerMsgSeq and centerMsgFrame then centerMsgFrame:Hide() end
		end)
	end
end

local function PlaySoundOnce(kind)
	local cfg = ALERT_SOUNDS[kind] or ALERT_SOUNDS.warning
	local played = false
	if PlaySound and cfg.kit then
		local ok, willPlay = pcall(PlaySound, cfg.kit, "Master")
		if ok and willPlay then played = true end
	end
	if not played and PlaySoundFile and cfg.file then
		pcall(PlaySoundFile, cfg.file, "Master")
	end
end

local function PlayAlertSound(kind)
	if not GetSettings().soundEnabled then return end
	PlaySoundOnce(kind)
	-- 2分钟提前报警：间隔 0.55 秒补响一声，更醒目
	if kind == "warning" and C_Timer and C_Timer.After then
		C_Timer.After(0.55, function()
			if GetSettings().soundEnabled then
				PlaySoundOnce("ready")
			end
		end)
	end
end

-- ===================== UI 辅助绘制 =====================
local function SetFontSize(fs, size, flags)
	local fontPath, _, oldFlags = fs:GetFont()
	if fontPath then
		fs:SetFont(fontPath, size, flags ~= nil and flags or (oldFlags or ""))
	end
end

local function SetVerticalGradient(tex, r1, g1, b1, a1, r2, g2, b2, a2)
	tex:SetColorTexture(1, 1, 1, 1)
	if CreateColor and tex.SetGradient then
		local ok = pcall(function()
			tex:SetGradient("VERTICAL", CreateColor(r2, g2, b2, a2), CreateColor(r1, g1, b1, a1))
		end)
		if ok then return end
	end
	tex:SetColorTexture(r1, g1, b1, a1)
end

local function CreateBorderLines(parent, thickness, r, g, b, a, inset)
	inset = inset or 0
	local edges = {}
	local function mk()
		local t = parent:CreateTexture(nil, "BORDER")
		t:SetColorTexture(r, g, b, a)
		return t
	end
	edges.top = mk()
	edges.top:SetPoint("TOPLEFT", parent, "TOPLEFT", inset, -inset)
	edges.top:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -inset, -inset)
	edges.top:SetHeight(thickness)

	edges.bottom = mk()
	edges.bottom:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", inset, inset)
	edges.bottom:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -inset, inset)
	edges.bottom:SetHeight(thickness)

	edges.left = mk()
	edges.left:SetPoint("TOPLEFT", parent, "TOPLEFT", inset, -inset)
	edges.left:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", inset, inset)
	edges.left:SetWidth(thickness)

	edges.right = mk()
	edges.right:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -inset, -inset)
	edges.right:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -inset, inset)
	edges.right:SetWidth(thickness)

	function edges:SetColor(nr, ng, nb, na)
		self.top:SetColorTexture(nr, ng, nb, na)
		self.bottom:SetColorTexture(nr, ng, nb, na)
		self.left:SetColorTexture(nr, ng, nb, na)
		self.right:SetColorTexture(nr, ng, nb, na)
	end
	return edges
end

local function CreateRoundedFrame(frameType, name, parent)
	local template = BackdropTemplateMixin and "BackdropTemplate" or nil
	return CreateFrame(frameType, name, parent, template)
end

-- 统一小圆角样式（使用暴雪原生平滑圆角 Tooltip 边框，兼顾所有版本）
local function ApplyRoundedStyle(frame, edgeSize, inset, bgR, bgG, bgB, bgA, bdR, bdG, bdB, bdA)
	edgeSize = edgeSize or 12
	inset = inset or 3
	if frame.SetBackdrop then
		frame:SetBackdrop({
			bgFile   = "Interface\\Buttons\\WHITE8x8",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile     = false,
			edgeSize = edgeSize,
			insets   = { left = inset, right = inset, top = inset, bottom = inset },
		})
		frame:SetBackdropColor(bgR, bgG, bgB, bgA)
		frame:SetBackdropBorderColor(bdR, bdG, bdB, bdA)
		frame._useBackdrop = true
	else
		frame._fallbackBg = frame:CreateTexture(nil, "BACKGROUND")
		frame._fallbackBg:SetAllPoints(frame)
		frame._fallbackBg:SetColorTexture(bgR, bgG, bgB, bgA)
		frame._fallbackBorder = CreateBorderLines(frame, 1, bdR, bdG, bdB, bdA)
	end

	function frame:SetRoundedBgColor(r, g, b, a)
		if self._useBackdrop then
			self:SetBackdropColor(r, g, b, a)
		elseif self._fallbackBg then
			self._fallbackBg:SetColorTexture(r, g, b, a)
		end
	end

	function frame:SetRoundedBorderColor(r, g, b, a)
		if self._useBackdrop then
			self:SetBackdropBorderColor(r, g, b, a)
		elseif self._fallbackBorder then
			self._fallbackBorder:SetColor(r, g, b, a)
		end
	end
end

-- 支持自定义独立底色、悬停色、边框色与小字号的小圆角精致按钮
local function CreateStyledButton(parent, width, height, text, style)
	style = style or {}
	local bg  = style.bg    or { 0.16, 0.17, 0.24, 0.92 }
	local hov = style.hover or { math.min(1, bg[1] + 0.10), math.min(1, bg[2] + 0.10), math.min(1, bg[3] + 0.12), 1.0 }
	local bd  = style.bd    or { 0.85, 0.72, 0.34, 0.72 }
	local txt = style.txt   or { 0.96, 0.94, 0.88 }
	local fontSize = style.fontSize or 10.5

	local btn = CreateRoundedFrame("Button", nil, parent)
	btn:SetSize(width, height)
	btn._bgColor = bg
	btn._hoverColor = hov
	btn._bdColor = bd
	btn._txtColor = txt

	ApplyRoundedStyle(btn, 9, 2, bg[1], bg[2], bg[3], bg[4], bd[1], bd[2], bd[3], bd[4])

	btn.label = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	btn.label:SetPoint("CENTER", btn, "CENTER", 0, 0)
	SetFontSize(btn.label, fontSize, "")
	btn.label:SetText(text)
	btn.label:SetTextColor(txt[1], txt[2], txt[3])

	function btn:SetStyleColors(newBg, newHov, newBd, newTxt)
		self._bgColor = newBg
		self._hoverColor = newHov
		self._bdColor = newBd
		self._txtColor = newTxt
		self:SetRoundedBgColor(newBg[1], newBg[2], newBg[3], newBg[4])
		self:SetRoundedBorderColor(newBd[1], newBd[2], newBd[3], newBd[4])
		self.label:SetTextColor(newTxt[1], newTxt[2], newTxt[3])
	end

	btn:SetScript("OnEnter", function(self)
		local h = self._hoverColor
		local b = self._bdColor
		self:SetRoundedBgColor(h[1], h[2], h[3], h[4])
		self:SetRoundedBorderColor(b[1], b[2], b[3], 1.0)
		self.label:SetTextColor(1, 0.98, 0.92)
		if self.tooltipText then
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:SetText(self.tooltipText, 1, 0.86, 0.35)
			if self.tooltipSub then
				GameTooltip:AddLine(self.tooltipSub, 0.8, 0.82, 0.88, true)
			end
			GameTooltip:Show()
		end
	end)
	btn:SetScript("OnLeave", function(self)
		local c = self._bgColor
		local b = self._bdColor
		local t = self._txtColor
		self:SetRoundedBgColor(c[1], c[2], c[3], c[4])
		self:SetRoundedBorderColor(b[1], b[2], b[3], b[4])
		self.label:SetTextColor(t[1], t[2], t[3])
		GameTooltip:Hide()
	end)
	return btn
end

-- ===================== UI：2分钟预警 / 就绪 精美弹窗 =====================
local function CreateAlertPopup()
	if TransmuteCDAlertPopup then return TransmuteCDAlertPopup end

	local p = CreateRoundedFrame("Frame", "TransmuteCDAlertPopup", UIParent)
	p:SetSize(382, 138)
	p:SetPoint("CENTER", UIParent, "CENTER", 0, 175)
	p:SetFrameStrata("DIALOG")
	p:SetFrameLevel(100)
	p:EnableMouse(true)
	p:SetMovable(true)
	p:SetClampedToScreen(true)
	p:RegisterForDrag("LeftButton")
	p:SetScript("OnDragStart", function(self) self:StartMoving() end)
	p:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)

	-- 圆角外阴影
	p.shadow = CreateRoundedFrame("Frame", nil, p)
	p.shadow:SetFrameLevel(math.max(1, p:GetFrameLevel() - 1))
	p.shadow:SetPoint("TOPLEFT", p, "TOPLEFT", -4, 4)
	p.shadow:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", 4, -4)
	ApplyRoundedStyle(p.shadow, 14, 4, 0, 0, 0, 0.58, 0, 0, 0, 0.65)

	-- 小圆角主体与发光边框
	ApplyRoundedStyle(p, 13, 3, 0.07, 0.08, 0.12, 0.97, 1.0, 0.68, 0.16, 0.95)

	-- 顶部柔光渐变装饰
	p.topSheen = p:CreateTexture(nil, "ARTWORK", nil, -1)
	p.topSheen:SetPoint("TOPLEFT", p, "TOPLEFT", 4, -4)
	p.topSheen:SetPoint("TOPRIGHT", p, "TOPRIGHT", -4, -4)
	p.topSheen:SetHeight(30)
	SetVerticalGradient(p.topSheen, 0.22, 0.15, 0.08, 0.55, 0.07, 0.08, 0.12, 0.0)

	-- 顶部状态标签
	p.badge = p:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	p.badge:SetPoint("TOPLEFT", p, "TOPLEFT", 16, -12)
	SetFontSize(p.badge, 12.5, "")
	p.badge:SetText(L("冷却即将就绪"))

	-- 右上关闭 ×
	p.closeBtn = CreateStyledButton(p, 20, 20, "×", {
		bg = { 0.34, 0.11, 0.14, 0.90 },
		hover = { 0.52, 0.16, 0.20, 1.0 },
		bd = { 0.88, 0.36, 0.38, 0.80 },
		txt = { 1.0, 0.85, 0.85 },
		fontSize = 11,
	})
	p.closeBtn:SetPoint("TOPRIGHT", p, "TOPRIGHT", -10, -9)
	p.closeBtn:SetScript("OnClick", function()
		wipe(activeAlerts)
		p:Hide()
	end)

	-- 分隔线
	p.div = p:CreateTexture(nil, "ARTWORK")
	p.div:SetPoint("TOPLEFT", p, "TOPLEFT", 14, -34)
	p.div:SetPoint("TOPRIGHT", p, "TOPRIGHT", -14, -34)
	p.div:SetHeight(1)
	p.div:SetColorTexture(1, 0.78, 0.28, 0.28)

	-- 小圆角图标容器
	p.iconFrame = CreateRoundedFrame("Frame", nil, p)
	p.iconFrame:SetSize(46, 46)
	p.iconFrame:SetPoint("TOPLEFT", p, "TOPLEFT", 16, -44)
	ApplyRoundedStyle(p.iconFrame, 9, 2, 0.04, 0.04, 0.06, 0.95, 1.0, 0.75, 0.22, 0.95)

	p.icon = p.iconFrame:CreateTexture(nil, "ARTWORK")
	p.icon:SetPoint("TOPLEFT", p.iconFrame, "TOPLEFT", 3, -3)
	p.icon:SetPoint("BOTTOMRIGHT", p.iconFrame, "BOTTOMRIGHT", -3, 3)
	p.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

	-- 标题与倒计时
	p.itemTitle = p:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	p.itemTitle:SetPoint("TOPLEFT", p.iconFrame, "TOPRIGHT", 12, -2)
	p.itemTitle:SetPoint("RIGHT", p, "RIGHT", -16, 0)
	p.itemTitle:SetJustifyH("LEFT")

	p.countdown = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	p.countdown:SetPoint("TOPLEFT", p.itemTitle, "BOTTOMLEFT", 0, -5)
	p.countdown:SetPoint("RIGHT", p, "RIGHT", -16, 0)
	p.countdown:SetJustifyH("LEFT")

	p.extraInfo = p:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	p.extraInfo:SetPoint("TOPLEFT", p.countdown, "BOTTOMLEFT", 0, -3)
	p.extraInfo:SetPoint("RIGHT", p, "RIGHT", -16, 0)
	p.extraInfo:SetJustifyH("LEFT")
	SetFontSize(p.extraInfo, 10.5, "")
	p.extraInfo:SetTextColor(0.68, 0.72, 0.80)

	-- 底部按钮栏
	p.openBtn = CreateStyledButton(p, 96, 24, L("打开主面板"), {
		bg = { 0.11, 0.26, 0.38, 0.94 },
		hover = { 0.16, 0.38, 0.54, 1.0 },
		bd = { 0.38, 0.76, 0.96, 0.85 },
		txt = { 0.86, 0.96, 1.0 },
		fontSize = 11,
	})
	p.openBtn:SetPoint("BOTTOMLEFT", p, "BOTTOMLEFT", 16, 12)
	p.openBtn:SetScript("OnClick", function()
		if TransmuteCDStatusFrame then
			TransmuteCDStatusFrame:Show()
			UpdateStatusFrame()
		else
			ToggleFrame()
		end
	end)

	p.okBtn = CreateStyledButton(p, 96, 24, L("知道了"), {
		bg = { 0.38, 0.27, 0.08, 0.94 },
		hover = { 0.52, 0.38, 0.12, 1.0 },
		bd = { 0.95, 0.76, 0.26, 0.90 },
		txt = { 1.0, 0.95, 0.80 },
		fontSize = 11,
	})
	p.okBtn:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -16, 12)
	p.okBtn:SetScript("OnClick", function()
		wipe(activeAlerts)
		p:Hide()
	end)

	p:SetScript("OnMouseDown", function(self, button)
		if button == "RightButton" then
			wipe(activeAlerts)
			self:Hide()
		end
	end)

	-- 呼吸灯边框动画
	p.pulseTime = 0
	p:SetScript("OnUpdate", function(self, elapsed)
		self.pulseTime = self.pulseTime + elapsed
		local alpha = 0.52 + 0.48 * math.abs(math.sin(self.pulseTime * 3.2))
		local cr, cg, cb = self.glowR or 1.0, self.glowG or 0.65, self.glowB or 0.15
		self:SetRoundedBorderColor(cr, cg, cb, alpha)
	end)

	p:Hide()
	return p
end

UpdateAlertPopup = function()
	local p = TransmuteCDAlertPopup
	if not p or not p:IsShown() then return end

	local primary = activeAlerts[1]
	if not primary then
		p:Hide()
		return
	end

	local meta = CD_META[primary.cdType]
	local remaining
	if primary.mockExpire then
		remaining = primary.mockExpire - time()
	else
		local charData = TransmuteCDDB and TransmuteCDDB[primary.charKey]
		remaining = charData and GetRemaining(primary.cdType, charData) or 0
	end

	local isReady = (remaining <= 0)
	local isCurrent = IsSameChar(primary.charKey, GetCharKey())

	p.icon:SetTexture(GetCDIcon(primary.cdType))

	if isReady then
		p.glowR, p.glowG, p.glowB = 0.20, 0.90, 0.48
		p.iconFrame:SetRoundedBorderColor(0.25, 0.92, 0.50, 0.95)
		SetVerticalGradient(p.topSheen, 0.08, 0.24, 0.15, 0.55, 0.07, 0.08, 0.12, 0.0)
		p.badge:SetText(L("|cff34eb7a◆ 冷却已就绪|r") .. (primary.isTest and L("  |cff888888(测试预览)|r") or ""))
		p.countdown:SetText(L("|cff34eb7a已就绪，可以立即使用！|r"))
	else
		p.glowR, p.glowG, p.glowB = 1.0, 0.58, 0.14
		p.iconFrame:SetRoundedBorderColor(1.0, 0.65, 0.18, 0.95)
		SetVerticalGradient(p.topSheen, 0.25, 0.16, 0.06, 0.55, 0.07, 0.08, 0.12, 0.0)
		p.badge:SetText(L("|cffffaa2b▲ 冷却即将就绪（2分钟预警）|r") .. (primary.isTest and L("  |cff888888(测试预览)|r") or ""))
		p.countdown:SetText(string.format(L("距离就绪仅剩：|cffffd154%s|r"), FormatRemaining(remaining)))
	end

	local cleanWho = CharDisplayName(primary.charKey)
	local whoText = isCurrent and "" or ("|cff66d9ff[" .. cleanWho .. "]|r ")
	p.itemTitle:SetText(whoText .. "|cffffffff" .. meta.label .. "|r")

	if #activeAlerts > 1 then
		local others = {}
		for i = 2, math.min(#activeAlerts, 4) do
			local a = activeAlerts[i]
			local m = CD_META[a.cdType]
			local cleanA = CharDisplayName(a.charKey)
			local prefix = IsSameChar(a.charKey, GetCharKey()) and "" or (cleanA .. "·")
			table.insert(others, prefix .. m.short)
		end
		p.extraInfo:SetText(L("另有 ") .. (#activeAlerts - 1) .. L(" 项待处理：") .. table.concat(others, L("、")))
	else
		p.extraInfo:SetText(isCurrent and L("左键拖动弹窗 · 右键快速关闭") or (L("所属角色：") .. cleanWho))
	end
end

ShowAlertPopup = function(charKey, cdType, mode, mockSeconds)
	local p = CreateAlertPopup()
	local key = charKey .. "|" .. cdType
	local found = nil
	for _, entry in ipairs(activeAlerts) do
		if entry.key == key then
			found = entry
			break
		end
	end
	if found then
		found.mode = mode
		if mockSeconds then
			found.mockExpire = time() + mockSeconds
			found.isTest = true
		end
	else
		table.insert(activeAlerts, 1, {
			key        = key,
			charKey    = charKey,
			cdType     = cdType,
			mode       = mode,
			mockExpire = mockSeconds and (time() + mockSeconds) or nil,
			isTest     = mockSeconds ~= nil,
		})
	end
	p:Show()
	UpdateAlertPopup()
end

DismissAlertFor = function(charKey, cdType)
	local key = charKey .. "|" .. cdType
	for i = #activeAlerts, 1, -1 do
		if activeAlerts[i].key == key then
			table.remove(activeAlerts, i)
		end
	end
	if TransmuteCDAlertPopup and TransmuteCDAlertPopup:IsShown() then
		if #activeAlerts == 0 then
			TransmuteCDAlertPopup:Hide()
		else
			UpdateAlertPopup()
		end
	end
end

-- ===================== 提醒检测逻辑 =====================
local function CheckReminders()
	for charKey, data in pairs(TransmuteCDDB or {}) do
		if IsCharEntry(charKey, data) then
			for _, cdType in ipairs(CD_ORDER) do
				local startTime = data[cdType]
				if startTime then
					local meta = CD_META[cdType]
					local remaining = (startTime + CD[cdType]) - time()
					local isCurrent = IsSameChar(charKey, GetCharKey())
					local warnKey = charKey .. "|" .. cdType
					local who = isCurrent and "" or ("[" .. CharDisplayName(charKey) .. "] ")

					if remaining <= 0 and not warnedReady[warnKey] then
						-- CD 已完全就绪
						warnedReady[warnKey] = true
						warnedPre[warnKey] = true
						local msg = string.format(L("%s%s 冷却已就绪，可以点了！"), who, meta.label)
						ShowCenterMessage(msg, 0.25, 0.95, 0.50)
						PlayAlertSound("ready")
						ShowAlertPopup(charKey, cdType, "ready")
						print(string.format(L("|cff34eb7a[转化CD]|r %s%s 冷却已就绪！"), who, meta.label))
					elseif remaining <= WARN_BUFFER and remaining > 0 and not warnedPre[warnKey] then
						-- 冷却结束前 2 分钟：弹窗 + 声音报警
						warnedPre[warnKey] = true
						local msg = string.format(L("%s%s 将在 %s 后就绪！"), who, meta.label, FormatRemaining(remaining))
						ShowCenterMessage(msg, 1.0, 0.72, 0.16)
						PlayAlertSound("warning")
						ShowAlertPopup(charKey, cdType, "pre")
						print(string.format(L("|cffffaa2b[转化CD-预警]|r %s%s 将在 %s 后就绪！"),
							who, meta.label, FormatRemaining(remaining)))
					end
				end
			end
		end
	end
end

-- ===================== 猎人弹药报警（少于 1000 发） =====================
local AMMO_WARN_BELOW = 1000 -- 猎人弹药低于该数量即报警
local ammoWarned = false
local ammoCheckedAt = 0

local function CheckAmmoAlert()
	if not (ns.PrepAdvisor and ns.PrepAdvisor.CountAmmo) then return end
	local now = time()
	if now - ammoCheckedAt < 5 then return end -- 背包频繁变动时最多 5 秒扫一次
	ammoCheckedAt = now
	local ok, cnt = pcall(ns.PrepAdvisor.CountAmmo)
	if not ok or type(cnt) ~= "number" then return end
	if cnt >= AMMO_WARN_BELOW then
		ammoWarned = false -- 补满后重新武装，下次再低于阈值会再提醒
		return
	end
	if ammoWarned then return end
	ammoWarned = true
	ShowCenterMessage(string.format(L("弹药不足 %d 发，记得补！"), AMMO_WARN_BELOW), 1.0, 0.72, 0.22)
	PlayAlertSound("warning")
	print(string.format(L("|cffffaa2b[出门备品]|r 弹药仅剩 %d 发（低于 %d 发），打本前记得补！"), cnt, AMMO_WARN_BELOW))
end

-- ===================== 战斗中缺失增益报警（光环 / 怒吼 / 毒药等） =====================
-- 只做一件事：战斗中发现自己该保持的关键增益没了就报警；有增益或不在战斗时一律安静。
-- 法术 ID 以本服客户端（Forever 1.60.1）职业数据为准，涵盖各等级段与团队版。
local BUFF_ALERT_REPEAT = 15 -- 同一增益持续缺失时，每隔多少秒再次提醒

-- 圣骑士按天赋要求对应光环：防护→虔诚、神圣(奶)→专注、惩戒→惩戒；未分配天赋时三者任一即可
local PALADIN_AURA_SETS = {
	prot = { label = L("虔诚光环"), ids = { 465, 10290, 643, 10291, 1032, 10292, 10293 } },
	holy = { label = L("专注光环"), ids = { 19746 } },
	ret  = { label = L("惩戒光环"), ids = { 7294, 10298, 10299, 10300, 10301 } },
}
for _, set in pairs(PALADIN_AURA_SETS) do
	set._idSet = {}
	for _, id in ipairs(set.ids) do set._idSet[id] = true end
end
local PALADIN_ANY_AURA = { label = L("光环（虔诚/专注/惩戒任一）"), ids = {}, _idSet = {} }
for _, role in ipairs({ "prot", "holy", "ret" }) do
	local set = PALADIN_AURA_SETS[role]
	for _, id in ipairs(set.ids) do
		PALADIN_ANY_AURA.ids[#PALADIN_ANY_AURA.ids + 1] = id
		PALADIN_ANY_AURA._idSet[id] = true
	end
end

local COMBAT_BUFF_RULES = {
	-- 猎人：雄鹰守护（10 级学会）
	{ key = "hunter_aspect", order = 1, class = "HUNTER", label = L("雄鹰守护"), minLevel = 10, requireKnown = true,
	  ids = { 13165, 14318, 14319, 14320, 14321, 14322, 25296 } },
	{ key = "hunter_trueshot", order = 2, class = "HUNTER", label = L("强击光环"),
	  ids = { 1299346, 1299348, 19506, 20905, 20906 }, requireKnown = true },
	{ key = "rogue_poison", order = 3, class = "ROGUE", label = L("毒药"), minLevel = 20, custom = "poison", ids = {} },
	{ key = "warrior_bshout", order = 4, class = "WARRIOR", label = L("战斗怒吼"), minLevel = 1,
	  ids = { 6673, 5242, 6192, 11549, 11550, 11551, 25289, 9128, 24438, 25101, 26043, 26099, 27578 } },
	-- 圣骑士：光环按当前天赋（见 PALADIN_AURA_SETS），祝福为自加的任何祝福
	{ key = "paladin_aura", order = 5, class = "PALADIN", label = L("光环（按天赋）"), minLevel = 1,
	  custom = "paladin_aura", ids = {} },
	{ key = "paladin_blessing", order = 6, class = "PALADIN", label = L("祝福"), minLevel = 4, requireKnown = true,
	  multi = true, -- 身上可同时挂多种祝福；战斗日志里删掉一种不能断定全没了
	  ids = { 19740, 19834, 19835, 19836, 19837, 19838, 25291, 25782, 25916,
	          19742, 19850, 19852, 19853, 19854, 25290, 25894, 25918,
	          20217, 1213408, 25898,
	          19977, 19978, 19979, 25890,
	          1038, 25895, 20911, 25899 } },
	{ key = "priest_fortitude", order = 7, class = "PRIEST", label = L("真言术：韧"), minLevel = 1,
	  ids = { 1243, 1244, 1245, 2791, 10937, 10938, 10939, 10940, 13864, 23947, 23948,
	          21562, 21564, 450086 } },
	{ key = "priest_innerfire", order = 8, class = "PRIEST", label = L("心灵之火"), minLevel = 12,
	  ids = { 588, 7128, 602, 1006, 10951, 10952 } },
	{ key = "mage_armor", order = 9, class = "MAGE", label = L("冰甲/法师护甲"), minLevel = 1,
	  ids = { 168, 7300, 7301, 7302, 7320, 10219, 10220, 6117, 22782, 22783 } },
	{ key = "mage_ai", order = 10, class = "MAGE", label = L("奥术智慧"), minLevel = 1,
	  ids = { 1459, 1460, 1461, 10156, 10157, 13326, 16876, 364161, 23028 } },
	{ key = "warlock_armor", order = 11, class = "WARLOCK", label = L("魔甲术"), minLevel = 1,
	  ids = { 687, 696, 706, 1086, 11733, 11734, 11735 } },
	{ key = "shaman_shield", order = 12, class = "SHAMAN", label = L("闪电之盾/水之护盾"), minLevel = 8,
	  ids = { 324, 325, 905, 945, 8134, 10431, 10432, 408510 } },
	{ key = "druid_motw", order = 13, class = "DRUID", label = L("野性印记"), minLevel = 1,
	  ids = { 1126, 5232, 5234, 6756, 8907, 9884, 9885, 21849, 21850, 5286, 5287, 8908,
	          16878, 24752, 364163, 1291335, 1310503 } },
}
for _, rule in ipairs(COMBAT_BUFF_RULES) do
	rule._idSet = {}
	for _, id in ipairs(rule.ids or {}) do rule._idSet[id] = true end
end

-- 法术 ID → 规则列表（供战斗日志事件精确更新「影子状态」；毒药是武器附魔，不走光环事件）
local BUFF_RULE_IDS = {}
do
	local function MapId(id, rule)
		local list = BUFF_RULE_IDS[id]
		if not list then list = {}; BUFF_RULE_IDS[id] = list end
		list[#list + 1] = rule
	end
	for _, rule in ipairs(COMBAT_BUFF_RULES) do
		if rule.custom == "paladin_aura" then
			for _, id in ipairs(PALADIN_ANY_AURA.ids) do MapId(id, rule) end
		elseif rule.custom == nil then
			for _, id in ipairs(rule.ids or {}) do MapId(id, rule) end
		end
	end
end

local function GetSpellNameSafe(spellID)
	if not spellID then return nil end
	if C_Spell and type(C_Spell.GetSpellName) == "function" then
		local ok, n = pcall(C_Spell.GetSpellName, spellID)
		if ok and not IsSecretValue(n) and type(n) == "string" and n ~= "" then return n end
	end
	if C_Spell and type(C_Spell.GetSpellInfo) == "function" then
		local ok, info = pcall(C_Spell.GetSpellInfo, spellID)
		if ok and type(info) == "table" and not IsSecretValue(info) then
			local n = info.name
			if not IsSecretValue(n) and type(n) == "string" and n ~= "" then return n end
		end
	end
	if type(GetSpellInfo) == "function" then
		local ok, n = pcall(GetSpellInfo, spellID)
		if ok and not IsSecretValue(n) and type(n) == "string" and n ~= "" then return n end
	end
	return nil
end

local function GetRuleAuraNames(set)
	if set._auraNames and next(set._auraNames) ~= nil then return set._auraNames end
	local names = set._auraNames or {}
	for _, id in ipairs(set.ids or {}) do
		local n = GetSpellNameSafe(id)
		if n then names[n] = true end
	end
	set._auraNames = names
	return names
end

-- 该组法术的本地化名称列表（同名各等级只查一次，按名称查找可覆盖所有等级与重映射变体）
local function GetAuraNameList(set)
	if set._nameList and #set._nameList > 0 then return set._nameList end
	local list, seen = {}, {}
	for _, id in ipairs(set.ids or {}) do
		local n = GetSpellNameSafe(id)
		if n and not seen[n] then
			seen[n] = true
			list[#list + 1] = n
		end
	end
	if #list > 0 then set._nameList = list end
	return list
end

local IsPlayerInCombatSafe

-- 光环数据此刻是否被客户端隐藏（战斗中 / 受限内容里会启用机密值机制：
-- 查不到很可能只是被隐藏，不代表真的没有）
local function IsAuraDataRestricted()
	local S = C_Secrets
	if type(S) == "table" and type(S.ShouldAurasBeSecret) == "function" then
		local ok, v = pcall(S.ShouldAurasBeSecret)
		if ok then
			if IsSecretValue(v) then return true end
			return v == true
		end
	end
	if type(C_UnitAuras) == "table" and type(C_UnitAuras.GetAuraDataByIndex) == "function" then
		local ok = pcall(C_UnitAuras.GetAuraDataByIndex, "player", 1, "HELPFUL")
		if not ok then return true end
	end
	return false
end

-- 「三路都查不到」能不能判定为缺失：
-- 战斗中客户端会隐藏光环（查不到 ≠ 没有），一律不直接判缺失；受限但非战斗时，
-- 仅当该组每个法术此刻都明确非机密（ShouldSpellAuraBeSecret == false）空结果才可信
local function CanTrustAuraMiss(set)
	if IsPlayerInCombatSafe then
		local ok, inCombat = pcall(IsPlayerInCombatSafe)
		if ok and inCombat then return false end
	end
	if not IsAuraDataRestricted() then return true end
	local S = C_Secrets
	if type(S) == "table" and type(S.ShouldSpellAuraBeSecret) == "function" then
		local ids = set.ids or {}
		if #ids == 0 then return false end
		for i = 1, #ids do
			local ok, secret = pcall(S.ShouldSpellAuraBeSecret, ids[i])
			if not ok or IsSecretValue(secret) or secret ~= false then return false end
		end
		return true
	end
	return false
end

-- 按本地化法术名查询：true 有 / false 明确没有 / nil 查询失败或读不到
local function ProbeAuraByNames(set)
	if not (C_UnitAuras and type(C_UnitAuras.GetAuraDataBySpellName) == "function") then return nil end
	local names = GetAuraNameList(set)
	if #names == 0 then return nil end
	local failed = false
	for i = 1, #names do
		local ok, aura = pcall(C_UnitAuras.GetAuraDataBySpellName, "player", names[i], "HELPFUL")
		if not ok or IsSecretValue(aura) then
			failed = true
		elseif aura then
			return true
		end
	end
	if failed then return nil end
	return false
end

-- 按法术 ID 逐个查询：true 有 / false 明确没有 / nil 查询失败或读不到
local function ProbeAuraByIDs(set)
	if not (C_UnitAuras and type(C_UnitAuras.GetPlayerAuraBySpellID) == "function") then return nil end
	local ids = set.ids or {}
	if #ids == 0 then return nil end
	local failed = false
	for i = 1, #ids do
		local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, ids[i])
		if not ok or IsSecretValue(aura) then
			failed = true
		elseif aura then
			return true
		end
	end
	if failed then return nil end
	return false
end

-- 兜底：逐条扫玩家增益，比对 spellId 与本地化名称：true 找到 / false 扫完没有 / nil 读不到
local function ProbeAuraByIndex(set)
	local idSet = set._idSet
	local getData = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
	local useIndex = type(getData) == "function"
	local useLegacy = (not useIndex) and type(UnitAura) == "function"
	if not (useIndex or useLegacy) then return nil end
	local names
	for i = 1, 255 do
		local name, spellID
		if useIndex then
			local ok, data = pcall(getData, "player", i, "HELPFUL")
			if not ok or IsSecretValue(data) then return nil end
			if not data then break end
			name, spellID = data.name, data.spellId
		else
			local ok, aName, _, _, _, _, _, _, _, _, aSpellID = pcall(UnitAura, "player", i, "HELPFUL")
			if not ok then return nil end
			if not aName then break end
			name, spellID = aName, aSpellID
		end
		if not IsSecretValue(spellID) and spellID and idSet and idSet[spellID] then return true end
		if not IsSecretValue(name) and type(name) == "string" and name ~= "" then
			names = names or GetRuleAuraNames(set)
			if names[name] then return true end
		end
	end
	return false
end

-- 玩家身上是否有该组（规则或圣骑士光环组）任一法术的增益：
-- true 有 / false 确认没有 / nil 读不到或空结果不可信（按未知处理，绝不误报）
local function HasAnyPlayerAura(set)
	if not set then return nil end
	local byName = ProbeAuraByNames(set)
	if byName == true then return true end
	local byID = ProbeAuraByIDs(set)
	if byID == true then return true end
	local byIndex = ProbeAuraByIndex(set)
	if byIndex == true then return true end
	-- 任一路读到有都算有；三路都没有结果（都读不到）→ 未知
	if byName == false or byID == false or byIndex == false then
		-- 查到空：战斗中/受限时可能只是被客户端隐藏了，必须确认此刻空结果可信才算缺失
		if CanTrustAuraMiss(set) then return false end
	end
	return nil
end

local spellbookKnownSet = {}
local function IsRuleKnownByPlayer(rule)
	for _, id in ipairs(rule.ids or {}) do
		if IsSpellLearned(id) or spellbookKnownSet[id] then return true end
	end
	return false
end

-- 战斗外缓存「该规则是否已学会」与法术名，战斗内只读缓存，避免战斗 API 受限导致误判为未学/未知
local combatBuffKnownCache = {}

-- 扫描法术书里已会的法术 ID（老接口 IsSpellKnown 对天赋给的光环可能查不到时兜底）
local function RefreshSpellbookKnownSet()
	wipe(spellbookKnownSet)
	local book = C_SpellBook
	if type(book) ~= "table" or type(book.GetSpellBookItemType) ~= "function"
		or type(book.GetNumSpellBookSkillLines) ~= "function"
		or type(book.GetSpellBookSkillLineInfo) ~= "function" then
		return
	end
	local bank = (Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player) or 0
	local okLines, numLines = pcall(book.GetNumSpellBookSkillLines)
	if not okLines or type(numLines) ~= "number" then return end
	for line = 1, numLines do
		local okLine, info = pcall(book.GetSpellBookSkillLineInfo, line)
		if okLine and type(info) == "table" then
			local offset = info.itemIndexOffset or 0
			local count = info.numSpellBookItems or 0
			for slot = offset + 1, offset + count do
				local okItem, kind, actionID, sid = pcall(book.GetSpellBookItemType, slot, bank)
				if okItem and not IsSecretValue(kind) then
					if not IsSecretValue(sid) and type(sid) == "number" then spellbookKnownSet[sid] = true end
					if not IsSecretValue(actionID) and type(actionID) == "number" then spellbookKnownSet[actionID] = true end
				end
			end
		end
	end
end

local function RefreshCombatBuffCaches()
	if IsPlayerInCombatSafe and IsPlayerInCombatSafe() then return end
	pcall(RefreshSpellbookKnownSet)
	for _, rule in ipairs(COMBAT_BUFF_RULES) do
		if rule.requireKnown then
			combatBuffKnownCache[rule.key] = IsRuleKnownByPlayer(rule)
		end
		if rule.custom == "paladin_aura" then
			GetAuraNameList(PALADIN_ANY_AURA)
		elseif rule.custom ~= "poison" then
			GetAuraNameList(rule)
		end
	end
	for _, role in ipairs({ "prot", "holy", "ret" }) do
		GetAuraNameList(PALADIN_AURA_SETS[role])
	end
end

local function IsRuleKnownEffective(rule)
	if not rule.requireKnown then return true end
	if IsRuleKnownByPlayer(rule) then return true end
	return combatBuffKnownCache[rule.key] == true
end

local function PaladinRoleFromTab(tab, tabName)
	-- 经典三系天赋页顺序：1 神圣 / 2 防护 / 3 惩戒
	if tab == 1 then return "holy" end
	if tab == 2 then return "prot" end
	if tab == 3 then return "ret" end
	if type(tabName) == "string" and tabName ~= "" then
		if tabName:find(L("防护")) or tabName:find("Protection") then return "prot" end
		if tabName:find(L("惩戒")) or tabName:find("Retribution") then return "ret" end
		if tabName:find(L("神圣")) or tabName:find("Holy") then return "holy" end
	end
	return nil
end

-- 圣骑士当前主修天赋（复用 PrepAdvisor 的 Trait 树点数检测）：prot 防护 / holy 神圣 / ret 惩戒；nil=未分配或读不到
local function GetPaladinSpecRole()
	local tab, tabName, pts, source
	local prep = ns.PrepAdvisor
	if prep and type(prep.GetPrimaryTalentTab) == "function" then
		local ok, a, b, c, d = pcall(prep.GetPrimaryTalentTab)
		if ok then tab, tabName, pts, source = a, b, c, d end
	end
	-- 只采信天赋树实际投入点数（trait）或经典天赋页（tab）的结果；
	-- 原生 GetSpecialization 只反映职业级专精、切树不变，不能用来判定主修天赋
	if source == "trait" or source == "tab" then
		return PaladinRoleFromTab(tab, tabName)
	end
	return nil
end

local function GetPaladinAuraSet()
	local role = GetPaladinSpecRole()
	local set = role and PALADIN_AURA_SETS[role] or nil
	-- 对应光环还没学会（例如未到 22 级的神圣骑学不了专注光环）时不做硬性要求，任一光环即可
	if set and IsRuleKnownByPlayer(set) then return set end
	return PALADIN_ANY_AURA
end

local function GetCombatBuffRuleLabel(rule)
	if rule and rule.custom == "paladin_aura" then
		return GetPaladinAuraSet().label
	end
	return rule and rule.label
end

-- 武器附魔 / 毒药（Buff 槽位）检测
local function GetWeaponInfoInstantSubclass(itemID)
	if not itemID or not (C_Item and type(C_Item.GetItemInfoInstant) == "function") then return nil end
	local ok, _, _, _, _, _, _, subClass = pcall(C_Item.GetItemInfoInstant, itemID)
	if ok and not IsSecretValue(subClass) and type(subClass) == "number" then return subClass end
	return nil
end

local function IsWeaponSlotApplicable(slot)
	local cat
	if type(GetWeaponCategory) == "function" then
		local ok, v = pcall(GetWeaponCategory, slot)
		if ok and not IsSecretValue(v) and type(v) == "string" and v ~= "" then cat = v end
	end
	local itemID
	if type(GetInventoryItemID) == "function" then
		local ok, id = pcall(GetInventoryItemID, "player", slot)
		if ok and not IsSecretValue(id) and type(id) == "number" and id > 0 then itemID = id end
	end
	if cat then
		if cat == "RANGED" or cat == "NONE" then return false end
		-- 鱼竿不是战斗武器（物品子类型 20 = Fishing Pole）
		if itemID and GetWeaponInfoInstantSubclass(itemID) == 20 then return false end
		return true
	end
	-- 没有 GetWeaponCategory 的客户端：有装备就视为适用
	if itemID then return true end
	if type(GetInventoryItemLink) == "function" then
		local ok, link = pcall(GetInventoryItemLink, "player", slot)
		if ok and not IsSecretValue(link) and link ~= nil then return true end
	end
	return false
end

-- 返回 true=该手已涂毒 / false=没涂 / nil=读不到（按已涂处理，避免误报）
local function WeaponHasImbue(slot)
	local enumWS, enumEnchant = Enum and Enum.WeaponSlot, Enum and Enum.ItemEnchantType
	if C_Item and type(C_Item.GetWeaponEnchantInfo) == "function" and enumWS and enumEnchant
		and enumEnchant.Imbue and enumWS.MainHand and enumWS.OffHand then
		local ws = (slot == 16) and enumWS.MainHand or enumWS.OffHand
		local ok, list = pcall(C_Item.GetWeaponEnchantInfo, ws)
		if not ok or IsSecretValue(list) then return nil end
		if type(list) == "table" then
			local unknown = false
			for i = 1, #list do
				local e = list[i]
				if type(e) ~= "table" or IsSecretValue(e) then
					unknown = true
				else
					local has, kind, left = e.hasEnchant, e.enchantType, e.timeLeft
					if IsSecretValue(has) or IsSecretValue(kind) or IsSecretValue(left) then
						unknown = true
					elseif has and left and left > 0 and kind == enumEnchant.Imbue then
						return true
					end
				end
			end
			if unknown then return nil end
			return false
		end
		if list ~= nil then return nil end
		-- list == nil：回退旧接口
	end
	-- 旧接口兜底：只能判断有没有临时附魔，分不出毒药和磨刀石（有就先算有）
	if type(GetWeaponEnchantInfo) == "function" then
		local ok, hasMH, mhLeft, _, _, hasOH, ohLeft = pcall(GetWeaponEnchantInfo)
		if not ok then return nil end
		local has, left
		if slot == 16 then has, left = hasMH, mhLeft else has, left = hasOH, ohLeft end
		if IsSecretValue(has) or IsSecretValue(left) then return nil end
		if not has or has == 0 or has == false then return false end
		if left == nil then return true end
		return (left > 0) and true or false
	end
	return nil
end

-- 战斗中客户端会隐藏光环数据（查不到 ≠ 没有，见 CanTrustAuraMiss），所以维护一份「影子状态」：
-- 战斗外按实时读数刷新；战斗中靠战斗日志的光环事件更新。没有可信实时读数时以影子为准，
-- 这样既不会把「明明有」误报成缺失，补上 / 掉了也都能及时跟上。
local combatBuffShadow = {}    -- rule.key -> true 有 / false 没有 / nil 不知道
local combatBuffShadowIds = {} -- rule.key -> { [spellID] = true } 当前认定的光环法术

-- 规则状态：present 有 / missing 缺 / inapplicable 不适用（没学或等级不够）/ unknown 读不到
local function EvaluateCombatBuffRule(rule, classFile, level)
	if not rule or rule.class ~= classFile then return "inapplicable" end
	if rule.minLevel and level < rule.minLevel then return "inapplicable" end
	if rule.custom == "poison" then
		local applicable, anyMissing, anyPresent = false, false, false
		for _, slot in ipairs({ 16, 17 }) do
			if IsWeaponSlotApplicable(slot) then
				applicable = true
				local state = WeaponHasImbue(slot)
				if state == false then anyMissing = true
				elseif state == true then anyPresent = true end
			end
		end
		if not applicable then return "inapplicable" end
		if anyMissing then return "missing" end
		if anyPresent then return "present" end
		return "unknown"
	end
	local has
	if rule.custom == "paladin_aura" then
		has = HasAnyPlayerAura(GetPaladinAuraSet())
	else
		has = HasAnyPlayerAura(rule)
	end
	if has == true then
		combatBuffShadow[rule.key] = true
		return "present"
	end
	if rule.requireKnown and not IsRuleKnownEffective(rule) then return "inapplicable" end
	if has == false then
		combatBuffShadow[rule.key] = false
		return "missing"
	end
	-- 实时读数不可信（战斗中 / 受限时查不到）：退回影子状态，没有记录就当未知，绝不误报
	local shadow = combatBuffShadow[rule.key]
	if shadow == true then return "present" end
	if shadow == false then return "missing" end
	return "unknown"
end

IsPlayerInCombatSafe = function()
	if type(UnitAffectingCombat) == "function" then
		local ok, v = pcall(UnitAffectingCombat, "player")
		if ok and not IsSecretValue(v) and type(v) == "boolean" then return v end
	end
	if type(InCombatLockdown) == "function" then
		local ok, v = pcall(InCombatLockdown)
		if ok and not IsSecretValue(v) and type(v) == "boolean" then return v end
	end
	return false
end

local function IsPlayerDeadSafe()
	if type(UnitIsDeadOrGhost) == "function" then
		local ok, v = pcall(UnitIsDeadOrGhost, "player")
		if ok and not IsSecretValue(v) then return v == true end
	end
	return false
end

local function GetPlayerClassLevelSafe()
	local classFile, level = nil, 0
	if type(UnitClass) == "function" then
		local ok, _, cls = pcall(UnitClass, "player")
		if ok and not IsSecretValue(cls) and type(cls) == "string" then classFile = cls end
	end
	if type(UnitLevel) == "function" then
		local ok, lv = pcall(UnitLevel, "player")
		if ok and not IsSecretValue(lv) and type(lv) == "number" then level = lv end
	end
	return classFile, level
end

-- 战斗外（实时读数可信）刷新影子状态：顺带记下每条规则当前对应的具体光环 ID，
-- 同时挂多个的规则（如祝福）战斗中靠它判断是否还剩别的
local function RefreshCombatBuffShadowFromLive(classFile, level)
	if not classFile or IsAuraDataRestricted() then return end
	local foundIds = {}
	local getData = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
	if type(getData) == "function" then
		for i = 1, 255 do
			local ok, data = pcall(getData, "player", i, "HELPFUL")
			if not ok or IsSecretValue(data) then return end
			if not data then break end
			local sid = data.spellId
			if not IsSecretValue(sid) and type(sid) == "number" and BUFF_RULE_IDS[sid] then
				local rules = BUFF_RULE_IDS[sid]
				for j = 1, #rules do
					local key = rules[j].key
					local set = foundIds[key]
					if not set then set = {}; foundIds[key] = set end
					set[sid] = true
				end
			end
		end
	end
	for _, rule in ipairs(COMBAT_BUFF_RULES) do
		if rule.custom ~= "poison" and rule.class == classFile then
			local state = EvaluateCombatBuffRule(rule, classFile, level)
			if state == "present" then
				combatBuffShadow[rule.key] = true
				combatBuffShadowIds[rule.key] = foundIds[rule.key] or {}
			elseif state == "missing" then
				combatBuffShadow[rule.key] = false
				combatBuffShadowIds[rule.key] = {}
			else
				combatBuffShadow[rule.key] = nil
				combatBuffShadowIds[rule.key] = {}
			end
		end
	end
end

-- 战斗日志事件更新影子状态：战斗中客户端会隐藏光环查询，但光环获得/消失的事件仍可读
local playerGUIDCache
local function GetPlayerGUIDCached()
	if playerGUIDCache == nil and type(UnitGUID) == "function" then
		local ok, g = pcall(UnitGUID, "player")
		if ok and not IsSecretValue(g) and type(g) == "string" then playerGUIDCache = g end
	end
	return playerGUIDCache
end

local function HandleCombatBuffAuraEvent(apply, spellID)
	if type(spellID) ~= "number" then return end
	local rules = BUFF_RULE_IDS[spellID]
	if not rules then return end
	for i = 1, #rules do
		local rule = rules[i]
		local effect = apply
		if rule.custom == "paladin_aura" then
			-- 圣骑士只认当前天赋要求的那组光环：补了别的光环不算满足，掉了别的也不影响
			local set = GetPaladinAuraSet()
			if not (set and set._idSet and set._idSet[spellID]) then effect = nil end
		end
		if effect == true then
			local ids = combatBuffShadowIds[rule.key]
			if not ids then ids = {}; combatBuffShadowIds[rule.key] = ids end
			ids[spellID] = true
			combatBuffShadow[rule.key] = true
		elseif effect == false then
			local ids = combatBuffShadowIds[rule.key]
			if not ids then ids = {}; combatBuffShadowIds[rule.key] = ids end
			local had = ids[spellID] ~= nil
			ids[spellID] = nil
			if next(ids) ~= nil then
				combatBuffShadow[rule.key] = true
			elseif rule.multi and not had and combatBuffShadow[rule.key] == true then
				-- 可同时挂多个的规则：战斗外只记了「有」没记具体哪几个，删掉一个不能断定全掉了
				combatBuffShadow[rule.key] = nil
			else
				combatBuffShadow[rule.key] = false
			end
		end
	end
end

local function OnCombatBuffCombatLog()
	if type(CombatLogGetCurrentEventInfo) ~= "function" then return end
	local ok, _, subevent, _, _, _, _, _, destGUID, _, _, _, spellID, _, _, auraType = pcall(CombatLogGetCurrentEventInfo)
	if not ok then return end
	if IsSecretValue(subevent) or type(subevent) ~= "string" then return end
	local apply
	if subevent == "SPELL_AURA_APPLIED" or subevent == "SPELL_AURA_REFRESH" or subevent == "SPELL_AURA_APPLIED_DOSE" then
		apply = true
	elseif subevent == "SPELL_AURA_REMOVED" then
		apply = false
	else
		return
	end
	if IsSecretValue(spellID) or type(spellID) ~= "number" then return end
	if not IsSecretValue(auraType) and auraType == "DEBUFF" then return end
	-- 只关心落在玩家自己身上的光环
	local pg = GetPlayerGUIDCached()
	if not pg or IsSecretValue(destGUID) or destGUID ~= pg then return end
	HandleCombatBuffAuraEvent(apply, spellID)
end

local combatBuffLastAlert = {} -- rule.key -> 上次报警 GetTime
local combatBuffReported = {}  -- rule.key -> 本次缺失已在聊天栏打印

local function ResetCombatBuffAlerts()
	wipe(combatBuffLastAlert)
	wipe(combatBuffReported)
end

local function CheckCombatBuffAlerts()
	local enabled = GetSettings().buffAlertEnabled ~= false
	local inCombat = IsPlayerInCombatSafe()
	local dead = IsPlayerDeadSafe()
	if not inCombat then
		-- 脱战：清掉报警印记，并用战斗外的准确读数刷新影子状态（供下次进战斗与诊断用）
		if next(combatBuffLastAlert) or next(combatBuffReported) then ResetCombatBuffAlerts() end
		if not dead then
			local classFile, level = GetPlayerClassLevelSafe()
			if classFile then pcall(RefreshCombatBuffShadowFromLive, classFile, level) end
		end
		return
	end
	if not enabled then
		if next(combatBuffLastAlert) or next(combatBuffReported) then ResetCombatBuffAlerts() end
		return
	end
	if dead then
		-- 死亡会清掉所有光环类增益：清空报警，影子记为没有，复活后仍在战斗中就能提醒补上
		if next(combatBuffLastAlert) or next(combatBuffReported) then ResetCombatBuffAlerts() end
		for _, rule in ipairs(COMBAT_BUFF_RULES) do
			if rule.custom ~= "poison" then
				combatBuffShadow[rule.key] = false
				combatBuffShadowIds[rule.key] = {}
			end
		end
		return
	end

	local classFile, level = GetPlayerClassLevelSafe()
	if not classFile then return end

	local now = GetTime()
	local allMissing, fresh, due = {}, {}, false
	local nextLast = {}
	for _, rule in ipairs(COMBAT_BUFF_RULES) do
		local state = EvaluateCombatBuffRule(rule, classFile, level)
		if state == "missing" then
			local label = GetCombatBuffRuleLabel(rule)
			allMissing[#allMissing + 1] = label
			if not combatBuffReported[rule.key] then
				combatBuffReported[rule.key] = true
				fresh[#fresh + 1] = label
			end
			local last = combatBuffLastAlert[rule.key]
			if not last or (now - last) >= BUFF_ALERT_REPEAT then
				nextLast[rule.key] = now
				due = true
			else
				nextLast[rule.key] = last
			end
		else
			combatBuffReported[rule.key] = nil
		end
	end
	combatBuffLastAlert = nextLast

	if due and #allMissing > 0 then
		local text = table.concat(allMissing, L("、"))
		ShowCenterMessage(string.format(L("战斗中缺少：%s！"), text), 1.0, 0.32, 0.24)
		PlayAlertSound("warning")
	end
	if #fresh > 0 then
		print(string.format(L("|cffff5555[战斗增益]|r 缺少：%s，战斗中记得补上！"), table.concat(fresh, L("、"))))
	end
end

local function FormatProbeResult(v)
	if v == true then return L("有") end
	if v == false then return L("无") end
	return L("未知")
end

local function ReportCombatBuffStatus(runTest, debug)
	local classFile, level = nil, 0
	if type(UnitClass) == "function" then
		local ok, _, cls = pcall(UnitClass, "player")
		if ok and not IsSecretValue(cls) and type(cls) == "string" then classFile = cls end
	end
	if type(UnitLevel) == "function" then
		local ok, lv = pcall(UnitLevel, "player")
		if ok and not IsSecretValue(lv) and type(lv) == "number" then level = lv end
	end
	local enabled = GetSettings().buffAlertEnabled == true
	print(string.format(L("|cffffd154[转化CD]|r 战斗增益检查（仅战斗中报警，当前开关：%s）："), enabled and L("开启") or L("关闭")))
	if debug then
		print(string.format(L("  职业=%s 等级=%d 战斗中=%s 死亡=%s 该版本=%s"),
			tostring(classFile), tonumber(level) or 0,
			IsPlayerInCombatSafe() and L("是") or L("否"),
			IsPlayerDeadSafe() and L("是") or L("否"),
			ADDON_VERSION))
		print(string.format(L("    [debug] 光环受限=%s 机密接口=%s"),
			IsAuraDataRestricted() and L("是") or L("否"),
			(type(C_Secrets) == "table" and type(C_Secrets.ShouldSpellAuraBeSecret) == "function") and L("有") or L("无")))
	end
	local applicable = 0
	for _, rule in ipairs(COMBAT_BUFF_RULES) do
		local state = EvaluateCombatBuffRule(rule, classFile, level)
		if state ~= "inapplicable" or (debug and rule.class == classFile) then
			if state ~= "inapplicable" then applicable = applicable + 1 end
			local status
			if state == "present" then
				status = L("已拥有")
			elseif state == "missing" then
				status = L("缺失（战斗中会报警）")
			elseif state == "inapplicable" then
				status = L("不适用（未学会或等级不够）")
			else
				status = L("状态未知（不报警）")
			end
			local extra = ""
			if rule.requireKnown then
				local knownNow = IsRuleKnownByPlayer(rule)
				local knownEff = IsRuleKnownEffective(rule)
				extra = string.format(L("（已学=%s，缓存=%s）"),
					knownNow and L("是") or L("否"),
					combatBuffKnownCache[rule.key] == nil and L("无") or (combatBuffKnownCache[rule.key] and L("是") or L("否")))
			end
			print(string.format("  %s：%s%s", GetCombatBuffRuleLabel(rule), status, extra))
			if debug and rule.class == classFile then
				if rule.custom == "poison" then
					print(string.format("    [debug] 主手=%s 副手=%s",
						FormatProbeResult(WeaponHasImbue(16)), FormatProbeResult(WeaponHasImbue(17))))
				else
					local set = rule.custom == "paladin_aura" and GetPaladinAuraSet() or rule
					local names = GetAuraNameList(set)
					local ids = set.ids or {}
					print(string.format(L("    [debug] 名称[%d]=%s | 按名查=%s 按ID查=%s 扫描=%s | 空结果可信=%s 影子=%s"),
						#names, #names > 0 and table.concat(names, ",") or L("空"),
						FormatProbeResult(ProbeAuraByNames(set)),
						FormatProbeResult(ProbeAuraByIDs(set)),
						FormatProbeResult(ProbeAuraByIndex(set)),
						CanTrustAuraMiss(set) and L("是") or L("否"),
						combatBuffShadow[rule.key] == nil and L("无") or (combatBuffShadow[rule.key] and L("有") or L("否"))))
					if #ids > 0 then
						local shown = {}
						for i = 1, math.min(#ids, 8) do shown[#shown + 1] = tostring(ids[i]) end
						print(string.format("    [debug] ID(%d)=%s%s", #ids, table.concat(shown, ","), #ids > 8 and "..." or ""))
					end
				end
			end
		end
	end
	if applicable == 0 then
		print(L("  当前职业没有需要检查的增益。"))
	end
	if runTest then
		ShowCenterMessage(L("战斗中缺少：战斗怒吼、强击光环！（测试）"), 1.0, 0.32, 0.24)
		PlayAlertSound("warning")
		print(L("|cffffd154[转化CD]|r 已触发缺失增益报警测试。"))
	end
end

-- ===================== UI：精美暗金主面板 =====================
local FRAME_WIDTH = 412
local HEADER_HEIGHT = 50
local CARD_HEIGHT = 58
local CARD_GAP = 8
local FOOTER_HEIGHT = 36

local SOUND_BTN_ON = {
	bg    = { 0.08, 0.30, 0.38, 0.94 },
	hover = { 0.13, 0.42, 0.52, 1.00 },
	bd    = { 0.34, 0.80, 0.96, 0.85 },
	txt   = { 0.82, 0.96, 1.00 },
}
local SOUND_BTN_OFF = {
	bg    = { 0.18, 0.19, 0.24, 0.88 },
	hover = { 0.26, 0.27, 0.34, 0.98 },
	bd    = { 0.48, 0.50, 0.58, 0.72 },
	txt   = { 0.62, 0.65, 0.72 },
}
local BUFF_BTN_ON = {
	bg    = { 0.66, 0.44, 0.06, 0.98 },
	hover = { 0.80, 0.56, 0.10, 1.00 },
	bd    = { 1.00, 0.86, 0.40, 1.00 },
	txt   = { 1.00, 0.98, 0.90 },
}
local BUFF_BTN_OFF = {
	bg    = { 0.19, 0.24, 0.34, 0.96 },
	hover = { 0.27, 0.34, 0.48, 1.00 },
	bd    = { 0.52, 0.66, 0.88, 0.92 },
	txt   = { 0.86, 0.92, 1.00 },
}

local function CreateCDCard(parent, cdType)
	local meta = CD_META[cdType]
	local card = CreateRoundedFrame("Button", nil, parent)
	card:SetHeight(CARD_HEIGHT)

	-- 小圆角卡片底板与边框
	ApplyRoundedStyle(card, 10, 2, 0.11, 0.12, 0.17, 0.94, 0.32, 0.35, 0.44, 0.75)

	-- 左侧圆润内缩彩色状态条（不顶破圆角）
	card.accentBar = card:CreateTexture(nil, "ARTWORK")
	card.accentBar:SetPoint("TOPLEFT", card, "TOPLEFT", 4, -7)
	card.accentBar:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 4, 7)
	card.accentBar:SetWidth(3)
	card.accentBar:SetColorTexture(meta.accent[1], meta.accent[2], meta.accent[3], 0.92)

	-- 小圆角图标框
	card.iconBox = CreateRoundedFrame("Frame", nil, card)
	card.iconBox:SetSize(38, 38)
	card.iconBox:SetPoint("LEFT", card, "LEFT", 13, 0)
	ApplyRoundedStyle(card.iconBox, 8, 2, 0.04, 0.04, 0.06, 0.95, 0.55, 0.48, 0.28, 0.85)

	card.icon = card.iconBox:CreateTexture(nil, "ARTWORK")
	card.icon:SetPoint("TOPLEFT", card.iconBox, "TOPLEFT", 2, -2)
	card.icon:SetPoint("BOTTOMRIGHT", card.iconBox, "BOTTOMRIGHT", -2, 2)
	card.icon:SetTexture(GetCDIcon(cdType))
	card.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

	-- 名称
	card.nameText = card:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	card.nameText:SetPoint("TOPLEFT", card.iconBox, "TOPRIGHT", 10, -1)
	SetFontSize(card.nameText, 13, "")
	card.nameText:SetText(meta.label)
	card.nameText:SetTextColor(0.98, 0.95, 0.88)

	-- 时长小标签
	card.tagText = card:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	card.tagText:SetPoint("LEFT", card.nameText, "RIGHT", 6, 0)
	SetFontSize(card.tagText, 10.5, "")
	card.tagText:SetText(meta.tag)
	card.tagText:SetTextColor(0.56, 0.60, 0.68)

	-- 右侧主状态 / 剩余时间
	card.timeText = card:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	card.timeText:SetPoint("TOPRIGHT", card, "TOPRIGHT", -12, -10)
	SetFontSize(card.timeText, 12.5, "")
	card.timeText:SetJustifyH("RIGHT")

	-- 第二行：就绪时间点 / 描述
	card.subText = card:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	card.subText:SetPoint("TOPLEFT", card.nameText, "BOTTOMLEFT", 0, -4)
	card.subText:SetPoint("RIGHT", card, "RIGHT", -12, 0)
	SetFontSize(card.subText, 11, "")
	card.subText:SetJustifyH("LEFT")
	card.subText:SetTextColor(0.62, 0.66, 0.74)

	-- 底部精致进度条
	card.barBg = card:CreateTexture(nil, "ARTWORK")
	card.barBg:SetPoint("BOTTOMLEFT", card.iconBox, "BOTTOMRIGHT", 10, 0)
	card.barBg:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -12, 10)
	card.barBg:SetHeight(4)
	card.barBg:SetColorTexture(0.04, 0.05, 0.08, 0.95)

	card.bar = CreateFrame("StatusBar", nil, card)
	card.bar:SetAllPoints(card.barBg)
	card.bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
	card.bar:SetMinMaxValues(0, 1)
	card.bar:SetValue(0)
	card.bar:SetStatusBarColor(meta.accent[1], meta.accent[2], meta.accent[3], 0.95)

	-- 悬停高亮与详细 Tooltip
	card:SetScript("OnEnter", function(self)
		self:SetRoundedBgColor(0.16, 0.18, 0.25, 0.98)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine(meta.label, 1, 0.84, 0.28)
		GameTooltip:AddLine(meta.desc, 0.72, 0.76, 0.84)
		GameTooltip:AddLine(" ")
		local db = GetDB()
		local startTime = db[cdType]
		if startTime then
			local rem = (startTime + CD[cdType]) - time()
			GameTooltip:AddDoubleLine(L("上次使用："), date("%m/%d %H:%M:%S", startTime), 0.75, 0.75, 0.75, 1, 1, 1)
			GameTooltip:AddDoubleLine(L("就绪时间："), FormatReadyTime(startTime + CD[cdType]), 0.75, 0.75, 0.75, 0.35, 0.95, 0.55)
			GameTooltip:AddDoubleLine(L("当前状态："), rem <= 0 and L("已就绪") or (L("剩余 ") .. FormatRemaining(rem)),
				0.75, 0.75, 0.75, rem <= 0 and 0.2 or 1, rem <= 0 and 0.95 or 0.85, rem <= 0 and 0.45 or 0.3)
		else
			GameTooltip:AddLine(L("当前角色尚无冷却记录"), 0.65, 0.65, 0.65)
		end
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine(L("Shift + 左键：手动立即记录一次CD"), 0.55, 0.80, 1.0)
		GameTooltip:Show()
	end)
	card:SetScript("OnLeave", function(self)
		self:SetRoundedBgColor(0.11, 0.12, 0.17, 0.94)
		GameTooltip:Hide()
	end)

	-- 支持拖动主窗口 & Shift+左键手动记录 & 右键隐藏
	card:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	card:RegisterForDrag("LeftButton")
	card:SetScript("OnDragStart", function()
		if TransmuteCDStatusFrame then TransmuteCDStatusFrame:StartMoving() end
	end)
	card:SetScript("OnDragStop", function()
		if TransmuteCDStatusFrame then
			TransmuteCDStatusFrame:StopMovingOrSizing()
			local point, _, relPoint, x, y = TransmuteCDStatusFrame:GetPoint()
			GetSettings().pos = { point = point, relPoint = relPoint, x = x, y = y }
		end
	end)
	card:SetScript("OnClick", function(_, button)
		if button == "RightButton" then
			ToggleFrame()
		elseif button == "LeftButton" and IsShiftKeyDown and IsShiftKeyDown() then
			RecordCD(cdType)
		end
	end)

	return card
end

local function CreateStatusFrame()
	if TransmuteCDStatusFrame then return TransmuteCDStatusFrame end

	local baseHeight = HEADER_HEIGHT + (#CD_ORDER * CARD_HEIGHT) + ((#CD_ORDER - 1) * CARD_GAP) + 22 + FOOTER_HEIGHT
	local f = CreateRoundedFrame("Frame", "TransmuteCDStatusFrame", UIParent)
	f:SetSize(FRAME_WIDTH, baseHeight)
	f.baseHeight = baseHeight

	local savedPos = GetSettings().pos
	if savedPos and savedPos.point then
		f:SetPoint(savedPos.point, UIParent, savedPos.relPoint or savedPos.point, savedPos.x or 0, savedPos.y or 0)
	else
		f:SetPoint("CENTER", UIParent, "CENTER", 0, 50)
	end

	f:SetFrameStrata("MEDIUM")
	f:EnableMouse(true)
	f:SetMovable(true)
	f:SetClampedToScreen(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(self) self:StartMoving() end)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, relPoint, x, y = self:GetPoint()
		GetSettings().pos = { point = point, relPoint = relPoint, x = x, y = y }
	end)

	-- 小圆角外阴影
	f.shadow = CreateRoundedFrame("Frame", nil, f)
	f.shadow:SetFrameLevel(math.max(1, f:GetFrameLevel() - 1))
	f.shadow:SetPoint("TOPLEFT", f, "TOPLEFT", -4, 4)
	f.shadow:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 4, -4)
	ApplyRoundedStyle(f.shadow, 14, 4, 0, 0, 0, 0.52, 0, 0, 0, 0.62)

	-- 黑曜石小圆角主面板 + 鎏金圆角边框
	ApplyRoundedStyle(f, 13, 3, 0.06, 0.07, 0.11, 0.96, 0.84, 0.66, 0.26, 0.90)

	-- 顶栏柔和渐变光泽（内缩在圆角内）
	f.headerBg = f:CreateTexture(nil, "ARTWORK", nil, -1)
	f.headerBg:SetPoint("TOPLEFT", f, "TOPLEFT", 4, -4)
	f.headerBg:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -4)
	f.headerBg:SetHeight(HEADER_HEIGHT - 4)
	SetVerticalGradient(f.headerBg, 0.14, 0.13, 0.20, 0.72, 0.06, 0.07, 0.11, 0.0)

	-- 顶栏底部分隔金线
	f.headerLine = f:CreateTexture(nil, "ARTWORK")
	f.headerLine:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -HEADER_HEIGHT)
	f.headerLine:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, -HEADER_HEIGHT)
	f.headerLine:SetHeight(1)
	f.headerLine:SetColorTexture(0.85, 0.68, 0.26, 0.42)

	-- 徽章图标（小圆角框）
	f.emblemBox = CreateRoundedFrame("Frame", nil, f)
	f.emblemBox:SetSize(28, 28)
	f.emblemBox:SetPoint("TOPLEFT", f, "TOPLEFT", 13, -11)
	ApplyRoundedStyle(f.emblemBox, 7, 1, 0.04, 0.04, 0.06, 0.9, 0.85, 0.68, 0.26, 0.85)

	f.emblem = f.emblemBox:CreateTexture(nil, "OVERLAY")
	f.emblem:SetPoint("TOPLEFT", f.emblemBox, "TOPLEFT", 2, -2)
	f.emblem:SetPoint("BOTTOMRIGHT", f.emblemBox, "BOTTOMRIGHT", -2, 2)
	f.emblem:SetTexture("Interface\\Icons\\INV_Misc_StoneTablet_05")
	f.emblem:SetTexCoord(0.08, 0.92, 0.08, 0.92)

	-- 标题与角色名
	f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	f.title:SetPoint("TOPLEFT", f.emblemBox, "TOPRIGHT", 8, -1)
	SetFontSize(f.title, 13, "")
	f.title:SetText(L("转化 & 潜心研究 CD"))
	f.title:SetTextColor(1.0, 0.84, 0.34)

	f.charName = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	f.charName:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -2)
	SetFontSize(f.charName, 10.5, "")
	f.charName:SetTextColor(0.68, 0.75, 0.86)

	-- 顶栏右侧小圆角彩色功能按钮（小字号 + 各自独立配色底色）
	f.closeBtn = CreateStyledButton(f, 22, 21, "×", {
		bg = { 0.36, 0.11, 0.14, 0.92 },
		hover = { 0.56, 0.17, 0.21, 1.0 },
		bd = { 0.90, 0.38, 0.40, 0.82 },
		txt = { 1.0, 0.86, 0.86 },
		fontSize = 11,
	})
	f.closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -11, -14)
	f.closeBtn.tooltipText = L("隐藏面板")
	f.closeBtn.tooltipSub = L("也可以右键点击面板快速隐藏")
	f.closeBtn:SetScript("OnClick", function() ToggleFrame() end)

	f.soundBtn = CreateStyledButton(f, 38, 21, L("音效"), {
		bg = SOUND_BTN_ON.bg,
		hover = SOUND_BTN_ON.hover,
		bd = SOUND_BTN_ON.bd,
		txt = SOUND_BTN_ON.txt,
		fontSize = 10,
	})
	f.soundBtn:SetPoint("RIGHT", f.closeBtn, "LEFT", -5, 0)
	f.soundBtn.tooltipText = L("报警音效开关")
	f.soundBtn.tooltipSub = L("点击切换冷却2分钟预警与就绪时的声音报警")
	f.soundBtn:SetScript("OnClick", function()
		local s = GetSettings()
		s.soundEnabled = not s.soundEnabled
		UpdateStatusFrame()
		if s.soundEnabled then
			PlaySoundOnce("ready")
		end
	end)

	f.testBtn = CreateStyledButton(f, 38, 21, L("测试"), {
		bg = { 0.38, 0.27, 0.08, 0.94 },
		hover = { 0.54, 0.38, 0.12, 1.0 },
		bd = { 0.96, 0.76, 0.26, 0.88 },
		txt = { 1.0, 0.93, 0.74 },
		fontSize = 10,
	})
	f.testBtn:SetPoint("RIGHT", f.soundBtn, "LEFT", -5, 0)
	f.testBtn.tooltipText = L("测试 2 分钟预警弹窗")
	f.testBtn.tooltipSub = L("立即预览弹窗效果并试听报警音效")
	f.testBtn:SetScript("OnClick", function()
		PlayAlertSound("warning")
		ShowAlertPopup(GetCharKey(), "research", "pre", 119)
	end)

	f.altsBtn = CreateStyledButton(f, 44, 21, L("多角色"), {
		bg = { 0.26, 0.16, 0.42, 0.94 },
		hover = { 0.38, 0.24, 0.58, 1.0 },
		bd = { 0.72, 0.54, 0.98, 0.88 },
		txt = { 0.92, 0.86, 1.0 },
		fontSize = 10,
	})
	f.altsBtn:SetPoint("RIGHT", f.testBtn, "LEFT", -4, 0)
	f.altsBtn.tooltipText = L("展开 / 收起多角色总览")
	f.altsBtn.tooltipSub = L("查看本账号下其他角色的冷却进度")
	f.altsBtn:SetScript("OnClick", function()
		if f.activeTab == "prep" then
			f.activeTab = "cd"
		else
			local s = GetSettings()
			s.showAlts = not s.showAlts
		end
		UpdateStatusFrame()
	end)

	f.prepBtn = CreateStyledButton(f, 36, 21, L("备品"), {
		bg = { 0.08, 0.32, 0.21, 0.94 },
		hover = { 0.13, 0.46, 0.30, 1.0 },
		bd = { 0.28, 0.88, 0.56, 0.88 },
		txt = { 0.84, 1.0, 0.90 },
		fontSize = 10,
	})
	f.prepBtn:SetPoint("RIGHT", f.altsBtn, "LEFT", -4, 0)
	f.prepBtn.tooltipText = L("出门备品 & 拍卖行性价比 Top 3")
	f.prepBtn.tooltipSub = L("按当前职业、等级、已学专业检查背包并推荐无冲突高性价比消耗品")
	f.prepBtn:SetScript("OnClick", function()
		f.activeTab = (f.activeTab == "prep") and "cd" or "prep"
		UpdateStatusFrame()
	end)
	f.activeTab = "cd"

	-- 所有 CD 监控卡片（运行时按当前角色拥有的专业动态排布，未学习的不显示）
	f.cards = {}
	local topY = -(HEADER_HEIGHT + 11)
	for _, cdType in ipairs(CD_ORDER) do
		local card = CreateCDCard(f, cdType)
		f.cards[cdType] = card
	end

	-- 当角色未学习任何相关专业时的精致占位提示卡片
	f.emptyCard = CreateRoundedFrame("Frame", nil, f)
	f.emptyCard:SetHeight(52)
	f.emptyCard:SetPoint("TOPLEFT", f, "TOPLEFT", 12, topY)
	f.emptyCard:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, topY)
	ApplyRoundedStyle(f.emptyCard, 10, 2, 0.10, 0.11, 0.15, 0.90, 0.28, 0.30, 0.38, 0.70)
	f.emptyCard.title = f.emptyCard:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	f.emptyCard.title:SetPoint("TOP", f.emptyCard, "TOP", 0, -11)
	SetFontSize(f.emptyCard.title, 12, "")
	f.emptyCard.title:SetText(L("当前角色：无相关专业技能"))
	f.emptyCard.title:SetTextColor(0.68, 0.72, 0.80)
	f.emptyCard.sub = f.emptyCard:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	f.emptyCard.sub:SetPoint("TOP", f.emptyCard.title, "BOTTOM", 0, -4)
	SetFontSize(f.emptyCard.sub, 10, "")
	f.emptyCard.sub:SetText(L("未检测到炼金 / 制皮 / 裁缝 / 潜心研究，可点「多角色」查看小号"))
	f.emptyCard.sub:SetTextColor(0.48, 0.52, 0.60)
	f.emptyCard:Hide()

	-- 可折叠的多角色总览区
	f.altSection = CreateFrame("Frame", nil, f)
	f.altSection:Hide()

	f.altDivider = f.altSection:CreateTexture(nil, "ARTWORK")
	f.altDivider:SetPoint("TOPLEFT", f.altSection, "TOPLEFT", 0, 0)
	f.altDivider:SetPoint("TOPRIGHT", f.altSection, "TOPRIGHT", 0, 0)
	f.altDivider:SetHeight(1)
	f.altDivider:SetColorTexture(0.78, 0.62, 0.24, 0.35)

	f.altTitle = f.altSection:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	f.altTitle:SetPoint("TOPLEFT", f.altSection, "TOPLEFT", 2, -6)
	SetFontSize(f.altTitle, 11, "")
	f.altTitle:SetText(L("其他角色总览"))
	f.altTitle:SetTextColor(0.95, 0.80, 0.35)

	f.altRows = {}

	-- 出门备品 & 拍卖行性价比 Top 3 视图容器
	f.prepBox = CreateFrame("Frame", nil, f)
	f.prepBox:SetPoint("TOPLEFT", f, "TOPLEFT", 12, topY)
	f.prepBox:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, topY)
	f.prepBox:Hide()

	f.prepTopTitle = f.prepBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	f.prepTopTitle:SetPoint("TOPLEFT", f.prepBox, "TOPLEFT", 2, 0)
	SetFontSize(f.prepTopTitle, 11, "")
	f.prepTopTitle:SetText(L("◆ 当前等级最实用 Top 3（无冲突 · 实时AH价）"))
	f.prepTopTitle:SetTextColor(1.0, 0.84, 0.34)

	f.prepAHBadge = f.prepBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	f.prepAHBadge:SetPoint("TOPRIGHT", f.prepBox, "TOPRIGHT", -66, 0)
	SetFontSize(f.prepAHBadge, 9.5, "")

	f.prepBuyAllBtn = CreateStyledButton(f.prepBox, 60, 17, L("一键补齐"), {
		bg = { 0.38, 0.27, 0.08, 0.94 },
		hover = { 0.54, 0.38, 0.12, 1.0 },
		bd = { 0.96, 0.76, 0.26, 0.88 },
		txt = { 1.0, 0.94, 0.76 },
		fontSize = 9.5,
	})
	f.prepBuyAllBtn:SetPoint("TOPRIGHT", f.prepBox, "TOPRIGHT", 0, 2)
	f.prepBuyAllBtn.tooltipText = L("一键生成精确补货清单")
	f.prepBuyAllBtn.tooltipSub = L("打开拍卖行时点击：自动将所有不满1组的物品及精确缺口数量送入 Auctionator 临时购物清单")
	f.prepBuyAllBtn:SetScript("OnClick", function()
		if not ns.PrepAdvisor then return end
		if not ns.PrepAdvisor.IsAHOpen() then
			print(L("|cffffd154[转化CD]|r 请先打开拍卖行，再点击「一键补齐」生成精确数量购物清单。"))
			return
		end
		local res = ns.PrepAdvisor.Evaluate()
		local ok, n = ns.PrepAdvisor.SearchAllMissingAtAH(res)
		if ok and n == 0 then
			print(L("|cff34eb7a[出门备品]|r 所有推荐备品均已满组，无需补货！"))
		elseif ok then
			print(string.format(L("|cff34eb7a[出门备品]|r 已将 %d 项缺口（含精确补货数量）送入 Auctionator 临时购物清单。"), n))
		end
	end)

	-- Top 3 无冲突槽位卡片（每个槽位展示前 2 最合适选项：首选 + 备选）
	local RANK_COLORS = {
		{ 1.00, 0.82, 0.24 }, -- #1 金
		{ 0.78, 0.84, 0.92 }, -- #2 银
		{ 0.86, 0.56, 0.32 }, -- #3 铜
	}
	f.prepTopCards = {}
	for i = 1, 3 do
		local c = CreateRoundedFrame("Frame", nil, f.prepBox)
		local rc = RANK_COLORS[i]
		ApplyRoundedStyle(c, 9, 2, 0.10, 0.11, 0.16, 0.94, rc[1] * 0.72, rc[2] * 0.72, rc[3] * 0.72, 0.72)

		c.slotHeader = c:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		c.slotHeader:SetPoint("TOPLEFT", c, "TOPLEFT", 9, -6)
		SetFontSize(c.slotHeader, 10, "")
		c.slotHeader:SetTextColor(rc[1], rc[2], rc[3])

		c.optionRows = {}
		for optIdx = 1, 2 do
			local row = CreateFrame("Button", nil, c)
			row:SetHeight(32)
			row:SetPoint("TOPLEFT", c, "TOPLEFT", 4, -20 - (optIdx - 1) * 33)
			row:SetPoint("TOPRIGHT", c, "TOPRIGHT", -4, -20 - (optIdx - 1) * 33)

			row.hl = row:CreateTexture(nil, "HIGHLIGHT")
			row.hl:SetAllPoints(row)
			row.hl:SetColorTexture(1, 1, 1, 0.06)

			row.tagTxt = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
			row.tagTxt:SetPoint("LEFT", row, "LEFT", 5, 0)
			SetFontSize(row.tagTxt, 9.5, "")
			row.tagTxt:SetText(optIdx == 1 and "①" or "②")
			row.tagTxt:SetTextColor(optIdx == 1 and rc[1] or 0.62, optIdx == 1 and rc[2] or 0.66, optIdx == 1 and rc[3] or 0.74)

			row.iconBox = CreateRoundedFrame("Frame", nil, row)
			row.iconBox:SetSize(24, 24)
			row.iconBox:SetPoint("LEFT", row, "LEFT", 20, 0)
			ApplyRoundedStyle(row.iconBox, 6, 1, 0.04, 0.04, 0.06, 0.95, rc[1] * 0.7, rc[2] * 0.7, rc[3] * 0.7, 0.80)
			row.icon = row.iconBox:CreateTexture(nil, "ARTWORK")
			row.icon:SetPoint("TOPLEFT", row.iconBox, "TOPLEFT", 2, -2)
			row.icon:SetPoint("BOTTOMRIGHT", row.iconBox, "BOTTOMRIGHT", -2, 2)
			row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

			row.nameTxt = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
			row.nameTxt:SetPoint("TOPLEFT", row.iconBox, "TOPRIGHT", 6, -1)
			SetFontSize(row.nameTxt, 11, "")
			row.nameTxt:SetTextColor(optIdx == 1 and 0.98 or 0.84, optIdx == 1 and 0.95 or 0.86, optIdx == 1 and 0.88 or 0.92)

			row.effectTxt = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
			row.effectTxt:SetPoint("TOPLEFT", row.nameTxt, "BOTTOMLEFT", 0, -1)
			SetFontSize(row.effectTxt, 9.5, "")
			row.effectTxt:SetTextColor(0.60, 0.66, 0.76)

			row.priceTxt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
			row.priceTxt:SetPoint("TOPRIGHT", row, "TOPRIGHT", -6, -3)
			SetFontSize(row.priceTxt, 9.5, "")
			row.priceTxt:SetJustifyH("RIGHT")

			row.bagTxt = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
			row.bagTxt:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -6, 3)
			SetFontSize(row.bagTxt, 9.5, "")
			row.bagTxt:SetJustifyH("RIGHT")

			row:SetScript("OnEnter", function(self)
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				if self._itemID then
					GameTooltip:SetHyperlink("item:" .. self._itemID)
				elseif self._searchName then
					GameTooltip:SetText(self._searchName, 1, 0.86, 0.35)
				end
				GameTooltip:AddLine(" ")
				if self._matDetails and #self._matDetails > 0 and ns.PrepAdvisor then
					GameTooltip:AddLine(L("制作材料成本明细："), 1, 0.84, 0.34)
					for _, m in ipairs(self._matDetails) do
						local pStr = m.price and ns.PrepAdvisor.FormatMoneyCompact(m.price * m.qty) or L("待扫AH")
						GameTooltip:AddDoubleLine(string.format("  %s x%d", m.name, m.qty), pStr, 0.82, 0.86, 0.92, 0.95, 0.92, 0.80)
					end
					if self._matCost then
						GameTooltip:AddDoubleLine(L("  材料总成本："), ns.PrepAdvisor.FormatMoneyCompact(self._matCost), 0.72, 0.95, 0.78, 0.35, 0.95, 0.55)
					end
					GameTooltip:AddLine(" ")
				end
				if ns.PrepAdvisor and ns.PrepAdvisor.IsAHOpen() then
					if self._needQty and self._needQty > 0 then
						GameTooltip:AddLine(string.format(L("左键点击：拍卖行精准搜购 %d 个（自动填好数量）"), self._needQty), 0.35, 0.95, 0.55)
					else
						GameTooltip:AddLine(L("左键点击：在拍卖行一键精准搜索"), 0.35, 0.95, 0.55)
					end
				else
					GameTooltip:AddLine(L("打开拍卖行后点击此行可一键按缺口数量搜索购买"), 0.65, 0.72, 0.82)
				end
				GameTooltip:Show()
			end)
			row:SetScript("OnLeave", function()
				GameTooltip:Hide()
			end)
			row:SetScript("OnClick", function(self)
				if self._searchName and ns.PrepAdvisor then
					if not ns.PrepAdvisor.SearchAtAH(self._searchName, self._needQty) then
						print(L("|cffffd154[转化CD]|r 请先打开拍卖行再点击「") .. self._searchName .. L("」一键搜索。"))
					end
				end
			end)
			c.optionRows[optIdx] = row
		end
		f.prepTopCards[i] = c
	end

	-- 必备补给 + 营地设施清单行池
	f.prepSubDiv = f.prepBox:CreateTexture(nil, "ARTWORK")
	f.prepSubDiv:SetHeight(1)
	f.prepSubDiv:SetColorTexture(0.78, 0.62, 0.24, 0.32)

	f.prepEssTitle = f.prepBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	SetFontSize(f.prepEssTitle, 11, "")
	f.prepEssTitle:SetTextColor(0.55, 0.85, 1.0)

	f.prepRaidTitle = f.prepBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	SetFontSize(f.prepRaidTitle, 11, "")
	f.prepRaidTitle:SetTextColor(1.0, 0.80, 0.36)

	f.prepCampTitle = f.prepBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	SetFontSize(f.prepCampTitle, 11, "")
	f.prepCampTitle:SetTextColor(0.42, 0.94, 0.68)

	f.prepRows = {}

	-- 底部提示栏（小字号 + 严格限定左右边距，永不超出框体；左侧留给增益报警按钮）
	f.hint = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	f.hint:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 118, 11)
	f.hint:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 11)
	f.hint:SetJustifyH("CENTER")
	SetFontSize(f.hint, 9.5, "")
	f.hint:SetText(L("冷却前2分钟弹窗+音效报警 · Shift+左键手动记录 · 右键隐藏"))
	f.hint:SetTextColor(0.56, 0.61, 0.70)

	-- 左下角：战斗中缺增益报警开关按钮（留出边距、加高加宽 + 描边字，更醒目）
	f.buffBtn = CreateStyledButton(f, 92, 24, L("增益报警:关"), {
		bg = BUFF_BTN_OFF.bg,
		hover = BUFF_BTN_OFF.hover,
		bd = BUFF_BTN_OFF.bd,
		txt = BUFF_BTN_OFF.txt,
		fontSize = 11,
	})
	SetFontSize(f.buffBtn.label, 11, "OUTLINE")
	f.buffBtn:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 11)
	f.buffBtn.tooltipText = L("战斗缺增益报警：已关闭（点击开启）")
	f.buffBtn.tooltipSub = L("开启后：战斗中缺少光环 / 怒吼 / 毒药等关键增益时弹字并响铃（默认关闭）")
	f.buffBtn:SetScript("OnClick", function()
		local s = GetSettings()
		s.buffAlertEnabled = not s.buffAlertEnabled
		if not s.buffAlertEnabled then ResetCombatBuffAlerts() end
		UpdateStatusFrame()
		RefreshOptionsPanel()
		if s.buffAlertEnabled then
			print(L("|cffffd154[转化CD]|r 战斗中缺增益报警已开启。"))
		else
			print(L("|cffffd154[转化CD]|r 战斗中缺增益报警已关闭。"))
		end
	end)

	f:SetScript("OnMouseDown", function(self, button)
		if button == "RightButton" then
			ToggleFrame()
		end
	end)

	-- 上线 / 重载时是否默认打开主面板（可在 ESC → 插件 → TransmuteCD 里关掉）
	if GetSettings().showOnLogin == false then
		f:Hide()
	end

	return f
end

-- ===================== UI 刷新 =====================
local function AcquirePrepRow(f, idx)
	if not f.prepRows[idx] then
		local r = CreateFrame("Button", nil, f.prepBox)
		r:SetHeight(18)
		r.left = r:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		r.left:SetPoint("LEFT", r, "LEFT", 4, 0)
		SetFontSize(r.left, 10.5, "")
		r.left:SetJustifyH("LEFT")

		r.right = r:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		r.right:SetPoint("RIGHT", r, "RIGHT", -4, 0)
		SetFontSize(r.right, 10.5, "")
		r.right:SetJustifyH("RIGHT")

		r.hl = r:CreateTexture(nil, "HIGHLIGHT")
		r.hl:SetAllPoints(r)
		r.hl:SetColorTexture(1, 1, 1, 0.06)

		r:SetScript("OnClick", function(self)
			if self._searchName and ns.PrepAdvisor then
				if not ns.PrepAdvisor.SearchAtAH(self._searchName, self._needQty) then
					print(L("|cffffd154[转化CD]|r 打开拍卖行后点击「") .. self._searchName .. L("」可一键按缺口数量搜索。"))
				end
			end
		end)
		f.prepRows[idx] = r
	end
	return f.prepRows[idx]
end

-- 团本必备分类配色（合剂金 / 药剂蓝）
local RAID_KIND_COLOR = {
	flask  = "|cffffd154",
	elixir = "|cff9ad0ff",
}

-- 团本档用两行紧凑行：上行「分类 · 名称 …… 状态」，下行「效果 · 料成本」
local function AcquireRaidRow(f, idx)
	f.prepRaidRows = f.prepRaidRows or {}
	if not f.prepRaidRows[idx] then
		local r = CreateFrame("Button", nil, f.prepBox)
		r:SetHeight(26)

		r.top = r:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		r.top:SetPoint("TOPLEFT", r, "TOPLEFT", 4, -2)
		SetFontSize(r.top, 10.5, "")
		r.top:SetJustifyH("LEFT")

		r.status = r:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		r.status:SetPoint("TOPRIGHT", r, "TOPRIGHT", -4, -2)
		SetFontSize(r.status, 10.5, "")
		r.status:SetJustifyH("RIGHT")

		r.sub = r:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		r.sub:SetPoint("TOPLEFT", r, "TOPLEFT", 16, -14)
		SetFontSize(r.sub, 9, "")
		r.sub:SetTextColor(0.60, 0.66, 0.76)

		r.hl = r:CreateTexture(nil, "HIGHLIGHT")
		r.hl:SetAllPoints(r)
		r.hl:SetColorTexture(1, 1, 1, 0.06)

		r:SetScript("OnClick", function(self)
			if self._searchName and ns.PrepAdvisor then
				if not ns.PrepAdvisor.SearchAtAH(self._searchName, self._needQty) then
					print(L("|cffffd154[转化CD]|r 打开拍卖行后点击「") .. self._searchName .. L("」可一键按缺口数量搜索。"))
				end
			end
		end)
		f.prepRaidRows[idx] = r
	end
	return f.prepRaidRows[idx]
end

local function UpdatePrepView(f)
	local Prep = ns.PrepAdvisor
	if not Prep then return end
	local res = Prep.Evaluate()

	f.title:SetText(string.format(L("出门备品 · %s Lv.%d"), res.classLabel, res.level))
	f.prepBtn.label:SetText(L("返回"))
	f.prepAHBadge:SetText(res.hasAH and L("|cff34eb7aAH已联动|r") or L("|cff7a8090未连AH|r"))
	f.hint:SetText(L("拍卖行开启时点击任意项一键搜购 · 仅提示已学专业设施 · 右键隐藏"))

	-- 1. 渲染 Top 3 槽位卡片（每槽位最多 2 项：首选 + 备选）
	local y = -18
	for i = 1, 3 do
		local c = f.prepTopCards[i]
		local slot = res.top3[i]
		if slot and slot.items and #slot.items > 0 then
			local numOpts = #slot.items
			local cardH = 22 + numOpts * 33 + 3
			c:ClearAllPoints()
			c:SetPoint("TOPLEFT", f.prepBox, "TOPLEFT", 0, y)
			c:SetPoint("TOPRIGHT", f.prepBox, "TOPRIGHT", 0, y)
			c:SetHeight(cardH)
			c.slotHeader:SetText(string.format("#%d %s", i, slot.groupLabel))

			for optIdx = 1, 2 do
				local row = c.optionRows[optIdx]
				local item = slot.items[optIdx]
				if item then
					local stack = item.stack or 1
					local need = math.max(0, stack - (item.count or 0))
					row._itemID = item.id
					row._searchName = item.name
					row._needQty = (need > 0) and need or stack
					row._matCost = item.matCost
					row._matDetails = item.matDetails
					row.icon:SetTexture(item.icon)
					row.nameTxt:SetText(item.name)
					row.effectTxt:SetText(item.effect)

					local priceStr = Prep.FormatMoney(item.price)
					if item.matCost and item.matCost > 0 then
						local cheaper = (item.price and item.matCost < item.price)
						local matColor = cheaper and "|cff52e58e" or "|cff9aa4b6"
						priceStr = priceStr .. " " .. matColor .. L("(料 ") .. Prep.FormatMoneyCompact(item.matCost) .. ")|r"
					end
					row.priceTxt:SetText(priceStr)

					if item.ok then
						row.bagTxt:SetText(L("|cff34eb7a◆ 满组 x") .. item.count .. "|r")
					elseif item.count > 0 then
						row.bagTxt:SetText(string.format(L("|cffffaa2b▲ 补%d (%d/%d)|r"), need, item.count, stack))
					else
						row.bagTxt:SetText(string.format(L("|cffff7777× 缺%d (0/%d)|r"), stack, stack))
					end
					row:Show()
				else
					row:Hide()
				end
			end
			c:Show()
			y = y - cardH - 6
		else
			c:Hide()
		end
	end

	y = y - 2

	-- 分隔线
	f.prepSubDiv:ClearAllPoints()
	f.prepSubDiv:SetPoint("TOPLEFT", f.prepBox, "TOPLEFT", 0, y)
	f.prepSubDiv:SetPoint("TOPRIGHT", f.prepBox, "TOPRIGHT", 0, y)
	y = y - 8

	for _, r in ipairs(f.prepRows) do r:Hide() end
	local rowIdx = 0

	-- 2. 必备补给（红瓶/蓝瓶/绷带/职业耗材）
	f.prepEssTitle:ClearAllPoints()
	f.prepEssTitle:SetPoint("TOPLEFT", f.prepBox, "TOPLEFT", 2, y)
	f.prepEssTitle:SetText(L("◆ 必备补给（当前等级）"))
	f.prepEssTitle:Show()
	y = y - 16

	for _, e in ipairs(res.essentials) do
		rowIdx = rowIdx + 1
		local r = AcquirePrepRow(f, rowIdx)
		local stack = e.stack or 1
		local need = math.max(0, stack - (e.count or 0))
		r._searchName = e.searchName
		r._needQty = (need > 0) and need or stack
		r:ClearAllPoints()
		r:SetPoint("TOPLEFT", f.prepBox, "TOPLEFT", 0, y)
		r:SetPoint("TOPRIGHT", f.prepBox, "TOPRIGHT", 0, y)
		local matTag = ""
		if e.matCost and e.matCost > 0 then
			local cheaper = (e.price and e.matCost < e.price)
			local mc = cheaper and "|cff52e58e" or "|cff8892a4"
			matTag = " " .. mc .. L("(料") .. Prep.FormatMoneyCompact(e.matCost) .. ")|r"
		end
		r.left:SetText(string.format(L("|cff9aa4b6%s：|r|cffffffff%s|r%s"), e.label, e.name, matTag))
		if e.ok then
			r.right:SetText(L("|cff34eb7a◆ 满组 x") .. e.count .. "|r")
		elseif e.count > 0 then
			r.right:SetText(string.format(L("|cffffaa2b▲ 补%d (%d/%d)|r"), need, e.count, stack))
		else
			r.right:SetText(string.format(L("|cffff7777× 缺%d (0/%d)|r"), stack, stack))
		end
		r:Show()
		y = y - 18
	end

	-- 3. 团本必备（合剂 / 药剂 / 应急药水，按职责）
	f.prepRaidRows = f.prepRaidRows or {}
	for _, r in ipairs(f.prepRaidRows) do r:Hide() end
	if res.raid and #res.raid > 0 then
		y = y - 6
		f.prepRaidTitle:ClearAllPoints()
		f.prepRaidTitle:SetPoint("TOPLEFT", f.prepBox, "TOPLEFT", 2, y)
		f.prepRaidTitle:SetText(L("◆ 团本必备（合剂择一 · 按职责）"))
		f.prepRaidTitle:Show()
		y = y - 16

		for i, e in ipairs(res.raid) do
			local r = AcquireRaidRow(f, i)
			local carry = e.carry or 1
			local need = math.max(0, carry - (e.count or 0))
			r._searchName = e.searchName
			r._needQty = (need > 0) and need or carry
			r:ClearAllPoints()
			r:SetPoint("TOPLEFT", f.prepBox, "TOPLEFT", 0, y)
			r:SetPoint("TOPRIGHT", f.prepBox, "TOPRIGHT", 0, y)

			local col = RAID_KIND_COLOR[e.kind] or "|cff9aa4b6"
			r.top:SetText(string.format("%s%s|r |cffffffff%s|r", col, e.kindLabel, e.name))

			local sub = "|cff8892a4" .. e.effect .. "|r"
			if e.matCost and e.matCost > 0 then
				local cheaper = (e.price and e.matCost < e.price)
				local mc = cheaper and "|cff52e58e" or "|cff8892a4"
				sub = sub .. "  " .. mc .. L("(料") .. Prep.FormatMoneyCompact(e.matCost) .. ")|r"
			end
			r.sub:SetText(sub)

			if e.ok then
				r.status:SetText(L("|cff34eb7a◆ 备齐 x") .. e.count .. "|r")
			elseif e.count > 0 then
				r.status:SetText(string.format(L("|cffffaa2b▲ 补%d (%d/%d)|r"), need, e.count, carry))
			else
				r.status:SetText(string.format(L("|cffff7777× 缺%d (0/%d)|r"), carry, carry))
			end
			r:Show()
			y = y - 26
		end
	else
		f.prepRaidTitle:Hide()
	end

	-- 4. 营地/帐篷设施（严格按已学专业）
	if #res.camp > 0 then
		y = y - 6
		f.prepCampTitle:ClearAllPoints()
		f.prepCampTitle:SetPoint("TOPLEFT", f.prepBox, "TOPLEFT", 2, y)
		f.prepCampTitle:SetText(L("◆ 营地 / 帐篷设施（已学专业）"))
		f.prepCampTitle:Show()
		y = y - 16

		for _, c in ipairs(res.camp) do
			rowIdx = rowIdx + 1
			local r = AcquirePrepRow(f, rowIdx)
			r._searchName = c.searchName
			r._needQty = 1
			r:ClearAllPoints()
			r:SetPoint("TOPLEFT", f.prepBox, "TOPLEFT", 0, y)
			r:SetPoint("TOPRIGHT", f.prepBox, "TOPRIGHT", 0, y)
			r.left:SetText(string.format("|cff7ae8a4%s|r · |cffffffff%s|r |cff8892a4(%s)|r", c.prof, c.item, c.buff))
			if c.ok then
				r.right:SetText(L("|cff34eb7a◆ 已带|r"))
			else
				r.right:SetText(L("|cffff7777× 缺少|r"))
			end
			r:Show()
			y = y - 18
		end
	else
		f.prepCampTitle:Hide()
	end

	local contentH = math.abs(y) + 8
	f.prepBox:SetHeight(contentH)
	f:SetHeight(HEADER_HEIGHT + contentH + 22 + FOOTER_HEIGHT)
end

UpdateStatusFrame = function()
	local f = TransmuteCDStatusFrame
	if not f then return end

	local settings = GetSettings()
	local curKey = GetCharKey() or ""
	local displayChar = CharDisplayName(curKey)
	f.charName:SetText(displayChar ~= "" and displayChar or curKey)

	-- 更新顶栏音效按钮状态与底色
	if settings.soundEnabled then
		f.soundBtn.label:SetText(L("音效"))
		f.soundBtn:SetStyleColors(SOUND_BTN_ON.bg, SOUND_BTN_ON.hover, SOUND_BTN_ON.bd, SOUND_BTN_ON.txt)
	else
		f.soundBtn.label:SetText(L("静音"))
		f.soundBtn:SetStyleColors(SOUND_BTN_OFF.bg, SOUND_BTN_OFF.hover, SOUND_BTN_OFF.bd, SOUND_BTN_OFF.txt)
	end

	-- 左下角：战斗缺增益报警开关按钮
	if settings.buffAlertEnabled then
		f.buffBtn.label:SetText(L("增益报警:开"))
		f.buffBtn:SetStyleColors(BUFF_BTN_ON.bg, BUFF_BTN_ON.hover, BUFF_BTN_ON.bd, BUFF_BTN_ON.txt)
		f.buffBtn.tooltipText = L("战斗缺增益报警：已开启（点击关闭）")
	else
		f.buffBtn.label:SetText(L("增益报警:关"))
		f.buffBtn:SetStyleColors(BUFF_BTN_OFF.bg, BUFF_BTN_OFF.hover, BUFF_BTN_OFF.bd, BUFF_BTN_OFF.txt)
		f.buffBtn.tooltipText = L("战斗缺增益报警：已关闭（点击开启）")
	end

	-- 若当前在「出门备品」视图
	if f.activeTab == "prep" then
		for _, cdType in ipairs(CD_ORDER) do f.cards[cdType]:Hide() end
		f.emptyCard:Hide()
		f.altSection:Hide()
		f.prepBox:Show()
		UpdatePrepView(f)
		return
	end

	-- 切回「CD监控」视图
	f.prepBox:Hide()
	f.title:SetText(L("转化 & 潜心研究 CD"))
	f.prepBtn.label:SetText(L("备品"))
	f.hint:SetText(L("冷却前2分钟弹窗+音效报警 · Shift+左键手动记录 · 右键隐藏"))

	-- 统计其他角色就绪数量，给"多角色"按钮加标记
	local altList = {}
	local altReadyCount = 0
	for charKey, data in pairs(TransmuteCDDB or {}) do
		if IsCharEntry(charKey, data) and not IsSameChar(charKey, curKey) then
			local hasAny = false
			for _, cdType in ipairs(CD_ORDER) do
				if data[cdType] then
					hasAny = true
					if (data[cdType] + CD[cdType]) - time() <= 0 then
						altReadyCount = altReadyCount + 1
					end
				end
			end
			if hasAny then
				table.insert(altList, { charKey = charKey, data = data })
			end
		end
	end
	table.sort(altList, function(a, b) return a.charKey < b.charKey end)

	if altReadyCount > 0 then
		f.altsBtn.label:SetText(L("角色|cff34eb7a●|r"))
	else
		f.altsBtn.label:SetText(settings.showAlts and L("收起") or L("多角色"))
	end

	-- 动态筛选并排布当前角色已学习的专业/技能卡片（未学习的不显示）
	local topY = -(HEADER_HEIGHT + 11)
	local visibleTypes = {}
	for _, cdType in ipairs(CD_ORDER) do
		local show = (not skillsDetected) or playerLearned[cdType] or (GetRemaining(cdType) ~= nil)
		if show then
			table.insert(visibleTypes, cdType)
		else
			f.cards[cdType]:Hide()
		end
	end

	local cardsHeight
	if #visibleTypes == 0 then
		f.emptyCard:Show()
		cardsHeight = 52
	else
		f.emptyCard:Hide()
		cardsHeight = (#visibleTypes * CARD_HEIGHT) + ((#visibleTypes - 1) * CARD_GAP)
		for idx, cdType in ipairs(visibleTypes) do
			local card = f.cards[cdType]
			local meta = CD_META[cdType]
			local remaining = GetRemaining(cdType)

			card:ClearAllPoints()
			card:SetPoint("TOPLEFT", f, "TOPLEFT", 12, topY - (idx - 1) * (CARD_HEIGHT + CARD_GAP))
			card:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, topY - (idx - 1) * (CARD_HEIGHT + CARD_GAP))
			card:Show()
			card.icon:SetTexture(GetCDIcon(cdType))

			if remaining == nil then
				card.timeText:SetText(L("|cff7a8090未记录|r"))
				card.subText:SetText(meta.desc)
				card.bar:SetValue(0)
				card.bar:SetStatusBarColor(0.35, 0.38, 0.46, 0.6)
				card.accentBar:SetColorTexture(0.38, 0.40, 0.48, 0.7)
				card:SetRoundedBorderColor(0.28, 0.30, 0.38, 0.72)
				card.iconBox:SetRoundedBorderColor(0.42, 0.44, 0.52, 0.75)
			elseif remaining <= 0 then
				card.timeText:SetText(L("|cff34eb7a◆ 已就绪|r"))
				card.subText:SetText(L("|cff7ae8a4可以立即使用！|r"))
				card.bar:SetValue(1)
				card.bar:SetStatusBarColor(0.20, 0.90, 0.48, 1.0)
				card.accentBar:SetColorTexture(0.20, 0.92, 0.48, 1.0)
				card:SetRoundedBorderColor(0.22, 0.85, 0.48, 0.90)
				card.iconBox:SetRoundedBorderColor(0.25, 0.92, 0.50, 0.95)
			elseif remaining <= WARN_BUFFER then
				local readyTime = GetReadyTime(cdType)
				card.timeText:SetText("|cffffaa2b▲ " .. FormatRemaining(remaining) .. "|r")
				card.subText:SetText(L("|cffffbe55即将就绪|r · ") .. FormatReadyTime(readyTime))
				local pct = math.max(0, math.min(1, 1 - (remaining / CD[cdType])))
				card.bar:SetValue(pct)
				card.bar:SetStatusBarColor(1.0, 0.60, 0.16, 1.0)
				card.accentBar:SetColorTexture(1.0, 0.62, 0.16, 1.0)
				card:SetRoundedBorderColor(1.0, 0.64, 0.18, 0.95)
				card.iconBox:SetRoundedBorderColor(1.0, 0.68, 0.22, 0.95)
			else
				local readyTime = GetReadyTime(cdType)
				card.timeText:SetText("|cffffffff" .. FormatRemaining(remaining) .. "|r")
				card.subText:SetText(L("就绪于 |cffb4bed0") .. FormatReadyTime(readyTime) .. "|r")
				local pct = math.max(0, math.min(1, 1 - (remaining / CD[cdType])))
				card.bar:SetValue(pct)
				card.bar:SetStatusBarColor(meta.accent[1], meta.accent[2], meta.accent[3], 0.95)
				card.accentBar:SetColorTexture(meta.accent[1], meta.accent[2], meta.accent[3], 0.9)
				card:SetRoundedBorderColor(0.32, 0.35, 0.44, 0.78)
				card.iconBox:SetRoundedBorderColor(meta.accent[1] * 0.85, meta.accent[2] * 0.85, meta.accent[3] * 0.85, 0.88)
			end
		end
	end

	local dynBaseHeight = HEADER_HEIGHT + cardsHeight + 22 + FOOTER_HEIGHT
	f.baseHeight = dynBaseHeight

	-- 刷新多角色折叠区
	if settings.showAlts then
		f.altSection:ClearAllPoints()
		f.altSection:SetPoint("TOPLEFT", f, "TOPLEFT", 12, topY - cardsHeight - 10)
		f.altSection:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, topY - cardsHeight - 10)
		f.altSection:Show()
		local rowHeight = 19
		local count = math.max(1, #altList)
		local sectionHeight = 26 + count * rowHeight + 6
		f.altSection:SetHeight(sectionHeight)
		f:SetHeight(dynBaseHeight + sectionHeight + 10)

		for _, row in ipairs(f.altRows) do
			row:Hide()
		end

		if #altList == 0 then
			if not f.altRows[1] then
				f.altRows[1] = f.altSection:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
				SetFontSize(f.altRows[1], 11, "")
			end
			f.altRows[1]:ClearAllPoints()
			f.altRows[1]:SetPoint("TOPLEFT", f.altSection, "TOPLEFT", 4, -24)
			f.altRows[1]:SetText(L("|cff7a8090暂无其他角色的冷却记录|r"))
			f.altRows[1]:Show()
		else
			for i, item in ipairs(altList) do
				if not f.altRows[i] then
					f.altRows[i] = f.altSection:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
					SetFontSize(f.altRows[i], 11, "")
				end
				local row = f.altRows[i]
				row:ClearAllPoints()
				row:SetPoint("TOPLEFT", f.altSection, "TOPLEFT", 4, -24 - (i - 1) * rowHeight)
				row:SetPoint("RIGHT", f.altSection, "RIGHT", -4, 0)
				row:SetJustifyH("LEFT")

				local parts = {}
				for _, cdType in ipairs(CD_ORDER) do
					if item.data[cdType] then
						local rem = (item.data[cdType] + CD[cdType]) - time()
						table.insert(parts, CD_META[cdType].short .. ":" .. FormatCompact(rem))
					end
				end
				-- 显示完整角色名（名字内含空格也不换行/不截断），跨服才补 ·服务器
				local whoName = CharDisplayName(item.charKey)
				if row.SetWordWrap then row:SetWordWrap(false) end
				row:SetText(string.format("|cffcfd6e6%s|r  |cff8c96a8%s|r", whoName, table.concat(parts, "  ")))
				-- 整行超宽时只缩字号，角色名永远完整可读
				local avail = (f.altSection:GetWidth() or 0) - 8
				local size = 11
				SetFontSize(row, size, "")
				while avail > 80 and row:GetStringWidth() > avail and size > 9 do
					size = size - 0.5
					SetFontSize(row, size, "")
				end
				if avail > 80 and row:GetStringWidth() > avail then
					-- 名字优先：实在放不下就只显示名字，把冷却摘要让出去，绝不裁角色名
					row:SetText(string.format("|cffcfd6e6%s|r", whoName))
				end
				row:Show()
			end
		end
	else
		f.altSection:Hide()
		f:SetHeight(f.baseHeight)
	end
end

-- ===================== 斜杠命令 =====================
local hideHintShown = false

ToggleFrame = function()
	local f = TransmuteCDStatusFrame
	if not f then
		CreateStatusFrame()
		f = TransmuteCDStatusFrame
		if not f then
			print(L("|cffff4444[转化CD]|r 状态框创建失败"))
			return
		end
	end
	if f:IsShown() then
		f:Hide()
		if not hideHintShown then
			hideHintShown = true
			print(L("|cffffd154[转化CD]|r 面板已隐藏：点小地图按钮、ESC → 插件 → TransmuteCD，或输入 /tcd 都能重新打开。"))
		end
	else
		-- 每次打开前先从游戏同步一次，保证「已有CD」立刻显示而不是等 30 秒轮询
		pcall(SyncAllFromGame)
		f:Show()
		UpdateStatusFrame()
	end
	if RefreshOptionsPanel then RefreshOptionsPanel() end
end

SLASH_TRANSMUTECD1 = "/tcd"
SLASH_TRANSMUTECD2 = "/transmutecd"
SlashCmdList["TRANSMUTECD"] = function(msg)
	local raw = (msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
	local rawCmd, arg = raw:match("^(%S*)%s*(.-)$")
	local cmd = (rawCmd or ""):lower()

	if cmd == "" or cmd == "show" or cmd == "status" then
		ToggleFrame()
	elseif cmd == "options" or cmd == "config" or cmd == "设置" then
		if OpenOptionsPanel then OpenOptionsPanel() end
	elseif cmd == "prep" or cmd == "bag" or cmd == "备品" then
		local f = TransmuteCDStatusFrame or CreateStatusFrame()
		if f then
			f.activeTab = "prep"
			pcall(SyncAllFromGame)
			f:Show()
			UpdateStatusFrame()
		end
	elseif cmd == "arcanite" or cmd == "au" or cmd == "奥金" then
		RecordCD("arcanite")
	elseif cmd == "salt" or cmd == "盐" then
		RecordCD("salt")
	elseif cmd == "mooncloth" or cmd == "mc" or cmd == "月布" then
		RecordCD("mooncloth")
	elseif cmd == "research" or cmd == "rs" or cmd == "潜心" or cmd == "研究" then
		RecordCD("research")
	elseif cmd == "test" or cmd == "测试" then
		PlayAlertSound("warning")
		ShowAlertPopup(GetCharKey(), "research", "pre", 119)
		print(L("|cffffd154[转化CD]|r 已触发 2 分钟预警弹窗与报警音效测试。"))
	elseif cmd == "sound" or cmd == "mute" then
		local s = GetSettings()
		s.soundEnabled = not s.soundEnabled
		print(L("|cffffd154[转化CD]|r 报警音效已") .. (s.soundEnabled and L("|cff34eb7a开启|r") or L("|cffff6666关闭|r")) .. L("。"))
		if TransmuteCDStatusFrame and TransmuteCDStatusFrame:IsShown() then
			UpdateStatusFrame()
		end
	elseif cmd == "reset" then
		local curKey = GetCharKey()
		if curKey then
			TransmuteCDDB[curKey] = {}
			local prefix = curKey .. "|"
			for k in pairs(warnedPre) do
				if k:sub(1, #prefix) == prefix then warnedPre[k] = nil end
			end
			for k in pairs(warnedReady) do
				if k:sub(1, #prefix) == prefix then warnedReady[k] = nil end
			end
		end
		print(L("|cffffd154[转化CD]|r 已重置当前角色的所有CD记录。"))
		if TransmuteCDStatusFrame and TransmuteCDStatusFrame:IsShown() then
			UpdateStatusFrame()
		end
	elseif cmd == "list" or cmd == "all" then
		print(L("|cffffd154[转化CD]|r 所有角色CD状态："))
		local hasAny = false
		for charKey, data in pairs(TransmuteCDDB or {}) do
			if IsCharEntry(charKey, data) then
				local hasEntry = false
				for _, cdType in ipairs(CD_ORDER) do
					if data[cdType] then hasEntry = true break end
				end
				if hasEntry then
					hasAny = true
					local isCurrent = IsSameChar(charKey, GetCharKey())
					local prefix = isCurrent and "|cff34eb7a►|r " or "  "
					print(prefix .. CharDisplayName(charKey) .. (isCurrent and L(" (当前)") or ""))
					for _, cdType in ipairs(CD_ORDER) do
						local st = data[cdType]
						if st then
							local r = (st + CD[cdType]) - time()
							local statusStr = r <= 0 and L("|cff34eb7a已就绪|r") or FormatRemaining(r)
							print("    " .. CD_META[cdType].label .. L("：") .. statusStr)
						end
					end
				end
			end
		end
		if not hasAny then
			print(L("  (暂无任何角色的记录)"))
		end
	elseif cmd == "del" or cmd == "delete" or cmd == "remove" then
		if not arg or arg == "" then
			print(L("|cffffd154[转化CD]|r 用法：/tcd del 角色名（例如：/tcd del 小机灵）"))
		else
			local removed = 0
			local targetLower = arg:lower()
			for k, v in pairs(TransmuteCDDB or {}) do
				if IsCharEntry(k, v) then
					local cname = ExtractCharName(k)
					if k:lower() == targetLower or cname:lower() == targetLower then
						TransmuteCDDB[k] = nil
						removed = removed + 1
					end
				end
			end
			if removed > 0 then
				print(string.format(L("|cffffd154[转化CD]|r 已删除角色 |cff34eb7a%s|r 的记录。"), arg))
				if TransmuteCDStatusFrame and TransmuteCDStatusFrame:IsShown() then
					UpdateStatusFrame()
				end
			else
				print(string.format(L("|cffffd154[转化CD]|r 未找到角色 %s 的记录。"), arg))
			end
		end
	elseif cmd == "debug" or cmd == "diag" then
		print(L("|cffffd154[转化CD]|r 诊断信息："))
		print("  Version = " .. ADDON_VERSION .. "  locale = " .. tostring(ns.locale))
		print(L("  当前角色: ") .. tostring(GetCharKey()) .. L("  专业检测=") .. tostring(skillsDetected))
		print(L("  专业列表: ") .. (#lastProfNames > 0 and table.concat(lastProfNames, ", ") or L("无")))
		if ns.PrepAdvisor and ns.PrepAdvisor.GetProfileDebug then
			local ok, info = pcall(ns.PrepAdvisor.GetProfileDebug)
			print(L("  职业/专精: ") .. (ok and tostring(info) or L("读取失败")))
		end
		local failed = ns.failedEvents or {}
		print(L("  事件注册失败: ") .. (#failed > 0 and table.concat(failed, ", ") or L("无")))
		print("  GetTime() = " .. tostring(GetTime and GetTime()) .. "  time() = " .. tostring(time()))
		for _, cdType in ipairs(CD_ORDER) do
			local m = CD_META[cdType]
			local s, d = QuerySpellCooldown(m.spellID)
			print(string.format(L("  %s (Spell %d, 已学=%s): start=%s dur=%s"),
				m.label, m.spellID, tostring(playerLearned[cdType]), tostring(s), tostring(d)))
			if m.itemID then
				local is, id = QueryItemCooldown(m.itemID)
				print(string.format("    Item %d: start=%s dur=%s", m.itemID, tostring(is), tostring(id)))
			end
		end
	elseif cmd == "buff" or cmd == "buffs" or cmd == "增益" then
		local sub = (arg or ""):lower()
		local test = sub == "test" or sub == "测试"
		local debug = sub == "debug" or sub == "调试"
		ReportCombatBuffStatus(test, debug)
	elseif cmd == "help" or cmd == "?" then
		print(L("|cffffd154[转化CD]|r 用法："))
		print(L("  /tcd           显示/隐藏主面板"))
		print(L("  /tcd prep      打开出门备品 & 拍卖行性价比Top3"))
		print(L("  /tcd list      查看所有角色的CD状态"))
		print(L("  /tcd arcanite  手动记录奥金锭CD"))
		print(L("  /tcd salt      手动记录精炼石中盐CD"))
		print(L("  /tcd mooncloth 手动记录月布CD"))
		print(L("  /tcd research  手动记录潜心研究CD"))
		print(L("  /tcd test      测试2分钟预警弹窗+报警音效"))
		print(L("  /tcd sound     开启/关闭报警音效"))
		print(L("  /tcd del 角色名 删除指定角色的旧记录"))
		print(L("  /tcd reset     重置当前角色CD"))
		print(L("  /tcd buff      查看战斗中缺增益报警状态（buff test 预览 / buff debug 诊断）"))
		print(L("  /tcd options   打开设置（ESC → 插件 → TransmuteCD）"))
		print(L("  /tcd debug     输出诊断信息"))
	else
		print(L("|cffffd154[转化CD]|r 未知命令，输入 /tcd help 查看帮助。"))
	end
end

-- ===================== 共用提示与入口：小地图按钮 / 插件收纳 / LDB =====================
local function BuildCDTooltip(tt)
	if not tt then return end
	tt:AddLine(L("转化 & 潜心研究 CD"), 1, 0.84, 0.32)
	local shown = 0
	for _, cdType in ipairs(CD_ORDER) do
		local rem = GetRemaining(cdType)
		if (not skillsDetected) or playerLearned[cdType] or rem ~= nil then
			local val = rem == nil and L("|cff888888未记录|r")
				or (rem <= 0 and L("|cff34eb7a已就绪|r") or FormatRemaining(rem))
			tt:AddDoubleLine(CD_META[cdType].label, val, 0.9, 0.9, 0.9, 1, 1, 1)
			shown = shown + 1
		end
	end
	if shown == 0 then
		tt:AddLine(L("当前角色：无相关专业技能"), 0.65, 0.68, 0.75)
	end
end

-- ---- 独立小地图按钮（可拖动，不依赖任何第三方小地图插件/LibDBIcon） ----
local minimapButton

local function GetMinimapRadius()
	local w = 140
	if Minimap and Minimap.GetWidth then
		local ok, v = pcall(Minimap.GetWidth, Minimap)
		if ok and type(v) == "number" and v > 40 then w = v end
	end
	return w * 0.5 + 12
end

local function UpdateMinimapButtonPosition()
	if not minimapButton or not Minimap or not Minimap.GetCenter then return end
	local angle = tonumber(GetSettings().minimapAngle) or 220
	local rad = math.rad(angle)
	local radius = GetMinimapRadius()
	minimapButton:ClearAllPoints()
	minimapButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(rad) * radius, math.sin(rad) * radius)
end

local function CreateMinimapButton()
	if minimapButton then return minimapButton end
	-- 必须挂在 Minimap 下（与 LibDBIcon 一致）：EllesmereUI 等小地图插件的「收纳」只扫描 Minimap 的子按钮，
	-- 挂 UIParent 会永远不进收纳列表
	local btn = CreateRoundedFrame("Button", "TransmuteCDMinimapButton", Minimap or UIParent)
	btn:SetSize(32, 32)
	btn:SetFrameStrata("MEDIUM")
	btn:SetFrameLevel(8)
	btn:SetClampedToScreen(true)
	btn:EnableMouse(true)
	btn:SetMovable(true)
	btn:RegisterForDrag("LeftButton")
	btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	ApplyRoundedStyle(btn, 9, 2, 0.08, 0.07, 0.05, 0.95, 0.95, 0.76, 0.26, 0.92)

	btn.icon = btn:CreateTexture(nil, "ARTWORK")
	btn.icon:SetPoint("CENTER", btn, "CENTER", 0, 0)
	btn.icon:SetSize(22, 22)
	btn.icon:SetTexture("Interface\\Icons\\INV_Misc_StoneTablet_05")
	btn.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

	btn:SetScript("OnEnter", function(self)
		self:SetRoundedBorderColor(1.0, 0.88, 0.42, 1.0)
		self:SetRoundedBgColor(0.16, 0.13, 0.07, 0.98)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		BuildCDTooltip(GameTooltip)
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine(L("左键：显示/隐藏主面板"), 0.62, 0.88, 1.0)
		GameTooltip:AddLine(L("右键：打开设置 · 按住左键拖动可调整位置"), 0.62, 0.88, 1.0)
		GameTooltip:Show()
	end)
	btn:SetScript("OnLeave", function(self)
		self:SetRoundedBorderColor(0.95, 0.76, 0.26, 0.92)
		self:SetRoundedBgColor(0.08, 0.07, 0.05, 0.95)
		GameTooltip:Hide()
	end)
	btn:SetScript("OnClick", function(self, button)
		-- 拖动松手后 0.5 秒内的点击忽略，避免拖完位置顺手把面板切出来
		if self._dragAt and (GetTime() - self._dragAt) < 0.5 then return end
		if button == "RightButton" then
			if OpenOptionsPanel then OpenOptionsPanel() end
		else
			ToggleFrame()
		end
	end)
	btn:SetScript("OnDragStart", function(self)
		self._dragAt = GetTime()
		self:SetScript("OnUpdate", function(frame)
			if not Minimap or not Minimap.GetCenter then return end
			local mx, my = Minimap:GetCenter()
			if not mx or not my then return end
			local scale = frame:GetEffectiveScale()
			local cx, cy = GetCursorPosition()
			if not cx or not cy or not scale or scale == 0 then return end
			cx, cy = cx / scale, cy / scale
			local atan2 = math.atan2 or math.atan
			GetSettings().minimapAngle = math.deg(atan2(cy - my, cx - mx))
			UpdateMinimapButtonPosition()
		end)
	end)
	btn:SetScript("OnDragStop", function(self)
		self:SetScript("OnUpdate", nil)
		self._dragAt = GetTime()
	end)
	minimapButton = btn
	return btn
end

local function UpdateMinimapButtonVisibility()
	if GetSettings().minimapButton == false then
		if minimapButton then minimapButton:Hide() end
		return
	end
	local btn = CreateMinimapButton()
	UpdateMinimapButtonPosition()
	btn:Show()
end

-- ---- ESC → 插件 → TransmuteCD 设置面板 ----
local optionsPanel
local optionsCategory

local function CreateOptionCheck(parent, y, labelText, onToggle)
	local cb = CreateRoundedFrame("CheckButton", nil, parent)
	cb:SetSize(20, 20)
	cb:SetPoint("TOPLEFT", parent, "TOPLEFT", 22, y)
	ApplyRoundedStyle(cb, 7, 2, 0.08, 0.09, 0.13, 0.95, 0.72, 0.62, 0.32, 0.85)
	cb.mark = cb:CreateTexture(nil, "OVERLAY")
	cb.mark:SetPoint("CENTER", cb, "CENTER", 0, 0)
	cb.mark:SetSize(10, 10)
	cb.mark:SetColorTexture(1.0, 0.84, 0.34, 1.0)
	cb.label = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	cb.label:SetPoint("LEFT", cb, "RIGHT", 8, 0)
	cb.label:SetText(labelText)
	cb:SetScript("OnClick", function(self)
		onToggle(not self._checked)
	end)
	cb:SetScript("OnEnter", function(self)
		self:SetRoundedBorderColor(1.0, 0.86, 0.40, 1.0)
	end)
	cb:SetScript("OnLeave", function(self)
		self:SetRoundedBorderColor(0.72, 0.62, 0.32, 0.85)
	end)
	return cb
end

local function SetCheckState(cb, checked)
	if not cb then return end
	cb._checked = checked and true or false
	if cb._checked then
		cb.mark:Show()
	else
		cb.mark:Hide()
	end
end

local function CreateOptionsPanel()
	if optionsPanel then return optionsPanel end
	local p = CreateFrame("Frame", "TransmuteCDOptionsPanel", UIParent)
	p:SetSize(560, 410)
	p:Hide()
	p.name = "TransmuteCD"
	optionsPanel = p

	local title = p:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", p, "TOPLEFT", 18, -16)
	title:SetText(L("TransmuteCD · 健忘助手"))
	title:SetTextColor(1.0, 0.84, 0.34)

	local sub = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
	sub:SetText(L("冷却监控 · 出门备品 · 团本必备"))
	sub:SetTextColor(0.62, 0.66, 0.74)

	local frameBtn = CreateStyledButton(p, 150, 28, L("显示主面板"), {
		bg = { 0.10, 0.25, 0.36, 0.94 },
		hover = { 0.15, 0.36, 0.52, 1.0 },
		bd = { 0.36, 0.74, 0.94, 0.85 },
		txt = { 0.86, 0.96, 1.0 },
		fontSize = 11,
	})
	frameBtn:SetPoint("TOPLEFT", p, "TOPLEFT", 20, -78)
	frameBtn.tooltipText = L("显示 / 隐藏主面板")
	frameBtn:SetScript("OnClick", function()
		ToggleFrame()
		-- 从设置页点「显示主面板」时顺手关掉设置窗口，否则主面板会被 ESC 设置页挡在下面
		if TransmuteCDStatusFrame and TransmuteCDStatusFrame:IsShown() and HideUIPanel then
			if SettingsPanel and SettingsPanel:IsShown() then pcall(HideUIPanel, SettingsPanel) end
			if InterfaceOptionsFrame and InterfaceOptionsFrame:IsShown() then pcall(HideUIPanel, InterfaceOptionsFrame) end
		end
	end)
	p.frameBtn = frameBtn

	p.minimapChk = CreateOptionCheck(p, -120, L("显示小地图按钮（可拖动）"), function(on)
		GetSettings().minimapButton = on
		UpdateMinimapButtonVisibility()
		RefreshOptionsPanel()
	end)

	p.showOnLoginChk = CreateOptionCheck(p, -150, L("上线 / 重载时自动打开主面板"), function(on)
		GetSettings().showOnLogin = on
		RefreshOptionsPanel()
	end)

	p.soundChk = CreateOptionCheck(p, -180, L("报警音效（冷却前 2 分钟 + 就绪）"), function(on)
		GetSettings().soundEnabled = on
		RefreshOptionsPanel()
	end)

	p.buffChk = CreateOptionCheck(p, -210, L("战斗中缺增益报警（光环 / 怒吼 / 毒药等，默认关闭）"), function(on)
		GetSettings().buffAlertEnabled = on
		if not on then ResetCombatBuffAlerts() end
		if TransmuteCDStatusFrame and TransmuteCDStatusFrame:IsShown() then UpdateStatusFrame() end
		RefreshOptionsPanel()
	end)

	local syncBtn = CreateStyledButton(p, 150, 28, L("立即读取游戏内CD"), {
		bg = { 0.08, 0.30, 0.19, 0.94 },
		hover = { 0.12, 0.44, 0.28, 1.0 },
		bd = { 0.28, 0.86, 0.54, 0.86 },
		txt = { 0.84, 1.0, 0.90 },
		fontSize = 11,
	})
	syncBtn:SetPoint("TOPLEFT", p, "TOPLEFT", 20, -248)
	syncBtn.tooltipText = L("重新从游戏 API 读取当前角色正在冷却中的转化 / 研究")
	syncBtn:SetScript("OnClick", function()
		pcall(UpdatePlayerSkills)
		local synced = 0
		local ok, res = pcall(SyncAllFromGame)
		if ok and type(res) == "number" then synced = res end
		if TransmuteCDStatusFrame and TransmuteCDStatusFrame:IsShown() then
			UpdateStatusFrame()
		end
		if synced > 0 then
			print(string.format(L("|cffffd154[转化CD]|r 已从游戏同步 %d 项正在冷却的技能。"), synced))
		else
			print(L("|cffffd154[转化CD]|r 游戏内没有检测到正在冷却的转化 / 研究（若刚使用过，请等冷却数据刷新后再点一次）。"))
		end
	end)

	local testBtn = CreateStyledButton(p, 130, 28, L("测试预警弹窗"), {
		bg = { 0.38, 0.27, 0.08, 0.94 },
		hover = { 0.54, 0.38, 0.12, 1.0 },
		bd = { 0.96, 0.76, 0.26, 0.88 },
		txt = { 1.0, 0.93, 0.74 },
		fontSize = 11,
	})
	testBtn:SetPoint("LEFT", syncBtn, "RIGHT", 10, 0)
	testBtn.tooltipText = L("立即预览 2 分钟预警弹窗并试听音效")
	testBtn:SetScript("OnClick", function()
		PlayAlertSound("warning")
		ShowAlertPopup(GetCharKey(), "research", "pre", 119)
	end)

	local tip = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	tip:SetPoint("TOPLEFT", p, "TOPLEFT", 20, -292)
	tip:SetWidth(500)
	tip:SetJustifyH("LEFT")
	tip:SetTextColor(0.58, 0.62, 0.70)
	tip:SetText(L("面板隐藏后，可随时用以下方式重新打开：\n· 点击小地图旁的插件图标（可在上面关闭显示）\n· ESC → 插件 → TransmuteCD → 点「显示主面板」\n· 点击小地图「插件收纳」里的 TransmuteCD 图标\n· 输入 /tcd 或 /tcd options"))

	local ver = p:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	ver:SetPoint("BOTTOMLEFT", p, "BOTTOMLEFT", 18, 14)
	ver:SetTextColor(0.48, 0.52, 0.60)
	ver:SetText(string.format(L("版本 %s · /tcd help 查看全部命令"), ADDON_VERSION))

	RefreshOptionsPanel()
	return p
end

RefreshOptionsPanel = function()
	local p = optionsPanel
	if not p then return end
	local s = GetSettings()
	if p.frameBtn then
		p.frameBtn.label:SetText((TransmuteCDStatusFrame and TransmuteCDStatusFrame:IsShown()) and L("隐藏主面板") or L("显示主面板"))
	end
	SetCheckState(p.minimapChk, s.minimapButton ~= false)
	SetCheckState(p.showOnLoginChk, s.showOnLogin ~= false)
	SetCheckState(p.soundChk, s.soundEnabled)
	SetCheckState(p.buffChk, s.buffAlertEnabled == true)
end

OpenOptionsPanel = function()
	local p = CreateOptionsPanel()
	RefreshOptionsPanel()
	if optionsCategory and Settings and Settings.OpenToCategory then
		local id = optionsCategory.ID
		if not id and optionsCategory.GetID then
			local ok, v = pcall(optionsCategory.GetID, optionsCategory)
			if ok then id = v end
		end
		if id then
			local ok = pcall(Settings.OpenToCategory, id)
			if ok then return end
		end
	end
	if InterfaceOptionsFrame_OpenToCategory then
		pcall(InterfaceOptionsFrame_OpenToCategory, p)
		pcall(InterfaceOptionsFrame_OpenToCategory, p)
		return
	end
	if Settings and Settings.OpenToCategory and optionsCategory then
		local ok = pcall(Settings.OpenToCategory, optionsCategory)
		if ok then return end
	end
	-- 实在打不开设置页，退回主面板，至少不让按钮失效
	ToggleFrame()
end

local function RegisterOptionsPanel()
	local p = CreateOptionsPanel()
	-- 现代客户端（10.0+ / 无限服 16001）：Settings API
	if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
		local ok, category = pcall(Settings.RegisterCanvasLayoutCategory, p, "TransmuteCD")
		if ok and category then
			pcall(Settings.RegisterAddOnCategory, category)
			optionsCategory = category
			return
		end
	end
	-- 旧客户端兜底
	if InterfaceOptions_AddCategory then
		pcall(InterfaceOptions_AddCategory, p)
	end
end

-- ---- 小地图「插件收纳」（Addon Compartment，TOC 里 AddonCompartmentFunc 指向这里） ----
-- 必须全局函数，名字与 TOC 中声明完全一致
_G.TransmuteCD_OnAddonCompartmentClick = function(addonName, button)
	if button == "RightButton" then
		if OpenOptionsPanel then OpenOptionsPanel() end
	else
		ToggleFrame()
	end
end

_G.TransmuteCD_OnAddonCompartmentEnter = function(addonName)
	if not GameTooltip then return end
	local owner = AddonCompartmentFrame or UIParent
	local ok = pcall(GameTooltip.SetOwner, GameTooltip, owner, "ANCHOR_BOTTOMLEFT")
	if not ok then pcall(GameTooltip.SetOwner, GameTooltip, UIParent, "ANCHOR_CURSOR") end
	BuildCDTooltip(GameTooltip)
	GameTooltip:AddLine(" ")
	GameTooltip:AddLine(L("左键：显示/隐藏主面板 · 右键：设置"), 0.62, 0.88, 1.0)
	GameTooltip:Show()
end

_G.TransmuteCD_OnAddonCompartmentLeave = function(addonName)
	if GameTooltip then GameTooltip:Hide() end
end

-- ===================== 小地图图标（LibDataBroker，给 Titan Panel / 巧克力条等用） =====================
local function SetupBroker()
	local LDB = LibStub and LibStub("LibDataBroker-1.1", true)
	if not LDB then return end
	LDB:NewDataObject(ADDON_NAME, {
		type = "data source",
		icon = "Interface\\Icons\\INV_Misc_StoneTablet_05",
		text = L("转化CD"),
		OnClick = function(_, button)
			if button == "RightButton" then
				if OpenOptionsPanel then OpenOptionsPanel() end
			else
				ToggleFrame()
			end
		end,
		OnTooltipShow = function(tt)
			BuildCDTooltip(tt)
			tt:AddLine(" ")
			tt:AddLine(L("左键打开状态面板 · /tcd help 查看命令"), 0.65, 0.72, 0.82)
		end,
	})
end

-- ===================== 事件注册与主循环 =====================
local eventFrame = CreateFrame("Frame", nil, UIParent)
ns.failedEvents = {}
-- 个别客户端 / 拦截类插件会把某些事件判成「受保护」，注册失败会抛
-- ADDON_ACTION_FORBIDDEN 并中断整个文件（插件完全不加载）。逐个 pcall，失败只跳过该事件。
local function SafeRegister(frame, event)
	if type(event) ~= "string" or type(frame.RegisterEvent) ~= "function" then return false end
	local ok = pcall(frame.RegisterEvent, frame, event)
	if not ok then table.insert(ns.failedEvents, event) end
	return ok
end

for _, ev in ipairs({
	"ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "CHAT_MSG_SYSTEM",
	"UNIT_SPELLCAST_SUCCEEDED", "SPELL_UPDATE_COOLDOWN",
	"SKILL_LINES_CHANGED", "SPELLS_CHANGED", "BAG_UPDATE_DELAYED", "PLAYER_TALENT_UPDATE",
	"COMBAT_LOG_EVENT_UNFILTERED",
}) do
	SafeRegister(eventFrame, ev)
end

local loginPrepAnnounced = false
local function AnnounceLoginPrep()
	if loginPrepAnnounced or not ns.PrepAdvisor then return end
	loginPrepAnnounced = true
	local ok, res = pcall(ns.PrepAdvisor.Evaluate)
	if ok and res and res.missingSummary and #res.missingSummary > 0 then
		local preview = {}
		for i = 1, math.min(5, #res.missingSummary) do
			table.insert(preview, res.missingSummary[i])
		end
		local tail = (#res.missingSummary > 5) and (L(" 等") .. #res.missingSummary .. L("项")) or ""
		print(string.format(L("|cff34eb7a[出门备品]|r %s(Lv.%d) 缺少：%s%s（输入 /tcd prep 查看性价比Top3）"),
			res.classLabel, res.level, table.concat(preview, L("、")), tail))
	end
end

local initialized = false
local function Init()
	if initialized then return end
	initialized = true
	pcall(DeduplicateDB)
	pcall(UpdatePlayerSkills)
	pcall(RefreshCombatBuffCaches)
	pcall(CreateStatusFrame)
	pcall(CreateAlertPopup)
	pcall(SetupBroker)
	pcall(RegisterOptionsPanel)
	pcall(UpdateMinimapButtonVisibility)
	pcall(CleanInvalidData)
	pcall(SyncAllFromGame)
	pcall(CheckReminders)
	pcall(CheckAmmoAlert)
	if TransmuteCDStatusFrame and TransmuteCDStatusFrame:IsShown() then
		UpdateStatusFrame()
	end
	if C_Timer and C_Timer.After then
		C_Timer.After(3, AnnounceLoginPrep)
		-- 登录瞬间专业/冷却数据可能还没下发：补几次同步，保证「已有CD」能自动读出来
		for _, delay in ipairs({ 1, 3, 6, 12 }) do
			C_Timer.After(delay, function()
				pcall(UpdatePlayerSkills)
				pcall(RefreshCombatBuffCaches)
				pcall(SyncAllFromGame)
				if TransmuteCDStatusFrame and TransmuteCDStatusFrame:IsShown() then
					UpdateStatusFrame()
				end
			end)
		end
	end
end

eventFrame:SetScript("OnEvent", function(self, event, ...)
	if event == "ADDON_LOADED" then
		local name = ...
		if name == ADDON_NAME then
			TransmuteCDDB = TransmuteCDDB or {}
			if IsLoggedIn and IsLoggedIn() then
				Init()
			end
		end
	elseif event == "PLAYER_LOGIN" or event == "PLAYER_ENTERING_WORLD" then
		Init()
		-- 每次进入世界后再次检测专业与合并重复角色记录
		pcall(DeduplicateDB)
		pcall(UpdatePlayerSkills)
		pcall(RefreshCombatBuffCaches)
		pcall(SyncAllFromGame)
		if TransmuteCDStatusFrame and TransmuteCDStatusFrame:IsShown() then
			UpdateStatusFrame()
		end
	elseif event == "SKILL_LINES_CHANGED" or event == "SPELLS_CHANGED" then
		pcall(UpdatePlayerSkills)
		pcall(RefreshCombatBuffCaches)
		if TransmuteCDStatusFrame and TransmuteCDStatusFrame:IsShown() then
			UpdateStatusFrame()
		end
	elseif event == "BAG_UPDATE_DELAYED" or event == "PLAYER_TALENT_UPDATE" then
		pcall(RefreshCombatBuffCaches)
		pcall(CheckAmmoAlert)
		if TransmuteCDStatusFrame and TransmuteCDStatusFrame:IsShown() and TransmuteCDStatusFrame.activeTab == "prep" then
			UpdateStatusFrame()
		end
	elseif event == "COMBAT_LOG_EVENT_UNFILTERED" then
		if IsPlayerInCombatSafe() then pcall(OnCombatBuffCombatLog) end
	elseif event == "CHAT_MSG_SYSTEM" then
		OnChatMessage(self, event, ...)
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		local unit, _, spellID = ...
		if not IsSecretValue(unit) and not IsSecretValue(spellID) and unit == "player" then
			local cdType = SPELL_TO_TYPE[spellID]
			if cdType then RecordCD(cdType) end
			-- 战斗中成功施放增益技能：立即把影子状态记为「有」（战斗日志不可用时也能停报）
			if type(spellID) == "number" and BUFF_RULE_IDS[spellID] then
				HandleCombatBuffAuraEvent(true, spellID)
			end
		end
	elseif event == "SPELL_UPDATE_COOLDOWN" then
		SyncAllFromGame()
	end

	if not self._timerSet then
		self._timerSet = true
		self._syncTimer = 0
		self:SetScript("OnUpdate", function(_, elapsed)
			self.timer = (self.timer or 0) + elapsed
			if self.timer >= 1 then
				self.timer = 0
				CheckReminders()
				CheckCombatBuffAlerts()
				if TransmuteCDStatusFrame and TransmuteCDStatusFrame:IsShown() then
					UpdateStatusFrame()
				end
				if TransmuteCDAlertPopup and TransmuteCDAlertPopup:IsShown() then
					UpdateAlertPopup()
				end
			end
			self._syncTimer = self._syncTimer + elapsed
			if self._syncTimer >= 30 then
				self._syncTimer = 0
				SyncAllFromGame()
			end
		end)
	end
end)

-- 兜底延迟初始化
local bootFrame = CreateFrame("Frame")
bootFrame.elapsed = 0
bootFrame:SetScript("OnUpdate", function(self, dt)
	if initialized then
		self:SetScript("OnUpdate", nil)
		return
	end
	self.elapsed = self.elapsed + dt
	if self.elapsed >= 1 then
		Init()
		self:SetScript("OnUpdate", nil)
	end
end)
