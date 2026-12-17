-- Run from the addon folder: lua tests/core_test.lua (Lua 5.1, like the game)
if not bit then -- plain Lua has no bit library
	local function each(test)
		return function(a, b)
			local out = 0
			for i = 0, 31 do
				if test(math.floor(a / 2 ^ i) % 2 + math.floor(b / 2 ^ i) % 2) then out = out + 2 ^ i end
			end
			return out
		end
	end
	bit = { band = each(function(n) return n == 2 end), bxor = each(function(n) return n == 1 end) }
end
local now, money, msgs, dialog = 0, 1000000, {}, nil
local hooks, inbox, invoice, subject, deposit, canReply = {}, {}, {}, {}, {}, {}
local reward = 0
GetRewardMoney = function() return reward end
COD_PAYMENT = "COD Payment: %s"
GetBuybackItemInfo = function() return "Sword", 1, 150, 1 end
local bankLog, queries = {}, 0
GetNumGuildBankMoneyTransactions = function() return #bankLog end
GetGuildBankMoneyTransaction = function(i) local e = bankLog[i] return e[1], e[2], e[3], 0, 0, 0, e[4] end
QueryGuildBankLog = function(tab) assert(tab == 9) queries = queries + 1 end
MAX_GUILDBANK_TABS = 8
DepositGuildBankMoney = function(amount) money = money - amount end
GuildBankFrame = { IsShown = function() return true end }
local serverTime = 255
GetServerTime = function() return serverTime end
date = os.date
wipe = function(t) for k in pairs(t) do t[k] = nil end end
local leader, roster = false, {}
IsGuildLeader = function() return leader end
GetNumGuildMembers = function() return #roster end
GetGuildRosterInfo = function(i) return roster[i][1], "rank", roster[i][2], roster[i][3], nil, nil, nil, nil, true end
strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
local tradeWith = {}
UnitName = function(unit) if unit == "NPC" then return unpack(tradeWith) end return "Jo", "Smith" end
local myRank = 3
GetGuildInfo = function() return "Guild", "r", myRank end
GetNormalizedRealmName = function() return "Realm" end
GetMoney = function() return money end
GetTime = function() return now end
GetMoneyString = tostring
IsInGuild = function() return true end
hooksecurefunc = function(a, b, c)
	if type(a) == "table" then hooks[b] = c else hooks[a] = b end
end
WithdrawGuildBankMoney = function() end
C_Bank = { WithdrawMoney = function() end }
local sender = {}
GetInboxHeaderInfo = function(i) return nil, nil, sender[i], subject[i] or "y", inbox[i], 0, 1, 0, 1, nil, nil, canReply[i] end
GetInboxInvoiceInfo = function(i) return invoice[i], "item", "buyer", 1, 1, deposit[i] end
local tradeMoney = 0
GetTargetTradeMoney = function() return tradeMoney end
GetPlayerTradeMoney = function() return 0 end
C_GuildInfo = { GuildRoster = function() end }
C_ChatInfo = {
	RegisterAddonMessagePrefix = function() end,
	SendAddonMessage = function(_, text) msgs[#msgs + 1] = text return 0 end,
}
Enum = { SendAddonMessageResult = { Success = 0 }, PlayerInteractionType = { GuildBanker = 10, MailInfo = 17 } }
local tick
local drain, delayed
local lastDelay
C_Timer = {
	After = function(seconds, f)
		if seconds == 5 then return end -- retries: the tests call tick
		lastDelay = seconds
		if delayed then delayed[#delayed + 1] = f else f() end end,
	NewTicker = function(seconds, f) if seconds == 30 then tick = f else drain = f end end,
}
StaticPopupDialogs = {}
local popup
StaticPopup_Show = function(which, _, _, data) popup, dialog = which, data end
local fire
CreateFrame = function()
	return {
		RegisterEvent = function() end,
		SetScript = function(_, _, f) fire = function(...) f(nil, ...) end end,
	}
end

StoolTrackerDB = {
	["Guild-Realm"] = { rate = 0, collector = "", members = {
		["Jo Smith"] = { earned = 50, tax = 5, paid = 5 },
		["Al Bee"] = { earned = 7, tax = 7, paid = 7 },
	} },
	money = { ["Jo Smith"] = 999400 },
}
C_AddOns = { GetAddOnMetadata = function(name, field) assert(name == "StoolTracker" and field == "Version") return "0.5.9" end }
local printed = {}
print = function(text) printed[#printed + 1] = text end
local played, chatShown = 1000, true
RequestTimePlayed = function() fire("TIME_PLAYED_MSG", played, 10) end
NUM_CHAT_WINDOWS = 1
ChatFrame1 = {
	IsEventRegistered = function() return chatShown end,
	UnregisterEvent = function() chatShown = false end,
	RegisterEvent = function() chatShown = true end,
}
local repairCost = 0
GetRepairAllCost = function() return repairCost, true end
RepairAllItems = function() end
local ns = {}
local function trustAll() ns.PAYMENT_VERSION = "0" end -- most tests send payments without saying their version
assert(loadfile("Ed25519.lua"))("StoolTracker", ns)
assert(loadfile("Keys.lua"))("StoolTracker", ns)
assert(loadfile("Core.lua"))("StoolTracker", ns)
trustAll()
assert(not ns.NewCode(), "no key without randomness")
for i = 1, 200 do ns.Stir(i, math.random(), 0) end
fire("GUILD_ROSTER_UPDATE") -- before login: must not error
fire("PLAYER_LOGIN")
local guild = ns.Guild()
local function totals(name) return ns.Totals(guild.members[name]) end
local function earned() return (totals("Jo Smith")) end
local function owed(name)
	local _, tax, paid = totals(name or "Jo Smith")
	return tax - paid
end
assert(earned() == 50 and owed() == 5, "old data is kept, but self-reported payments are not")
assert(select(4, totals("Jo Smith")) == 600, "gold gained while the addon was off is flagged")
assert((totals("Al Bee")) == 7 and owed("Al Bee") == 7, "old rows of alts and other members still show")
fire("CHAT_MSG_ADDON", "StoolTracker", "T:a1:7:7:0:0", "GUILD", "Al Bee")
assert((totals("Al Bee")) == 7, "and aren't counted twice once resent")
guild.members["Al Bee"] = nil
guild.members["Jo Smith"] = nil -- start the rest from zero

-- settings: only the guild master's count, and only once the roster can prove it
local function receive(text, sender) fire("CHAT_MSG_ADDON", "StoolTracker", text, "GUILD", sender) end
receive("S:50:lqvac", "Thief-Guy")
receive("S:10:lqvac", "Boss-Man")
assert(guild.rate == 0, "nothing applies before the roster loads")
roster = { { "Thief Guy", 3 }, { "Boss-Man", 0 } }
fire("GUILD_ROSTER_UPDATE")
assert(guild.rate == 10)

local function gain(n) money = money + n fire("PLAYER_MONEY") end
gain(10000)
local me = guild.members["Jo Smith"]
assert(earned() == 10000 and owed() == 1000)

inbox[1] = 500 hooks.TakeInboxMoney(1) gain(500)
assert(earned() == 10000, "player mail is not income")
inbox[2], invoice[2] = 700, "seller" hooks.AutoLootMailItem(2) gain(700)
assert(earned() == 10700, "auction sale is income")
hooks.WithdrawGuildBankMoney(300) gain(300)
hooks.WithdrawMoney(2, 300) gain(300)
assert(earned() == 10700, "bank withdrawals are not income")
inbox[3], invoice[3], deposit[3] = 60, "seller", 60 hooks.TakeInboxMoney(3) gain(60)
assert(earned() == 10700, "a returned auction deposit is not income")
inbox[4], subject[4] = 80, "Outbid on Sword" hooks.TakeInboxMoney(4) gain(80)
assert(earned() == 10700, "an auction refund is not income")
hooks.BuybackItem(1) gain(-150)
fire("MERCHANT_SHOW") gain(100) gain(50) fire("MERCHANT_CLOSED") now = now + 2
assert(earned() == 10700 and me.credit == 0, "a buyback cancels that much vendor income")
hooks.BuybackItem(1) gain(-149) fire("MERCHANT_CLOSED") gain(-150)
assert(me.credit == 0, "other spending doesn't")
inbox[5], subject[5] = 40, "COD Payment: Sword" hooks.TakeInboxMoney(5) gain(40)
assert(earned() == 10740, "a COD payment is income")
inbox[6], invoice[6], deposit[6] = 20, "seller", 60 hooks.TakeInboxMoney(6) gain(20) gain(-40)
assert(earned() == 10740)
me.installs[StoolTrackerDB.install] = { earned = 10700, tax = 1070, untracked = 0 }
-- choosing what gets taxed
local function tax() return me.installs[StoolTrackerDB.install].tax end
local function taxes(kinds, act)
	local before, base = earned(), tax()
	receive("S:10:" .. kinds, "Boss-Man")
	act()
	now = now + 10
	return earned() - before, tax() - base
end
local function expectTax(kinds, e, x, act, why)
	local gotE, gotX = taxes(kinds, act)
	assert(gotE == e and gotX == x, why .. " " .. gotE .. " " .. gotX)
end
local function quest() reward = 100 hooks.GetQuestReward(1) gain(100) end
local function vendor() fire("MERCHANT_SHOW") gain(70) fire("MERCHANT_CLOSED") gain(30) end
local function loot() gain(100) end
local function auction() inbox[7], invoice[7] = 100, "seller" hooks.TakeInboxMoney(7) gain(100) end
local function cod() inbox[8], subject[8], canReply[8] = 100, "COD Payment: x", true hooks.TakeInboxMoney(8) gain(100) end
local function mail() inbox[9], canReply[9] = 100, true hooks.TakeInboxMoney(9) gain(100) end
local function guildMail() inbox[11], canReply[11], sender[11] = 100, true, "Thief-Guy" hooks.TakeInboxMoney(11) gain(100) end
local function outbid() inbox[10] = 100 hooks.TakeInboxMoney(10) gain(100) end
local function guildTrade() tradeWith = { "Thief", "Guy" } tradeMoney = 100 fire("TRADE_SHOW") fire("TRADE_ACCEPT_UPDATE", 1, 1) fire("TRADE_CLOSED") gain(100) tradeWith = {} end
local function trade() tradeWith = { "Some", "Stranger" } tradeMoney = 100 fire("TRADE_SHOW") fire("TRADE_ACCEPT_UPDATE", 1, 1) fire("TRADE_CLOSED") gain(100) end
for kind, act in pairs({ q = quest, v = vendor, l = loot, a = auction, c = cod }) do
	expectTax(kind, 100, 10, act, kind .. " taxed")
	expectTax(("lqvac"):gsub(kind, "") .. "mt", 100, 0, act, kind .. " not taxed but earned")
end
for kind, act in pairs({ m = mail, t = trade, g = guildMail, r = guildTrade }) do
	expectTax(kind, 100, 10, act, kind .. " taxed")
	expectTax("lqvac", 0, 0, act, kind .. " not taxed is a transfer")
end
expectTax("g", 0, 0, mail, "outside mail is separate")
expectTax("m", 0, 0, guildMail, "guild mail is separate")
expectTax("t", 0, 0, guildTrade, "trades with guild members are separate")
expectTax("r", 0, 0, trade, "from others too")
sender[9] = "Stranger"
expectTax("g", 0, 0, mail, "outside mail with a sender")
expectTax("lqvacgmrt", 0, 0, outbid, "auction refunds never")
expectTax("lqvacgmt", 0, 0, function() hooks.WithdrawGuildBankMoney(100) gain(100) end, "bank never")
expectTax("", 0, 0, function() hooks.BuybackItem(1) gain(-150) end, "buyback")
expectTax("lv", 100, 10, loot, "buyback credit isn't spent on loot")
assert(me.credit == 150) me.credit = 0
expectTax("a", 200, 10, function()
	inbox[7], invoice[7] = 100, "seller" reward = 100
	hooks.GetQuestReward(1) hooks.TakeInboxMoney(7) gain(100) gain(100)
end, "two at once")
receive("S:10:v", "Thief-Guy")
assert(guild.kinds == "a", "only the guild master's selection counts")
receive("S:10:lqvac", "Boss-Man")
me.installs[StoolTrackerDB.install] = { earned = 10700, tax = 1070, untracked = 0 }
tradeMoney = 400
fire("TRADE_SHOW") fire("TRADE_ACCEPT_UPDATE", 1, 1) fire("TRADE_CLOSED") gain(400)
assert(earned() == 10700, "trade is not income")
fire("TRADE_SHOW") fire("TRADE_ACCEPT_UPDATE", 1, 1) gain(400) fire("TRADE_CLOSED")
gain(100)
assert(earned() == 10800, "trade gold arriving before close is excluded exactly once")
hooks.WithdrawGuildBankMoney(50) now = now + 10 gain(50)
assert(earned() == 10850, "stale exclusion expires")

-- paying: depositing only stops the prompt, the guild master confirms
local function openBank() dialog = nil fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 10) end
fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 17)
assert(not dialog, "no prompt at the mailbox")
openBank()
assert(dialog.amount == 1085 and queries == 0)
StaticPopupDialogs.STOOLTRACKER_PAY.OnAccept(nil, dialog)
hooks.DepositGuildBankMoney(1085)
fire("PLAYER_MONEY")
assert(me.sent == 1085 and owed() == 1085, "depositing alone doesn't clear the debt")
assert(ns.Pending(me) == 1085, "it shows as pending")
assert(msgs[#msgs]:find(":1085$"), "and is announced at once")
openBank()
assert(not dialog, "but doesn't ask twice")
me.sent = 586 openBank()
assert(not dialog, "no prompt below 5 silver")
me.sent = 585 openBank()
assert(dialog.amount == 500, "prompts from 5 silver")
me.sent = 1085

local install = StoolTrackerDB.install
receive("P:Jo Smith:ba:1085", "Thief Guy")
assert(owed() == 1085, "members can't confirm payments")
receive("P:Jo Smith:ba:1085", "Boss-Man")
assert(owed() == 0 and ns.Pending(me) == 0, "the guild master can")
receive("P:Jo Smith:ba:5", "Boss Man")
assert(owed() == 0, "confirmed payments never shrink")

tick()
if msgs[#msgs]:find("^J:") then table.remove(msgs) end -- no history came, so it asks again
assert(msgs[#msgs] == "T:" .. install .. ":10850:1085:0:1085", msgs[#msgs])
local count = #msgs
tick()
assert(#msgs == count, "unchanged totals are not resent")

-- totals can't be lowered by editing or wiping saved data
receive("T:a1:500:50:0:0", "Al-Bee")
receive("T:a1:5:4:0:0", "Al-Bee")
assert((totals("Al Bee")) == 500 and owed("Al Bee") == 50, "an edited file can't lower totals")
receive("T:a1:500:50:0:30", "Al-Bee")
assert(owed("Al Bee") == 50 and ns.Pending(guild.members["Al Bee"]) == 30, "others see it pending, still owed")
receive("T:a1:500:50:0:99999", "Al-Bee")
assert(ns.Pending(guild.members["Al Bee"]) == 99999 and owed("Al Bee") == 50, "paying ahead shows as pending, but a claim never lowers the debt")
receive("T:a1:500:50:0:40", "Al-Bee")
receive("T:b2:100:10:0:40", "Al-Bee")
assert((totals("Al Bee")) == 600 and owed("Al Bee") == 60, "a wiped file adds to the old totals")
receive("T:a1:500:50:0:40", "Al-Bee")
assert((totals("Al Bee")) == 600, "repeats don't add up")
fire("CHAT_MSG_ADDON", "StoolTracker", "T:a1:900:900:0:0", "WHISPER", "Al-Bee")
receive("junk", "Al-Bee")
receive("5:4:3", "Al-Bee")
receive("E:Al Bee:a1:900:900:0", "Thief Guy")
receive("T:" .. install .. ":99999:9999:0:0", "Jo-Smith")
assert((totals("Al Bee")) == 600 and earned() == 10850)
receive("E:Jo Smith:dead:200:20:0", "Boss Man")
assert(earned() == 11050 and owed() == 20, "a bookkeeper restores what a wiped file lost")

count = #msgs
receive("?", "Al Bee") tick()
assert(#msgs == count + 4, "a plain member answers only with its own totals, month, sources and version")

-- as the guild master
bankLog = { { "deposit", "Zed-Old", 9, 1 } }
fire("GUILDBANKLOG_UPDATE")
assert(not guild.bankLog, "members never confirm from the log")
leader = true
receive("?", "Al Bee") tick()
local sentRecords = 0
for i = count + 2, #msgs do
	if msgs[i]:find("^E:Al Bee:") then sentRecords = sentRecords + 1 end
end
assert(sentRecords == 2, "the guild master sends back every known record")

openBank()
assert(queries == 1)
fire("GUILDBANKLOG_UPDATE")
assert(owed("Al Bee") == 60, "deposits from before the first visit don't count")
bankLog = { { "deposit", "Zed-Old", 9, 2 }, { "withdraw", "Zed-Old", 500, 1 }, { "deposit", "Al-Bee", 40, 0 } }
fire("GUILDBANKLOG_UPDATE")
assert(owed("Al Bee") == 20, "a new deposit counts, someone else's withdrawal doesn't")
assert(ns.Pending(guild.members["Al Bee"]) == 0, "and is no longer pending")
assert(("|" .. table.concat(msgs, "|")):find("|P:Al Bee:ba:", 1, true), "and is announced")
fire("GUILDBANKLOG_UPDATE")
assert(owed("Al Bee") == 20, "only once")
bankLog = { { "deposit", "Al Bee", 5, 0 }, { "deposit", "Al-Bee", 40, 1 }, { "withdraw", "Zed-Old", 500, 2 } }
fire("GUILDBANKLOG_UPDATE")
assert(owed("Al Bee") == 15, "newest-first logs work, and old entries may scroll off")
bankLog = { { "deposit", nil, 5, 0 } }
fire("GUILDBANKLOG_UPDATE")
assert(owed("Al Bee") == 15, "waits for names to load")
bankLog = {}
fire("GUILDBANKLOG_UPDATE")
bankLog = { { "withdraw", "Zed-Old", 500, 2 }, { "deposit", "Al-Bee", 40, 1 }, { "deposit", "Al Bee", 5, 0 } }
fire("GUILDBANKLOG_UPDATE")
assert(owed("Al Bee") == 15, "an unloaded log doesn't reset what was seen")
bankLog[4] = { "deposit", "Al-Bee", 100, 0 }
fire("GUILDBANKLOG_UPDATE")
assert(owed("Al Bee") == -85, "paying ahead makes the debt negative once confirmed")
receive("T:a1:1500:150:0:145", "Al-Bee")
assert(owed("Al Bee") == 15, "and later tax uses it up")
leader, count = false, #msgs

receive("S:99:lqvac", "Thief-Guy")
assert(guild.rate == 10, "members can't change the tax")
for _, bad in ipairs({ "S:101:lqvac", "S:-1:lqvac", "S::lqvac", "S:abc:lqvac" }) do
	receive(bad, "Boss Man")
	assert(guild.rate == 10, bad)
end
receive("S:7.5:lqvac", "Boss Man")
assert(guild.rate == 7.5)
tick()

assert(ns.SaveSettings("20", "lq") and guild.rate == 7.5, "only the guild master can save")
leader = true
assert(ns.SaveSettings("1e1", "lq") and ns.SaveSettings("", "lq") and ns.SaveSettings("5%", "lq"))
assert(ns.SaveSettings("12.5", "lq") == nil and guild.rate == 12.5 and ns.Taxes(guild, "q") and not ns.Taxes(guild, "v"))
assert(msgs[#msgs - 3] == "S:12.5:lq" and msgs[#msgs - 2] == "R:1" and msgs[#msgs - 1]:find("^K:1:") and msgs[#msgs]:find("^G:%d+:12.5:lq:1:0::"), "saving sends at once: " .. msgs[#msgs])
assert(popup == "STOOLTRACKER_CODE" and ns.ParseCode(guild.code:lower()) == guild.code, "a new key shows its code")
count = #msgs
receive("?", "New Guy") tick()
assert(msgs[count + 1] == "N:0.5.9" and msgs[count + 2] == "S:12.5:lq", "guild master answers requests")
leader, count = false, #msgs
receive("?", "New Guy") tick()
assert(#msgs == count + 6 and not table.concat(msgs, "|", count + 1):find("S:"), "members answer with totals and pass the settings on")
leader, guild.configured, count = true, nil, #msgs
receive("?", "New Guy") tick()
assert(not table.concat(msgs, "|", count + 1):find("[SR]:%d"), "defaults are never broadcast")

-- approving by hand: guild master only
leader, myRank = false, 1
roster = { { "Boss-Man", 0 }, { "Off-Icer", 1 }, { "Thief-Guy", 3 }, { "Cy-Dee", 3 }, { "Jo-Smith", 1 } }
receive("T:c1:1000:500:0:300", "Cy-Dee")
local cy = guild.members["Cy Dee"]
receive("P:Cy Dee:ba:300", "Thief-Guy")
receive("P:Cy Dee:ba:300", "Cy-Dee")
assert(owed("Cy Dee") == 500, "members can't approve")
ns.Approve("Cy Dee", 300)
assert(owed("Cy Dee") == 500, "nor can officers, by hand")
leader = true
ns.Approve("Cy Dee", 300)
assert(owed("Cy Dee") == 200 and ns.Pending(cy) == 0)
assert(msgs[#msgs] == "P:Cy Dee:ba:300", "an approval is announced at once")
ns.Approve("Cy Dee", 300)
assert(owed("Cy Dee") == 200, "approving twice counts once")
leader = false
receive("T:f1:100:50:0:50", "Off-Icer")
receive("T:f1:100:50:0:50", "Cy-Alt")
receive("P:Off Icer:ba:50", "Off-Icer")
receive("P:Cy Alt:ba:50", "Off-Icer")
assert(owed("Off Icer") == 0 and owed("Cy Alt") == 0, "officers confirm their own characters too")
receive("P:Cy Dee:ba:310", "Off-Icer")
assert(owed("Cy Dee") == 190, "another officer's approval counts")

-- officers confirm from the log like the guild master, their own deposits too
guild.bankLog = nil
bankLog = { { "deposit", "Cy-Dee", 1, 1 } }
fire("GUILDBANKLOG_UPDATE")
queries = 0
openBank()
assert(queries == 1, "officers read the log too")
bankLog[2], bankLog[3] = { "deposit", "Cy-Dee", 20, 0 }, { "deposit", "Jo-Smith", 20, 0 }
local mine = select(3, totals("Jo Smith"))
fire("GUILDBANKLOG_UPDATE")
assert(owed("Cy Dee") == 190 and select(3, totals("Jo Smith")) == mine, "our reads never add to what others confirmed")
receive("P:Cy Dee:ba:330", "Off-Icer")
assert(owed("Cy Dee") == 170, "two readers of the same deposit count it once")
receive("P:Cy Dee:ba:360", "Off-Icer") -- read a deposit of 30 before we did
bankLog[4] = { "deposit", "Cy-Dee", 30, 0 }
fire("GUILDBANKLOG_UPDATE")
assert(owed("Cy Dee") == 140, "in either order")
myRank, guild.bankLog = 3, nil
fire("GUILDBANKLOG_UPDATE")
assert(not guild.bankLog, "members don't")

-- the guild master chooses which ranks confirm
receive("T:c1:1000:500:0:0", "Cy-Dee")
local before = owed("Cy Dee")
receive("R:13", "Off-Icer")
receive("P:Cy Dee:ba:361", "Thief-Guy")
assert(owed("Cy Dee") == before, "only the guild master can choose")
receive("R:13", "Boss-Man")
local rate, kinds = guild.rate, guild.kinds
receive("P:Cy Dee:ba:361", "Thief-Guy")
assert(owed("Cy Dee") == before - 1 and guild.rate == rate and guild.kinds == kinds, "a chosen rank confirms")
queries = 0
openBank()
assert(queries == 1, "and reads the log")
receive("R:", "Boss-Man")
receive("P:Cy Dee:ba:400", "Off-Icer")
openBank()
assert(owed("Cy Dee") == before - 1 and queries == 1, "a rank taken off doesn't")
receive("P:Cy Dee:ba:362", "Boss-Man")
assert(owed("Cy Dee") == before - 2, "the guild master always confirms")
receive("R:1x", "Boss-Man")
assert(guild.ranks == "")
for _, rank in ipairs({ 10, 2, math.huge }) do assert(not ns.Confirms({ ranks = "1" }, rank)) end
roster = {}
receive("R:2", "Boss-Man")
receive("S:3:l", "Boss-Man")
assert(guild.ranks == "", "waits for the roster")
roster = { { "Boss-Man", 0 }, { "Off-Icer", 1 }, { "Thief-Guy", 3 }, { "Cy-Dee", 3 }, { "Jo-Smith", 1 } }
fire("GUILD_ROSTER_UPDATE")
assert(guild.ranks == "2" and guild.rate == 3 and guild.kinds == "l", "both settings messages survive the wait")
receive("R:1", "Boss-Man")

-- approvals and the guild master's log agree
leader = true
local function read(...)
	openBank()
	bankLog = { ... }
	fire("GUILDBANKLOG_UPDATE")
end
local function dep(n) return { "deposit", "Cy-Dee", n, 0 } end
guild.bankLog, cy.payments, cy.base, cy.sentBase, cy.sent = nil, {}, nil, nil, 100
read(dep(100))
assert(select(3, totals("Cy Dee")) == 100, "a reported deposit from before the first read counts")
cy.payments, cy.base = {}, 0
fire("GUILDBANKLOG_UPDATE")
assert(select(3, totals("Cy Dee")) == 100, "also when an earlier version's read skipped it")
fire("GUILDBANKLOG_UPDATE")
assert(select(3, totals("Cy Dee")) == 100, "once")
cy.sent = 170 -- a new deposit of 70
read(dep(100), dep(70))
assert(select(3, totals("Cy Dee")) == 170, "approved old deposit plus new one from the log")
cy.sent = 200
ns.Approve("Cy Dee", 200)
fire("GUILDBANKLOG_UPDATE") -- the log hasn't got it yet
read(dep(100), dep(70), dep(30))
assert(select(3, totals("Cy Dee")) == 200, "approved by hand and found in the log counts once")
openBank()
cy.sent = 235 -- reported after the query, so the answer may miss it
bankLog[4] = { "withdraw", "Al-Bee", 1, 0 }
fire("GUILDBANKLOG_UPDATE")
receive("P:Cy Dee:ba:235", "Off-Icer")
read(dep(100), dep(70), dep(30), bankLog[4], dep(35))
assert(select(3, totals("Cy Dee")) == 235, "a report that arrives after the query counts once")
wipe(msgs)
receive("?", "Off-Icer") tick()
local all = table.concat(msgs, "|")
assert((all:find("P:Cy Dee:ba:") or all:find("Q:.*Cy Dee=")) and not all:find("E:Cy Dee"), "approvers get everyone's payments")
wipe(msgs)
receive("?", "Thief-Guy") tick()
assert(not table.concat(msgs, "|"):find("P:Cy Dee"), "members only their own")

-- grouping: only characters that named each other, also through one that named both
roster = { { "Alt-A", 4, 60 }, { "Main-A", 2, 10 }, { "Mid-A", 4, 70 }, { "Solo-B", 0, 1 } }
local function row(tax, paid, sent, ...)
	local alts = {}
	for _, alt in ipairs({ ... }) do alts[alt] = true end
	return { installs = { a1 = { earned = 100, tax = tax, untracked = 0 } }, payments = { ba = paid }, sent = sent, alts = alts }
end
local groups = ns.Groups({ members = {
	["Alt A"] = row(1, 4, 6, "Mid A"), ["Mid A"] = row(1, 0, 0, "Alt A", "Main A", "Solo B"),
	["Main A"] = row(5, 0, 1, "Mid A", "Gone A"), ["Gone A"] = row(0, 0, 0, "Main A"),
	["Solo B"] = row(1, 0, 0), ["Fake C"] = row(9, 0, 0, "Main A", "Solo B"), ["Old D"] = { earned = 5, tax = 2 },
} })
local names = {}
for i, group in ipairs(groups) do
	names[i] = {}
	for j, entry in ipairs(group) do names[i][j] = entry.name end
	names[i] = table.concat(names[i], ",")
end
assert(table.concat(names, "|") == "Fake C|Main A,Mid A,Alt A,Gone A|Old D|Solo B", table.concat(names, "|"))
local account = groups[2]
assert(account.tax == 7 and account.paid == 4 and account.owed == 3 and account.pending == 3, "the account's bill")
assert(account[1].tax == 5 and account[2].tax == 1 and account[3].earned == 100, "each character keeps its own earnings and tax")

-- any character pays the account's bill, and nobody else's
leader, myRank = false, 3
guild.members = {
	["Jo Smith"] = row(500, 0, 0), ["Jo Alt"] = row(4000, 0, 1500), ["Cy Dee"] = row(90000, 0, 0),
}
StoolTrackerDB.money["Jo Alt"], StoolTrackerDB.money["Other Guild"] = 1, 1
wipe(msgs)
receive("A:Jo Smith,Jo Alt,", "Cy-Dee")
receive("?", "Cy-Dee") tick()
assert(table.concat(msgs, "|"):find("A:Jo Alt,|", 1, true) or msgs[#msgs] == "A:Jo Alt,", "names only characters in this guild")
openBank()
assert(dialog.amount == 3000, "the account's bill less what is pending: " .. tostring(dialog and dialog.amount))
receive("A:Cy Alt,", "Cy-Dee") receive("T:c9:10:1:0:0", "Cy-Alt") receive("A:Cy Dee,", "Cy-Alt")
local linked
for _, group in ipairs(ns.Groups(guild)) do
	if #group == 2 and group[1].name:find("^Cy") and group[2].name:find("^Cy") then linked = true end
end
assert(linked, "others' characters link through messages")


-- monthly history
-- month starts at midnight Pacific: epoch seconds computed outside Lua, then the running month from then on
for _, start in ipairs({
	{ 1796112000, 2026 * 12 + 11 }, -- 2026-12-01 08:00 UTC
	{ 1798790400, 2027 * 12 }, -- 2027-01-01 08:00 UTC
	{ 1803888000, 2027 * 12 + 2 }, -- 2027-03-01 08:00 UTC
	{ 1806562800, 2027 * 12 + 3 }, -- 2027-04-01 07:00 UTC
	{ 1825052400, 2027 * 12 + 10 }, -- 2027-11-01 07:00 UTC
}) do
	serverTime = start[1] - 1
	assert(ns.Month() == start[2] - 1, start[1])
	serverTime = start[1]
	assert(ns.Month() == start[2], start[1])
end
local function at(y, m) serverTime = os.time({ year = y, month = m, day = 15, hour = 12 }) end
at(2026, 11)
local nov = ns.Month()
assert(nov == 2026 * 12 + 10)
StoolTrackerDB.money = { ["Jo Smith"] = money }
roster = { { "Boss-Man", 0 }, { "Jo-Smith", 3 }, { "Cy-Dee", 3 } }
guild.members = { ["Jo Smith"] = { installs = { [StoolTrackerDB.install] = { earned = 1000, tax = 100, untracked = 0 } }, payments = {}, sent = 0 } }
receive("S:10:lqvac", "Boss-Man")
now = now + 10
local function bill(month) return ns.Groups(guild, month)[1] end
gain(1000)
assert(bill().owed == 200 and bill().overdue == 0, "older gold joins the first month")
assert(bill(nov).tax == 200 and bill(nov)[1].earned == 2000 and bill(nov)[1].tax == 200 and bill(nov + 1)[1].tax == 0)
at(2026, 12)
assert(bill().overdue == 200 and bill(nov).overdue == 200 and bill(nov + 1).tax == 0, "unpaid tax is overdue next month")
gain(500)
assert(bill().owed == 250 and bill().overdue == 200 and bill(nov + 1).owed == 50 and bill(nov + 1).overdue == 0)
receive("P:Jo Smith:ba:150", "Boss-Man")
assert(bill().overdue == 50 and bill(nov).paid == 150 and bill(nov + 1).paid == 0, "payments cover the oldest month first")
receive("P:Jo Smith:ba:220", "Boss-Man")
assert(bill().overdue == 0 and bill().owed == 30 and bill(nov).owed == 0 and bill(nov + 1).owed == 30)
receive("P:Jo Smith:ba:900", "Boss-Man")
assert(bill().owed == -650 and bill().overdue == 0 and bill(nov + 1).owed == 0, "credit is never overdue")
wipe(msgs)
receive("?", "Cy-Dee") tick()
local sent = table.concat(msgs, "|")
assert(sent:find(("M:%s:%d:2000:200:l1000"):format(StoolTrackerDB.install, nov)) and sent:find(("M:%s:%d:500:50:l500"):format(StoolTrackerDB.install, nov + 1)), sent)

assert(sent:find(("M:%s:0:%%d+:%%d+:l1500"):format(StoolTrackerDB.install)), sent)
local function part(name, month, label)
	local list, total = ns.Breakdown(guild, { name }, month)
	for _, entry in ipairs(list) do if entry[1]:find(label) then return entry[2], total end end
end
reward = 80 hooks.GetQuestReward(1) gain(100)
assert(part("Jo Smith", nil, "Loot") == 1520 and part("Jo Smith", nil, "Quest") == 80, "sources add up over all time")
guild.members["Jo Alt"] = { installs = { a1 = { earned = 10, tax = 0, untracked = 0, kinds = { l = 4 } } }, payments = {}, sent = 0 }
local both, bothTotal = ns.Breakdown(guild, { "Jo Smith", "Jo Alt" })
assert(both[1][2] == 1524 and bothTotal == select(2, ns.Breakdown(guild, { "Jo Smith" })) + 10, "combined with alts")
guild.members["Jo Alt"] = nil
assert(part("Jo Smith", nov, "Loot") == 1000 and part("Jo Smith", nov, "Quest") == 0, "and per month")
assert(part("Jo Smith", nov, "before") == 1000 and part("Jo Smith", nov + 1, "before") == nil, "older gold has no source")
assert(select(2, part("Jo Smith", nov + 1, "Loot")) == 600 and #ns.Breakdown(guild, { "Nobody" }, nil) == #ns.KINDS)

-- brackets: 0% to 10g, 5% to 50g, 10% above, on the account's month
assert(ns.SaveBrackets(true, {}) == "Only the guild master can change the tax.")
local before = { guild.rate, guild.kinds, guild.ranks }
receive("B:1:0=0,100000=5,500000=10", "Cy-Dee")
assert(not guild.useBrackets, "only the guild master's brackets count")
for _, bad in ipairs({ "B:1:", "B:1:0=101", "B:1:0=5,0=6", "B:1:x=5", "B:1:5", "B:2:0=5", "B:1:0=1,1=1,2=1,3=1,4=1,5=1", "B:1:0=5..1", "B:1:9999999999999=1" }) do
	receive(bad, "Boss-Man")
	assert(not guild.useBrackets and not guild.brackets, bad)
end
receive("B:1:500000=10,0=0,100000=5", "Boss-Man")
assert(guild.useBrackets and guild.brackets[2][1] == 100000 and guild.rate == before[1] and guild.kinds == before[2])
assert(ns.Tax(guild, 0, 1000000) == 70000, "100g in one go")
assert(ns.Tax(guild, 0, 100000) == 0 and ns.Tax(guild, 90000, 20000) == 500 and ns.Tax(guild, 600000, 1000) == 100)
at(2027, 5)
local myInstall = StoolTrackerDB.install
guild.members = {
	["Jo Smith"] = { installs = { [myInstall] = { earned = 0, tax = 0, untracked = 0 } }, payments = {}, sent = 0 },
	["Jo Alt"] = { installs = { [myInstall] = { earned = 90000, tax = 0, untracked = 0, months = { [ns.Month()] = { earned = 90000, tax = 0, base = 90000 } } } }, payments = {}, sent = 0 },
}
receive(("T:%s:900000:0:0:0"):format(myInstall), "Cy-Dee")
receive(("M:%s:%d:900000:0:l900000"):format(myInstall, ns.Month()), "Cy-Dee")
local function myTax() return guild.members["Jo Smith"].installs[myInstall].tax end
now = now + 10
gain(20000)
assert(myTax() == 500, "alts share the brackets, other accounts can't push into them: " .. myTax())
receive("S:10:v", "Boss-Man")
gain(1000000)
assert(myTax() == 500)
receive("S:10:lqvac", "Boss-Man")
gain(10000)
assert(myTax() == 1000, "untaxed income doesn't climb the brackets")
at(2027, 6)
gain(100000)
assert(myTax() == 1000, "they restart each month")
gain(10000)
assert(myTax() == 1500)
receive("B:0:0=0,100000=5", "Boss-Man")
gain(1000)
assert(myTax() == 1600 and #guild.brackets == 2, "turned off: the flat rate, but the brackets are kept")
leader = true
assert(ns.SaveBrackets(true, { { "", "" } }) and ns.SaveBrackets(true, { { "a", "5" } }) and ns.SaveBrackets(true, { { "1", "" } }))
assert(ns.SaveBrackets(true, { { "1", "5" }, { "1.0", "6" } }) and not guild.useBrackets)
wipe(msgs)
assert(ns.SaveBrackets(true, { { "10.5", "7.5" }, { "", "" }, { "0", "2" } }) == nil)
assert(table.concat(msgs, "|"):find("B:1:0=2,105000=7.5", 1, true), table.concat(msgs, "|"))
assert(ns.SaveBrackets(false, { { "", "" } }) == nil and not guild.useBrackets and #guild.brackets == 2)
leader = false
at(2026, 12)

-- other members' months
guild.members = {}
receive("T:c1:1000:100:0:0", "Cy-Dee")
assert(bill().overdue == 0, "tax without a history is never overdue")
receive(("M:c1:%d:600:60:l500v100"):format(nov), "Cy-Dee")
receive("M:c1:0:1000:100:l900v100", "Cy-Dee")
receive("M:c1:0:1:1:l5", "Cy-Dee")
assert(part("Cy Dee", nov, "Vendor") == 100 and part("Cy Dee", nil, "Loot") == 900)
receive(("M:c1:%d:400:40:"):format(nov + 1), "Cy-Dee")
assert(bill().overdue == 60 and bill(nov)[1].earned == 600)
receive(("M:c1:%d:1:1:"):format(nov), "Cy-Dee")
receive(("M:c1:%d:9:9:"):format(nov - 1), "Cy-Dee")
receive(("M:c1:%d:9:9:"):format(nov + 2), "Cy-Dee")
assert(bill().overdue == 60, "months only grow, and only recent ones count")
guild.members["Cy Dee"].installs.c1.tax = 100.6
guild.members["Cy Dee"].installs.c1.months = { [nov + 1] = { earned = 1, tax = 100.5 } }
assert(bill().overdue == 0, "fractions never look overdue")

-- passing records on
local function drainAll()
	wipe(msgs)
	for _ = 1, 200 do drain() end
	return table.concat(msgs, "|")
end
drainAll()
at(2026, 12)
leader, myRank, guild.ranks = false, 3, "1"
roster = { { "Boss-Man", 0 }, { "Jo-Smith", 3 }, { "Jo-Alt", 3 }, { "Cy-Dee", 3 }, { "Cy-Alt", 3 }, { "Thief-Guy", 3 }, { "New-Guy", 3 } }
local function known(earned, id, alts)
	local m = { installs = { [id] = { earned = earned, tax = 10, untracked = 0, kinds = { l = earned }, months = { [nov] = { earned = earned, tax = 10 } } } }, payments = {}, sent = 3, alts = {} }
	for _, alt in ipairs(alts or {}) do m.alts[alt] = true end
	return m
end
guild.members = { ["Jo Smith"] = known(1, myInstall), ["Jo Alt"] = known(70, myInstall), ["Cy Dee"] = known(50, "c1") }
StoolTrackerDB.money = { ["Jo Smith"] = money, ["Jo Alt"] = 1 }
now = now + 10000
receive("?", "Cy-Dee") tick()
local out = drainAll()
assert(out:find("X:Jo Alt:T:" .. myInstall .. ":70:10:0:3", 1, true) and out:find(("X:Jo Alt:M:%s:%d:70:10:"):format(myInstall, nov), 1, true))
assert(out:find("X:Jo Alt:A:Jo Smith,", 1, true) and not out:find("X:Jo Smith") and not out:find("X:Cy"), "own alts only: " .. out)
receive("?", "Cy-Dee") tick()
assert(not drainAll():find("X:"), "not again right away")
now = now + 601
tick()
assert(drainAll():find("X:Jo Alt"), "but later, for whoever asked too soon")

-- linked characters may speak for each other, for others it only fills gaps
guild.members["Cy Dee"], guild.members["Cy Alt"] = known(50, "c1", { "Cy Alt" }), known(5, "c1", { "Cy Dee" })
receive("X:Cy Alt:T:c1:90:20:0:0", "Cy-Dee")
assert((totals("Cy Alt")) == 90, "an alt updates without logging in")
receive("X:Cy Alt:T:c1:999:99:0:0", "Thief-Guy")
assert((totals("Cy Alt")) == 90, "others can't change what we know")
receive("X:Cy Alt:A:Thief Guy,", "Thief-Guy")
receive("A:Cy Alt,", "Thief-Guy")
for _, group in ipairs(ns.Groups(guild)) do
	for _, entry in ipairs(group) do assert(entry.name ~= "Cy Alt" or #group == 2, "nor link themselves to it") end
end
receive("X:Jo Alt:T:c1:999:99:0:0", "Boss-Man")
receive("X:Not Here:T:c1:999:99:0:0", "Thief-Guy")
assert((totals("Jo Alt")) == 70 and not guild.members["Not Here"], "not our own, not outsiders")
guild.members["Cy Alt"] = nil
receive("X:Cy Alt:T:c1:500:40:0:7", "Thief-Guy")
receive(("X:Cy Alt:M:c1:%d:500:40:l500"):format(nov - 5), "Thief-Guy")
receive("X:Cy Alt:A:Cy Dee,", "Thief-Guy")
assert((totals("Cy Alt")) == 500 and ns.Pending(guild.members["Cy Alt"]) == 7, "unknown characters are filled in")
assert(part("Cy Alt", nov - 5, "Loot") == 500, "with older months")
local pair
for _, group in ipairs(ns.Groups(guild)) do if #group == 2 and group[1].name:find("Cy") then pair = true end end
assert(pair, "and linked")
receive("O:Cy Dee", "Boss-Man")
receive("X:Cy Alt:X:Jo Smith:T:c1:9:9:0:0", "Thief-Guy")
receive("X:Cy Alt:P:Cy Alt:ba:40", "Thief-Guy")
assert(select(3, totals("Cy Alt")) == 0, "payments can't be passed on")
receive("T:c1:60:6:0:0", "Cy-Alt")
assert((totals("Cy Alt")) == 60 and ns.Pending(guild.members["Cy Alt"]) == 0, "first hand replaces it")
receive("X:New Guy:T:d1:5:1:0:0", "Thief-Guy")
receive("X:New Guy:T:d1:8:2:0:0", "Boss-Man")
receive("X:New Guy:T:d1:9:9:0:0", "Thief-Guy")
assert((totals("New Guy")) == 8, "the guild master is trusted")

-- history for someone new
guild.members["Thief Guy"] = known(1, "e1")
guild.members["Thief Guy"].installs.e1.relayed = true
now = now + 10000
delayed = {}
receive("J:", "New-Guy")
assert(drainAll() == "")
delayed[#delayed]() -- the answer, after our totals
assert(msgs[#msgs] == "O:New Guy", "says so at once")
out = drainAll()
assert(out:find("^W:New Guy|") and out:find("|Z:New Guy$") and out:find("Y:Cy Dee:c1;T:%d") and out:find(";M:0:") and out:find(";M:" .. nov .. ":"), out)
assert(not out:find("Y:Thief Guy") and not out:find("Y:New Guy"), "no hearsay, nothing the asker knows better")
assert(out:find("Y:[^|]*;A:") and not out:find("X:"), "alts too, all packed")
receive("J:", "Cy-Alt")
assert(lastDelay <= 30)
delayed = {}
receive("J:", "New-Guy") receive("O:New Guy", "Boss-Man")
assert(lastDelay > 35, "who answered before lets others go first")
delayed[#delayed]()
assert(drainAll() == "", "only one answers")
for text in out:gmatch("[^|]+") do assert(#text <= 255) end
guild.hasHistory = nil
receive("Z:New Guy", "Boss-Man")
assert(not guild.hasHistory)
local function asks()
	wipe(msgs)
	fire("PLAYER_LOGIN")
	delayed[#delayed]()
	return (table.concat(msgs, "|") .. "|"):find("|J:[^|]*|") ~= nil
end
receive("Z:Jo Smith", "Boss-Man")
assert(guild.hasHistory == 1 and asks(), "one answer isn't enough")
guild.hasHistory = true
receive("Z:Jo Smith", "Boss-Man")
assert(guild.hasHistory == 2 and asks(), "an older version's answer counts as one")
receive("Z:Jo Smith", "Cy-Dee")
assert(guild.hasHistory == 3 and not asks(), "three are")
drainAll()
guild.members["Gone Guy"] = known(5, "e5")
delayed = {}
now = now + 10000
receive("J:Cy Dee", "New-Guy")
delayed[#delayed]()
local rest = drainAll()
assert(rest:find("Y:Cy Dee") and not rest:find("Y:Cy Alt") and not rest:find("Gone Guy"), "continues where the last answer stopped, only for members: " .. rest)
guild.members["Gone Guy"] = nil
-- a fresh install ends up with the same totals
local copy = {}
for name in pairs(guild.members) do copy[name] = guild.members[name] end
local want = { (totals("Cy Dee")) }
guild.members = {}
guild.hasHistory, guild.historyAt = nil, nil
receive("W:Jo Smith", "Thief-Guy")
for text in out:gmatch("[^|]+") do
	if text:find("^Y") then
		receive(text, "Thief-Guy")
		assert(guild.historyAt == text:match("^Y:([^:]+)"), "remembers how far it got")
	end
end
assert(asks() and table.concat(msgs, "|"):find("J:" .. guild.historyAt, 1, true))
wipe(msgs) now = now + 700 tick()
assert(table.concat(msgs, "|"):find("J:" .. guild.historyAt, 1, true), "asks again when the answerer left")
receive("Z:Jo Smith", "Thief-Guy")
wipe(msgs) now = now + 700 tick()
assert(guild.historyAt == nil and not table.concat(msgs, "|"):find("J:"), "done for now")
guild.historyAt = nil
receive("W:New Guy", "Thief-Guy") receive("Y:Cy Dee:c1;T:1:1:0:0", "Thief-Guy")
assert(not guild.historyAt, "others' answers don't move ours")
assert((totals("Cy Dee")) == want[1] and (totals("Cy Alt")) == 60)
delayed = nil

-- signed settings: anyone passes them on, the key is learned from the guild master, an officer or members who agree
roster = { { "Boss-Man", 0 }, { "Off-Icer", 1 }, { "Thief-Guy", 3 }, { "Jo-Smith", 3 }, { "Cy-Dee", 3 } }
leader, myRank = false, 3
delayed = {}
local function fresh()
	for _, field in ipairs({ "kinds", "ranks", "configured", "waiting", "brackets", "useBrackets", "key", "trust", "signed", "code", "heard" }) do guild[field] = nil end
	guild.rate, guild.members, guild.hasHistory = 0, {}, nil
	now = now + 10
end
-- a new guild table: what was heard before is kept per guild
local function newcomer()
	StoolTrackerDB["Guild-Realm"] = nil
	guild = ns.Guild()
	fresh()
	delayed = {}
end
local function master(rate)
	newcomer()
	leader = true
	wipe(msgs)
	assert(ns.SaveSettings(rate, "lqt", "1") == nil)
	leader = false
	return msgs[#msgs - 1], msgs[#msgs], guild.code
end
local function mine() local m = guild.members["Jo Smith"] return m and m.installs[StoolTrackerDB.install] or { earned = 0, tax = 0 } end
local key, old, code = master("10")
serverTime = serverTime + 5
leader = true
assert(ns.SaveSettings("20", "lqt", "1") == nil)
assert(ns.SaveBrackets(true, { { "0", "0" }, { "123456.7891", "1.25" }, { "99999999", "2.75" }, { "99999998", "3" }, { "99999997", "33.33" } }) == nil)
assert(#msgs[#msgs] <= 255 and #msgs[#msgs] > 150, #msgs[#msgs])
local long = {}
for i = 1, 5 do long[i] = { (99999990 + i) .. ".1234", "1.2345678901234" .. i } end
assert(ns.SaveBrackets(true, long):find("decimals") and #guild.brackets[1] == 2 and guild.brackets[2][2] == 1.25, "too long to send changes nothing")
assert(ns.SaveBrackets(false, { { "", "" } }) == nil)
assert(ns.SaveSettings("20", "lqt", "1") == nil)
local new = msgs[#msgs]
leader = false
local fakeKey, fake, fakeCode = master("100")
assert(fakeKey ~= key and fakeCode ~= code)

newcomer()
receive(key, "Off-Icer") receive(old, "Thief-Guy")
assert(guild.rate == 10 and guild.trust == 2 and not guild.waiting, "with an officer's key, any member can pass on the settings")
receive(fakeKey, "Thief-Guy") receive(fake, "Thief-Guy") receive(fakeKey, "Off-Icer") receive(fake, "Off-Icer")
assert(guild.rate == 10, "and nobody can fake them")
receive((new:gsub(":20:", ":21:")), "Boss-Man")
assert(guild.rate == 10)
receive(new, "Cy-Dee")
assert(guild.rate == 20, "any member can pass on a newer version")
receive(old, "Cy-Dee") receive(old, "Boss-Man")
assert(guild.rate == 20, "an older one doesn't come back")
wipe(msgs)
receive("?", "Cy-Dee") tick()
local all = table.concat(msgs, "|")
assert(all:find(key, 1, true) and all:find(new, 1, true), "everyone passes them on")
receive(fakeKey, "Boss-Man") receive(fake, "Thief-Guy")
assert(guild.rate == 100 and guild.trust == 3, "the guild master's key replaces it, also when older")

newcomer()
receive((key:gsub("K:1", "K:0")), "Off-Icer")
assert(not guild.key, "an officer who doesn't know for sure doesn't vouch")
receive(new, "Off-Icer")
gain(1000) hooks.WithdrawGuildBankMoney(70) gain(70) tick()
assert(guild.waiting.label == "20%" and mine().earned == 0 and guild.members["Jo Smith"].held.l == 1000, "gold is held while listening")
receive(key, "Thief-Guy") receive(old, "Thief-Guy")
delayed[1]() tick()
assert(guild.key and guild.trust == 1 and guild.rate == 20 and not guild.waiting, "members who agree are believed")
assert(mine().earned == 1000 and mine().tax == 200, "held gold is taxed")
tick()
assert(mine().tax == 200, "once")
wipe(msgs)
receive("?", "Cy-Dee") tick()
assert(table.concat(msgs, "|"):find(key:gsub("K:1", "K:0"), 1, true), "a key from members is not vouched for")
receive(fakeKey, "Thief-Guy")
assert(guild.trust == 1 and guild.rate == 20, "settled on the first")
receive(key, "Off-Icer")
assert(guild.trust == 2, "an officer confirms it")

newcomer()
receive(fakeKey, "Thief-Guy") receive(fake, "Thief-Guy") receive(key, "Cy-Dee") receive(new, "Cy-Dee")
delayed[1]()
gain(500) tick()
assert(guild.waiting.conflict and not guild.configured and mine().earned == 0, "different keys: gold waits")
receive(key, "Off-Icer") tick()
assert(guild.rate == 20 and not guild.waiting and mine().tax == 100, "an officer settles it")

newcomer()
receive("S:5:l", "Boss-Man")
receive(key, "Thief-Guy") receive(new, "Thief-Guy")
assert(guild.rate == 5 and not guild.key and #delayed == 0, "settings from the guild master aren't replaced on members' word")
receive(key, "Boss-Man") receive(new, "Thief-Guy")
assert(guild.rate == 20)

newcomer()
receive(key, "Stranger") receive(new, "Stranger")
roster = {}
receive(key, "Boss-Man") receive(new, "Boss-Man")
assert(not guild.key and not guild.waiting)
roster = { { "Boss-Man", 0 }, { "Thief-Guy", 3 }, { "Jo-Smith", 3 } }
fire("GUILD_ROSTER_UPDATE")
assert(guild.rate == 20, "waits for the roster")

newcomer()
receive(fakeKey, "Thief-Guy") receive(fake, "Thief-Guy") receive("S:5:l", "Boss-Man")
delayed[1]()
assert(guild.rate == 5 and not guild.key and not guild.waiting, "nor when they arrive while listening")

-- the guild master reinstalled
newcomer()
leader = true
receive(key, "Thief-Guy") receive(new, "Thief-Guy")
assert(guild.rate == 0 and guild.heard and not guild.key, "nothing is taken on members' word")
assert(ns.SaveSettings("3", "l", "1"):find("Recovery Code") and guild.rate == 0, "warned before making another key")
assert(ns.UseCode("nonsense") and ns.UseCode(code:sub(1, -2) .. (code:sub(-1) == "0" and "1" or "0")) and not guild.code, "typos are noticed")
assert(ns.UseCode((code:lower():gsub("-", " "):gsub("0", "o"))) == nil and guild.code == code and msgs[#msgs] == "?")
receive(fake, "Thief-Guy") receive(new, "Cy-Dee")
assert(guild.rate == 20 and guild.configured, "the code brings back the settings")
assert(ns.SaveSettings("7", "l", "1") == nil)
assert(msgs[#msgs - 1] == key and tonumber(msgs[#msgs]:match("^G:(%d+)")) > tonumber(new:match("^G:(%d+)")), "same key, newer version")
local again = msgs[#msgs]
newcomer()
leader = false
receive(key, "Boss-Man") receive(new, "Boss-Man") receive(again, "Thief-Guy")
assert(guild.rate == 7, "members just carry on")
newcomer()
leader = true
receive(key, "Thief-Guy")
assert(ns.SaveSettings("3", "l", "1") and ns.SaveSettings("3", "l", "1") == nil and guild.code ~= code and popup == "STOOLTRACKER_CODE", "or a new key")
leader = false
assert(ns.UseCode(code) and ns.SaveSettings("1", "l", "1"), "guild master only")
delayed = nil

-- less traffic: replies only when someone lacks something
delayed = nil
newcomer()
delayed = nil
leader, myRank = false, 3
serverTime = serverTime + 100
roster = { { "Boss-Man", 0 }, { "Off-Icer", 1 }, { "Thief-Guy", 3 }, { "Jo-Smith", 3 }, { "Cy-Dee", 3 } }
receive(key, "Boss-Man") receive(new, "Boss-Man")
local function reply(text, sender)
	wipe(msgs)
	receive(text, sender)
	tick()
	return table.concat(msgs, "|")
end
-- what another client sends before its "?", given what it has of us
local function asks(has, text)
	local real, name = StoolTrackerDB, UnitName
	wipe(msgs)
	UnitName = function() return "Cy", "Dee" end
	StoolTrackerDB = { install = "cccc", money = {}, ["Guild-Realm"] = has }
	fire("PLAYER_LOGIN")
	UnitName, StoolTrackerDB = name, real
	local out = {}
	for _, message in ipairs(msgs) do
		if message:find("^[IL]:") or message == "?" then out[#out + 1] = message end
	end
	-- its own login changed our session, start ours again
	drainAll() tick()
	wipe(msgs)
	for _, message in ipairs(out) do receive(message, "Cy-Dee") end
	tick()
	return table.concat(msgs, "|"), out
end
gain(105)
roster[#roster + 1] = { "Jo-Alt", 3 }
guild.members["Jo Alt"] = { installs = { [StoolTrackerDB.install] = { earned = 50, tax = 5.7, untracked = 3, months = { [ns.Month()] = { earned = 50, tax = 5.7 } } } }, payments = {}, sent = 2 }
StoolTrackerDB.money["Jo Alt"] = 1
now = now + 1000
local theirs = { rate = 0, members = {} }
-- feeds what we send to the other client
local function feed()
	drainAll()
	wipe(msgs)
	receive("?", "Stranger") tick()
	local out = {}
	for _, message in ipairs(msgs) do out[#out + 1] = message end
	now = now + 700
	tick()
	for message in drainAll():gmatch("[^|]+") do out[#out + 1] = message end
	local real, name, mine = StoolTrackerDB, UnitName, guild
	UnitName = function() return "Cy", "Dee" end
	StoolTrackerDB = { install = "cccc", money = {}, ["Guild-Realm"] = theirs }
	for _, message in ipairs(out) do receive(message, "Jo-Smith") end
	UnitName, StoolTrackerDB = name, real
end
local full, sentAsk = asks(theirs)
assert(full:find("T:", 1, true) and #sentAsk == 1, "someone without our data gets it")
feed()
assert(theirs.members["Jo Smith"].installs[StoolTrackerDB.install].earned == mine().earned and theirs.members["Jo Alt"], "they have it now")
local none, asked = asks(theirs)
assert(#asked == 2 and asked[1]:find("^I:"), table.concat(asked, "|"))
assert(not none:find("T:", 1, true) and not none:find("A:", 1, true), "nothing new for someone who has it: " .. none)
gain(1)
assert(asks(theirs):find("T:", 1, true), "any change is sent at their next login")
feed()
assert(not asks(theirs):find("T:", 1, true))
guild.members["Jo Alt"].installs[StoolTrackerDB.install].earned = 51
assert(asks(theirs):find("T:", 1, true), "also an alt's")
feed()
assert(not asks(theirs):find("T:", 1, true))
guild.members["Jo Smith"].sent = 77
assert(asks(theirs):find("T:", 1, true), "also a deposit")
assert(asks(theirs):find("T:", 1, true), "and again when they didn't get it")
assert(reply("?", "Cy-Dee"):find("T:", 1, true), "older versions always get an answer")
StoolTrackerDB.money["Jo Alt"] = nil
guild.members["Jo Alt"] = nil
guild.members["Jo Smith"].alts = nil
-- settings: one answer is enough
wipe(msgs)
receive("?", "Cy-Dee") receive(key, "Thief-Guy") receive(new, "Thief-Guy") tick()
assert(not table.concat(msgs, "|"):find("G:", 1, true), "someone else already sent them")
wipe(msgs)
receive("?", "Cy-Dee") receive(fakeKey, "Thief-Guy") receive(fake, "Thief-Guy") tick()
assert(table.concat(msgs, "|"):find("G:", 1, true), "a fake doesn't silence anyone")
myRank = 1
wipe(msgs)
receive("?", "Cy-Dee") receive(key, "Thief-Guy") receive(new, "Thief-Guy") tick()
assert(table.concat(msgs, "|"):find(key, 1, true), "officers still vouch")
wipe(msgs)
receive("?", "Cy-Dee") receive(key, "Off-Icer") receive(new, "Off-Icer") tick()
assert(not table.concat(msgs, "|"):find("G:", 1, true), "once")

-- payments: packed, only what is new, and they stop at the game's limit
guild.members = {}
for i = 1, 60 do guild.members["Payer N" .. i] = { installs = {}, payments = { ba = i * 1000 }, sent = 0 } end
receive("Q:Payer N1=1000,Payer N2=5", "Off-Icer")
tick()
local realSend, allowed = C_ChatInfo.SendAddonMessage, 3
C_ChatInfo.SendAddonMessage = function(prefix, text)
	if text:find("^Q:") then
		if allowed == 0 then return 3 end
		allowed = allowed - 1
	end
	return realSend(prefix, text)
end
wipe(msgs)
receive("?", "Off-Icer") tick()
local function payments()
	local total, seen = 0, {}
	for _, text in ipairs(msgs) do
		assert(#text <= 255)
		for name, amount in (text:match("^Q:(.+)") or ""):gmatch("([^=,]+)=(%d+)") do
			assert(not seen[name] and tonumber(amount) == guild.members[name].payments.ba)
			seen[name], total = true, total + 1
		end
	end
	return total
end
local first = payments()
assert(first > 20 and first < 60, first)
receive("Q:Payer N1=1000", "Off-Icer")
allowed = 99 tick()
assert(payments() >= 59, payments())
-- an officer's login says what it has
fire("PLAYER_LOGIN")
local hashes
for _, text in ipairs(msgs) do hashes = text:match("^L:.+") or hashes end
assert(#hashes == 242)
local function officerAsks()
	drainAll() tick()
	wipe(msgs)
	receive(hashes, "Off-Icer") receive("?", "Off-Icer") tick()
	return payments(), table.concat(msgs, "|")
end
assert(officerAsks() == 0, "nothing new")
receive("P:Payer N5:ba:9999", "Boss-Man")
local packed, sentNow = officerAsks()
assert((packed > 0 and packed < 10 or packed == 0) and sentNow:find("Payer N5[:=]b?a?:?9999"), "what differs: " .. sentNow)
packed, sentNow = officerAsks()
assert(sentNow:find("Payer N5[:=]b?a?:?9999"), "again until they have it")
wipe(msgs)
receive("P:Payer N6:ba:10", "Off-Icer") tick()
assert(table.concat(msgs, "|"):find("P:Payer N6:ba:6000", 1, true), "who announces less is told")
myRank = 3
receive("Q:Payer N7=123456,Payer N8=8001", "Off-Icer") receive("Q:Payer N9=999999", "Thief-Guy")
assert(guild.members["Payer N7"].payments.ba == 123456 and guild.members["Payer N8"].payments.ba == 8001 and guild.members["Payer N9"].payments.ba == 9000)
C_ChatInfo.SendAddonMessage = realSend

-- someone new doesn't wait for the 30-second round, or 10 minutes after a reload
delayed = {}
now = now + 10 -- past the retry the payments above left due
wipe(msgs)
receive("?", "Cy-Dee")
assert(not table.concat(msgs, "|"):find("T:", 1, true) and lastDelay >= 1 and lastDelay <= 5, "a reply within seconds")
delayed[#delayed]()
assert(table.concat(msgs, "|"):find("T:", 1, true))
guild.members["Cy Dee"] = known(9, "c9")
now = now + 1000
delayed = {}
receive("J:", "Ann-New") delayed[#delayed]()
assert(drainAll():find("Z:Ann New", 1, true))
now = now + 30
delayed = {}
receive("J:", "Ann-New") delayed[#delayed]()
assert(not drainAll():find("Z:Ann New", 1, true), "not twice at once")
now = now + 40
delayed = {}
receive("J:", "Ann-New") delayed[#delayed]()
assert(drainAll():find("Z:Ann New", 1, true), "but again after a reload a minute later")
delayed = nil

-- versions
assert(ns.VERSION == "0.5.9" and ns.Newer("0.5.10", "0.5.9") and ns.Newer("0.6", "0.5.9") and not ns.Newer("0.5.9", "0.5.9") and not ns.Newer("0.5.8", "0.5.9"))
wipe(msgs)
fire("PLAYER_LOGIN")
local login = table.concat(msgs, "|")
assert(login:find("N:0.5.9|?", 1, true), "says its version before asking: " .. login)
wipe(msgs)
receive("?", "Cy-Dee") tick()
assert(table.concat(msgs, "|"):find("N:0.5.9", 1, true), "and to anyone who logs in")
guild.members["Old Timer"] = known(1, "f1")
assert(ns.OldVersion("Old Timer", guild.members["Old Timer"]) == "older", "members who never said are on an old version")
receive("N:0.5.7", "Old-Timer")
assert(ns.OldVersion("Old Timer", guild.members["Old Timer"]) == "0.5.7")
receive("N:0.5.9", "Old-Timer")
assert(not ns.OldVersion("Old Timer", guild.members["Old Timer"]))
assert(not ns.OldVersion("Some One", { installs = { x = { relayed = true } } }), "unknown for second-hand rows")
assert(not ns.OldVersion("Jo Smith", guild.members["Jo Smith"] or known(1, "j1")), "never our own characters")
local before = #printed
receive("N:0.6.0", "Cy-Dee")
receive("N:0.6.1", "Cy-Dee")
assert(#printed == before + 1 and printed[#printed]:find("0.6.0") and printed[#printed]:find("0.5.9"), "one notice")
receive("N:bad", "Cy-Dee")
assert(guild.members["Cy Dee"].version == "0.6.1")

-- a second copy of the addon stays off
local second, before = {}, #printed
for _, file in ipairs({ "Ed25519.lua", "Keys.lua", "Core.lua" }) do assert(loadfile(file))("StoolTracker-0.5.5", second) end
assert(second.off and not second.Guild and not second.Sign, "nothing of it runs")
assert(#printed == before + 1 and printed[#printed]:find("installed twice") and printed[#printed]:find("StoolTracker%-0%.5%.5"), printed[#printed])

-- the guild master corrects a payment that was counted twice
newcomer()
delayed = nil
leader, myRank = true, 0
roster = { { "Boss-Man", 0 }, { "Off-Icer", 1 }, { "Lo-Ak", 3 }, { "Jo-Smith", 0 } }
assert(ns.SaveSettings("10", "lqvac", "1") == nil)
local guildKey = guild.key
local lo = guild.members["Lo Ak"] or {}
receive("T:aa:64180:6418:0:12836", "Lo-Ak")
lo = guild.members["Lo Ak"]
ns.Approve("Lo Ak", 12836)
assert(select(3, totals("Lo Ak")) == 12836)
assert(ns.CorrectPayment("Nobody", 1) and ns.CorrectPayment("Lo Ak", 6418) == nil)
assert(select(3, totals("Lo Ak")) == 6418 and ns.Pending(lo) == 0, "lowered, and his own report isn't pending")
local correction
for _, text in ipairs(msgs) do correction = text:match("^C:.+") or correction end
assert(correction and correction:find("^C:Lo Ak:6418:12836:%d+:"), tostring(correction))
wipe(msgs)
receive("Q:Lo Ak=12836,Off Icer=5,A B=1,C D=2", "Off-Icer")
assert(select(3, totals("Lo Ak")) == 6418, "an officer who missed it can't raise it back")
assert(table.concat(msgs, "|"):find(correction, 1, true), "and gets it")
-- an officer's addon, before and after it hears the correction
leader, myRank = false, 1
guild.members["Lo Ak"] = { installs = { aa = { earned = 64180, tax = 6418, untracked = 0 } }, payments = { ba = 12836 }, sent = 12836 }
lo = guild.members["Lo Ak"]
receive(correction, "Thief-Guy")
assert(select(3, totals("Lo Ak")) == 6418 and ns.Pending(lo) == 0, "anyone can pass it on")
receive((correction:gsub(":6418:", ":1:")), "Thief-Guy")
receive((correction:gsub(":%d+:([%w_%-]+)$", ":9999999999:%1")), "Thief-Guy")
assert(select(3, totals("Lo Ak")) == 6418, "nobody can fake one")
-- he pays again later
receive("T:aa:64180:6418:0:17836", "Lo-Ak")
assert(ns.Pending(lo) == 5000, "a new deposit is pending as usual")
receive("P:Lo Ak:ba:17836", "Boss-Man")
assert(select(3, totals("Lo Ak")) == 6418, "an announcement without the correction doesn't count")
local serial = correction:match("^C:[^:]+:%d+:%d+:(%d+):")
receive(("Q:Lo Ak=11418@%s,X Y=1,Z W=1,V U=1"):format(serial), "Boss-Man")
assert(select(3, totals("Lo Ak")) == 11418 and ns.Pending(lo) == 0, "one with it does")
wipe(msgs)
receive("?", "Cy-Dee") tick()
local resent = table.concat(msgs, "|")
assert(resent:find("C:Lo Ak:", 1, true), "passed on to whoever logs in")
receive("?", "Cy-Dee") receive(correction, "Thief-Guy")
wipe(msgs) tick()
assert(not table.concat(msgs, "|"):find("C:Lo Ak:", 1, true), "unless someone else just did")
-- only the guild master, with the code
assert(ns.CorrectPayment("Lo Ak", 1):find("guild master"))
leader = true
guild.code = nil
assert(ns.CorrectPayment("Lo Ak", 1):find("Recovery Code"))

-- an officer who pays: their own log read may confirm the deposit before the game reports the gold gone
newcomer()
leader, myRank = false, 1
roster = { { "Boss-Man", 0 }, { "Jo-Smith", 1 } }
receive("S:10:lqvac", "Boss-Man")
local jo = Member and nil
guild.members["Jo Smith"] = { installs = { [StoolTrackerDB.install] = { earned = 64180, tax = 6418, untracked = 0 } }, payments = {}, sent = 0 }
jo = guild.members["Jo Smith"]
openBank()
bankLog = { { "deposit", "Al-Bee", 5, 0 } }
fire("GUILDBANKLOG_UPDATE") -- the first read only marks where to start
hooks.DepositGuildBankMoney(6418)
bankLog[2] = { "deposit", "Jo-Smith", 6418, 0 }
fire("GUILDBANKLOG_UPDATE")
assert(jo.payments.ba == 6418, "confirmed from the log")
money = money - 6418 fire("PLAYER_MONEY")
assert(jo.sent == 6418 and ns.Pending(jo) == 0, "and counted once: " .. jo.sent)
hooks.DepositGuildBankMoney(1000)
money = money - 1000 fire("PLAYER_MONEY")
assert(jo.sent == 7418 and ns.Pending(jo) == 1000, "the usual order still works")

-- playing without the addon
newcomer()
delayed = nil
leader, myRank = false, 3
roster = { { "Boss-Man", 0 }, { "Jo-Smith", 3 }, { "Lo-Ak", 3 } }
StoolTrackerDB.played = nil
local function login(seconds, later)
	played = seconds
	fire("PLAYER_LOGIN")
	assert(chatShown, "the chat shows /played again")
	now = now + later
	played = played + later
	fire("PLAYER_LOGOUT")
end
login(1000, 600)
local function off() return mine().off or 0 end
assert(off() == 0 and StoolTrackerDB.played["Jo Smith"] == 1600, "the first login only starts counting")
login(1600 + 30, 600)
assert(off() == 0, "a few seconds don't count")
wipe(msgs)
login(2230 + 1800, 100)
assert(off() == 1800 and mine().offTimes == 1, "half an hour without it")
local u = table.concat(msgs, "|"):match("U:[^|]+")
assert(u == ("U:%s:1800:1"):format(StoolTrackerDB.install), tostring(u))
fire("TIME_PLAYED_MSG", played + 5000, 1)
assert(off() == 1800, "only at login: typing /played later changes nothing")
-- the guild master hears about it
leader = true
now = now + 100
local before = #printed
delayed = {}
receive("T:bb:1000:100:0:0", "Lo-Ak") receive("U:bb:60:1", "Lo-Ak")
assert(#printed == before and #delayed == 0, "the first look only marks where to start")
now = now + 31
receive("T:bb:1500:150:30000:0", "Lo-Ak") receive("U:bb:1260:2", "Lo-Ak")
assert(#delayed == 1)
delayed[1]()
assert(#printed == before + 1 and printed[#printed]:find("Lo Ak: played 20 min without it, 3") and printed[#printed]:find("track"), printed[#printed])
receive("U:bb:1260:2", "Lo-Ak")
assert(#delayed == 1, "only when it grows")
leader, myRank = false, 3
receive("U:bb:2000:3", "Lo-Ak")
assert(#delayed == 1 and not ns.SeesNotices(guild), "not plain members")
now = now + 10
myRank = 1
receive("U:bb:9999:9", "Lo-Ak")
assert(#delayed == 2 and ns.SeesNotices(guild), "the ranks that confirm payments do")
myRank = 3
assert(select(2, ns.Unseen(guild.members["Lo Ak"])) == 9999)
-- passed on to someone new
delayed = nil
now = now + 10000
roster = { { "Boss-Man", 0 }, { "Jo-Smith", 3 }, { "Lo-Ak", 3 }, { "New-Guy", 3 } }
receive("J:", "New-Guy")
local out = drainAll()
assert(out:find("Y:Lo Ak:bb;T:[^|]*;U:9999:9"), out)
guild.members["Lo Ak"] = nil
for text in out:gmatch("[^|]+") do receive(text, "Boss-Man") end
assert(select(2, ns.Unseen(guild.members["Lo Ak"])) == 9999)

-- several readers: another officer confirms a deposit before we read it, many times over
newcomer()
delayed = nil
leader, myRank = true, 0
roster = { { "Jo-Smith", 0 }, { "Off-Icer", 1 }, { "Pay-Er", 3 } }
assert(ns.SaveSettings("10", "lqvac", "1") == nil)
receive("T:cc:100000:10000:0:0", "Pay-Er")
local payer = guild.members["Pay Er"]
openBank()
bankLog = { { "deposit", "Al-Bee", 5, 0 } }
fire("GUILDBANKLOG_UPDATE")
for _, amount in ipairs({ 2543, 20505, 7763 }) do
	payer.sent = (payer.sent or 0) + amount
	bankLog[#bankLog + 1] = { "deposit", "Pay-Er", amount, 0 }
	receive(("P:Pay Er:ba:%d"):format(payer.sent), "Off-Icer") -- the officer read it first
	fire("GUILDBANKLOG_UPDATE")
	fire("GUILDBANKLOG_UPDATE")
end
assert(payer.payments.ba == 30811, "each deposit once: " .. payer.payments.ba)
-- totals that an older version counted three times are put right from the log
payer.payments.ba = 3 * 30811
bankLog[#bankLog + 1] = { "withdraw", "Off-Icer", 10, 0 }
fire("GUILDBANKLOG_UPDATE")
local problem, count = ns.Recount()
assert(not problem and count == 1 and payer.payments.ba == 30811, tostring(problem))
assert(not ns.Recount() and select(2, ns.Recount()) == 0, "nothing left to fix")
local full = {}
for i = 1, 25 do full[i] = { "deposit", "Pay-Er", i, 0 } end
bankLog = full
fire("GUILDBANKLOG_UPDATE")
assert(ns.Recount():find("full"), "not when older deposits may be missing")
leader = false
assert(ns.Recount():find("guild master"))
-- reads by older versions: counting goes on from where they left off
guild.bankLog = { "deposit:Pay-Er:5" }
bankLog = { { "deposit", "Pay-Er", 5, 1 }, { "deposit", "Pay-Er", 700, 0 } }
payer.corrected, payer.logPaid, payer.logOffset, payer.base, payer.payments.ba, payer.sent = nil, nil, nil, 40000, 40000, 40000
myRank = 1
fire("GUILDBANKLOG_UPDATE")
assert(payer.payments.ba == 40700 and payer.logPaid == 40700 and not payer.base, tostring(payer.payments.ba))

-- clearing balances
newcomer()
delayed = nil
leader, myRank = true, 0
roster = { { "Jo-Smith", 0 }, { "Ow-Er", 3 }, { "Cred-It", 3 }, { "Cred-Alt", 3 }, { "Ev-En", 3 } }
assert(ns.SaveSettings("10", "lqvac", "1") == nil)
local function row(tax, paid, sent, alts)
	return { installs = { ["e" .. tax] = { earned = tax * 10, tax = tax, untracked = 0 } }, payments = { ba = paid }, sent = sent, alts = alts }
end
guild.members["Ow Er"] = row(500, 100, 100)
guild.members["Cred It"] = row(300, 0, 0, { ["Cred Alt"] = true }) -- the main: alphabetical at equal rank and level
guild.members["Cred Alt"] = row(1, 900, 900, { ["Cred It"] = true })
roster[3], roster[4] = { "Cred-It", 3, 60 }, { "Cred-Alt", 3, 10 }
guild.members["Ev En"] = row(70, 70, 70)
local function owedBy(name)
	for _, group in ipairs(ns.Groups(guild)) do
		for _, entry in ipairs(group) do if entry.name == name then return group.owed end end
	end
end
assert(owedBy("Ow Er") == 400 and owedBy("Cred It") == -599 and owedBy("Ev En") == 0)
leader = false
assert(ns.ClearBalances():find("guild master"))
leader = true
wipe(msgs)
local problem, count = ns.ClearBalances()
assert(not problem and count == 2, tostring(problem))
assert(owedBy("Ow Er") == 0 and owedBy("Cred It") == 0 and owedBy("Ev En") == 0, "all zero")
assert(guild.members["Cred Alt"].payments.ba == 0 and guild.members["Cred It"].payments.ba == 301, "a credit paid by an alt")
assert(guild.members["Ev En"].payments.ba == 70 and not guild.members["Ev En"].corrected, "nothing to do for an even account")
assert(select(2, ns.ClearBalances()) == 0, "once")
local cleared = 0
for _, text in ipairs(msgs) do if text:find("^C:") then cleared = cleared + 1 end end
assert(cleared == 3, "announced to everyone: " .. cleared)

-- withdrawing and depositing the same gold again doesn't build credit
newcomer()
delayed = nil
leader, myRank = true, 0
roster = { { "Jo-Smith", 0 }, { "Off-Icer", 1 }, { "Loo-Per", 3 }, { "Bank-Er", 1 } }
assert(ns.SaveSettings("10", "lqvac", "1") == nil)
receive("T:dd:10000:1000:0:0", "Loo-Per")
receive("T:de:10000:1000:0:0", "Bank-Er")
local looper, banker = guild.members["Loo Per"], guild.members["Bank Er"]
local function paidOf(name) return select(3, totals(name)) end
openBank()
bankLog = { { "deposit", "Al-Bee", 5, 0 } }
fire("GUILDBANKLOG_UPDATE")
local function logged(kind, name, amount)
	bankLog[#bankLog + 1] = { kind, name, amount, 0 }
	fire("GUILDBANKLOG_UPDATE")
end
for _ = 1, 3 do
	looper.sent = (looper.sent or 0) + 1000
	logged("deposit", "Loo-Per", 1000)
	logged("withdraw", "Loo-Per", 1000)
end
logged("deposit", "Loo-Per", 1000)
assert(paidOf("Loo Per") == 1000 and owed("Loo Per") == 0, "the same gold counts once: " .. paidOf("Loo Per"))
assert(ns.Pending(looper) == 0, "a withdrawal never shows as a deposit waiting for approval")
logged("withdraw", "Loo-Per", 400)
assert(paidOf("Loo Per") == 600 and owed("Loo Per") == 400, "taking tax back out owes it again")
-- an officer takes guild gold out for the guild, then pays their tax
logged("withdraw", "Bank-Er", 50000)
logged("deposit", "Bank-Er", 1000)
assert(paidOf("Bank Er") == -49000 and owed("Bank Er") == 50000, "every withdrawal counts, below zero too: " .. paidOf("Bank Er"))
-- other officers hear it
wipe(msgs)
receive("?", "Off-Icer") tick()
local sent = table.concat(msgs, "|")
assert(sent:find("D:[^|]*Loo Per=" .. looper.withdrawn), sent)
leader, myRank = false, 1
looper.withdrawn = nil
receive("D:Loo Per=3400", "Thief-Guy")
assert(not looper.withdrawn, "only from those who confirm")
receive("D:Loo Per=3400", "Off-Icer")
assert(looper.withdrawn == 3400 and paidOf("Loo Per") == 600)
receive("D:Loo Per=10", "Off-Icer")
assert(looper.withdrawn == 3400, "and only grows")
-- the guild master's recount follows the log in order
leader, myRank = true, 0
looper.withdrawn = 0
local problem, count = ns.Recount()
assert(not problem and paidOf("Loo Per") == 600 and paidOf("Bank Er") == -49000, tostring(problem) .. " " .. paidOf("Loo Per"))
assert(not looper.withdrawn and looper.payments.ba == 600, "a correction sets the total, withdrawals included")
logged("withdraw", "Loo-Per", 100)
assert(paidOf("Loo Per") == 500, "and later withdrawals count from there: " .. paidOf("Loo Per"))

-- a negative total survives a correction and keeps counting from there
banker.withdrawn = 0
assert(not ns.Recount() and paidOf("Bank Er") == -49000 and banker.payments.ba == 0 and banker.withdrawn == 49000)
local negative
for _, text in ipairs(msgs) do negative = text:match("^C:Bank Er:%-49000:.+") or negative end
assert(negative, "sent as a negative correction")
logged("deposit", "Bank-Er", 2000)
logged("withdraw", "Bank-Er", 500)
assert(paidOf("Bank Er") == -47500, paidOf("Bank Er"))
leader, myRank = false, 1
banker.corrected, banker.payments, banker.withdrawn = nil, { ba = 70000 }, nil
receive(negative, "Thief-Guy")
assert(paidOf("Bank Er") == -49000, "other addons take it too")

-- payment totals from addons that could count a deposit twice are ignored
newcomer()
delayed = nil
ns.PAYMENT_VERSION = "0.6.4"
leader, myRank = false, 1
roster = { { "Boss-Man", 0 }, { "Old-Off", 1 }, { "New-Off", 1 }, { "Pay-Er", 3 }, { "Jo-Smith", 1 } }
receive("T:ab:10000:1000:0:500", "Pay-Er")
local pay = guild.members["Pay Er"]
receive("Q:Pay Er=1000,A B=1,C D=1,E F=1", "Old-Off")
receive("P:Pay Er:ba:1000", "Old-Off")
assert(not pay.payments.ba, "an addon that never said its version")
receive("N:0.6.3", "Old-Off")
receive("Q:Pay Er=1000,A B=1,C D=1,E F=1", "Old-Off")
receive("D:Pay Er=1", "Old-Off")
assert(not pay.payments.ba and not pay.withdrawn, "nor an older one")
receive("N:0.6.4", "New-Off")
receive("Q:Pay Er=500,A B=1,C D=1,E F=1", "New-Off")
assert(pay.payments.ba == 500, "a fixed one counts")
receive("N:0.7", "Boss-Man")
receive("P:Pay Er:ba:600", "Boss-Man")
assert(pay.payments.ba == 600, "and newer ones")
-- a correction an older version received, then the update
pay.corrected, pay.payments, pay.logPaid, pay.logOffset, pay.base = { total = 300, sent = 0, serial = 5, signature = "x" }, { ba = 300 }, nil, nil, 300
openBank()
bankLog = { { "deposit", "Al-Bee", 5, 0 } }
fire("GUILDBANKLOG_UPDATE")
bankLog[2] = { "deposit", "Pay-Er", 50, 0 }
fire("GUILDBANKLOG_UPDATE")
assert(pay.payments.ba == 350, "counted from the correction, not twice: " .. pay.payments.ba)
trustAll()

-- a crash isn't playing without the addon, when a guildmate saw the session
newcomer()
leader, myRank = false, 3
roster = { { "Boss-Man", 0 }, { "Jo-Smith", 3 }, { "Wit-Ness", 3 } }
StoolTrackerDB.played = { ["Jo Smith"] = 5000 }
played = 5000 + 3600
local mineBefore = mine().off or 0
money = money + 777
delayed = {}
wipe(msgs)
fire("PLAYER_LOGIN")
local function runTimers() while delayed[1] do table.remove(delayed, 1)() end end
local asked
while not asked and delayed[1] do -- up to the login asking
	table.remove(delayed, 1)()
	asked = table.concat(msgs, "|"):match("V:%x+:%d+")
end
assert(asked, "asks whether anyone knows more of us")
receive("F:Jo Smith", "Wit-Ness")
runTimers()
assert((mine().off or 0) == mineBefore and mine().untracked == 0, "a crash: neither time nor gold is flagged")
-- without an answer it still counts
StoolTrackerDB.played = { ["Jo Smith"] = 9000 }
played = 9000 + 1200
money = money + 300
fire("PLAYER_LOGOUT")
StoolTrackerDB.money["Jo Smith"] = money - 300
StoolTrackerDB.played["Jo Smith"] = 9000
delayed = {}
fire("PLAYER_LOGIN")
runTimers()
assert((mine().off or 0) == mineBefore + 1200 and mine().untracked == 300, "no answer: time and gold count " .. tostring(mine().off))
-- answering someone else's question
delayed = {}
receive("T:ee:5000:500:0:0", "Wit-Ness")
wipe(msgs)
receive("V:ee:5000", "Wit-Ness")
receive("V:ef:1", "Wit-Ness")
assert(#delayed == 0, "nothing to say when we know no more")
receive("V:ee:4000", "Wit-Ness")
assert(#delayed == 1)
runTimers()
assert(table.concat(msgs, "|"):find("F:Wit Ness", 1, true), "tells them")
receive("V:ee:4000", "Wit-Ness") receive("F:Wit Ness", "Boss-Man")
wipe(msgs) runTimers()
assert(not table.concat(msgs, "|"):find("F:", 1, true), "unless someone else already did")
delayed = nil

-- the guild master dismisses a red name
newcomer()
delayed = nil
leader, myRank = true, 0
roster = { { "Jo-Smith", 0 }, { "Cra-Sher", 3 }, { "Off-Icer", 1 } }
assert(ns.SaveSettings("10", "lqvac", "1") == nil)
receive("T:fa:5000:500:777:0", "Cra-Sher")
receive("U:fa:3600:1", "Cra-Sher")
local crasher = guild.members["Cra Sher"]
local function flagged() local gold, off = ns.Flagged(crasher) return gold, off end
assert(select(1, flagged()) == 777 and select(2, flagged()) == 3600)
wipe(msgs)
assert(ns.Dismiss("Cra Sher") == nil)
assert(flagged() == 0 and select(2, flagged()) == 0, "nothing red any more")
local dismissal
for _, text in ipairs(msgs) do dismissal = text:match("^DS:.+") or dismissal end
assert(dismissal and dismissal:find("^DS:Cra Sher:777:3600:"), tostring(dismissal))
receive("U:fa:3700:2", "Cra-Sher")
assert(select(2, flagged()) == 100, "anything new shows again")
-- other addons take it, and nobody can fake one
leader, myRank = false, 1
crasher.dismissed = nil
receive((dismissal:gsub(":777:", ":99999:")), "Thief-Guy")
assert(flagged() == 777, "a changed one is refused")
receive(dismissal, "Thief-Guy")
assert(flagged() == 0 and select(2, flagged()) == 100)
wipe(msgs)
receive("?", "Off-Icer") tick()
assert(table.concat(msgs, "|"):find("DS:Cra Sher:", 1, true), "passed on to whoever logs in")
assert(ns.Dismiss("Cra Sher"):find("guild master"))

-- a deposit that failed isn't counted when the same amount is spent later
newcomer()
delayed = nil
leader, myRank = false, 3
roster = { { "Boss-Man", 0 }, { "Jo-Smith", 3 } }
guild.members["Jo Smith"] = { installs = { [StoolTrackerDB.install] = { earned = 10000, tax = 1000, untracked = 0 } }, payments = {}, sent = 0 }
local jo = guild.members["Jo Smith"]
hooks.DepositGuildBankMoney(700)
now = now + 60
money = money - 700 fire("PLAYER_MONEY")
assert(jo.sent == 0, "spending the same amount a minute later isn't a deposit")
hooks.DepositGuildBankMoney(700)
money = money - 700 fire("PLAYER_MONEY")
assert(jo.sent == 700, "a deposit that goes through still counts")
-- paying with the bank closed says so
local before = #printed
local shown = GuildBankFrame.IsShown
GuildBankFrame.IsShown = function() return false end
StaticPopupDialogs.STOOLTRACKER_PAY.OnAccept(nil, { amount = 5 })
GuildBankFrame.IsShown = shown
assert(#printed == before + 1 and printed[#printed]:find("closed"), "tells the player")
-- what the money log shows, for approving
myRank = 1
openBank()
bankLog = { { "deposit", "Jo-Smith", 100, 2 }, { "deposit", "Al-Bee", 5, 1 }, { "deposit", "Jo-Smith", 200, 0 } }
fire("GUILDBANKLOG_UPDATE")
assert(ns.LogDeposits("Jo Smith", 3) == "200, 100" and ns.LogDeposits("Jo Smith", 1) == "200" and ns.LogDeposits("No Body", 3) == "none")

-- after a correction or Clear Balances, a deposit is pending for its own amount only
newcomer()
delayed = nil
leader, myRank = true, 0
roster = { { "Jo-Smith", 0 } }
assert(ns.SaveSettings("10", "lqvac", "1") == nil)
guild.members["Jo Smith"] = { installs = { [StoolTrackerDB.install] = { earned = 9000000, tax = 900000, untracked = 0 } }, payments = {}, sent = 21416 }
local self = guild.members["Jo Smith"]
assert(ns.CorrectPayment("Jo Smith", 308180) == nil)
hooks.DepositGuildBankMoney(48512)
money = money - 48512 fire("PLAYER_MONEY")
assert(self.sent == 21416 + 48512 and ns.Pending(self) == 48512, "pending is the deposit: " .. ns.Pending(self))
ns.Approve("Jo Smith", select(3, totals("Jo Smith")) + ns.Pending(self))
assert(select(3, totals("Jo Smith")) == 308180 + 48512 and ns.Pending(self) == 0, "approving adds just that")

-- a deposit by a corrected member is passed on with the correction, and so is a withdrawal
newcomer()
delayed = nil
leader, myRank = true, 0
roster = { { "Jo-Smith", 0 }, { "Fix-Ed", 3 } }
assert(ns.SaveSettings("10", "lqvac", "1") == nil)
receive("T:fe:10000:1000:0:0", "Fix-Ed")
assert(ns.CorrectPayment("Fix Ed", 500) == nil)
local serial = guild.members["Fix Ed"].corrected.serial
openBank()
bankLog = { { "deposit", "Al-Bee", 5, 0 } }
fire("GUILDBANKLOG_UPDATE")
wipe(msgs)
bankLog[2] = { "deposit", "Fix-Ed", 300, 0 }
bankLog[3] = { "withdraw", "Fix-Ed", 40, 0 }
fire("GUILDBANKLOG_UPDATE")
local out = table.concat(msgs, "|")
assert(out:find("Q:Fix Ed=800@" .. serial, 1, true) and out:find("D:Fix Ed=40@" .. serial, 1, true), out)
assert(not out:find("P:Fix Ed", 1, true) and not out:find("E:Fix Ed", 1, true), "nothing another addon would ignore")
-- no answer to /played before logging out: next time doesn't count it all
StoolTrackerDB.played = { ["Jo Smith"] = 100 }
local realRequest = RequestTimePlayed
RequestTimePlayed = function() end
fire("PLAYER_LOGIN")
fire("PLAYER_LOGOUT")
RequestTimePlayed = realRequest
assert(StoolTrackerDB.played["Jo Smith"] == nil, "no stale figure kept")

-- guild repairs show as withdrawals, and don't count against what was paid
newcomer()
delayed = nil
leader, myRank = false, 3
roster = { { "Boss-Man", 0 }, { "Jo-Smith", 3 }, { "Fix-Er", 3 } }
wipe(msgs)
repairCost = 151
hooks.RepairAllItems(true)
repairCost = 99
hooks.RepairAllItems(false) -- paid ourselves
hooks.RepairAllItems(true)
assert(guild.members["Jo Smith"].repaired == 250, "our guild repairs are counted")
assert(table.concat(msgs, "|"):find("RP:250", 1, true), "sent at once")
-- an officer reading the log
myRank = 1
receive("T:fa:10000:1000:0:1000", "Fix-Er")
receive("RP:700", "Fix-Er")
receive("X:Fix Er:RP:99999", "Thief-Guy")
local fixer = guild.members["Fix Er"]
assert(fixer.repaired == 700, "only from the member")
openBank()
bankLog = { { "deposit", "Al-Bee", 5, 0 } }
fire("GUILDBANKLOG_UPDATE")
for _, entry in ipairs({ { "deposit", "Fix-Er", 1000, 0 }, { "withdraw", "Fix-Er", 400, 0 }, { "withdraw", "Fix-Er", 300, 0 }, { "withdraw", "Fix-Er", 500, 0 } }) do
	bankLog[#bankLog + 1] = entry
	fire("GUILDBANKLOG_UPDATE")
end
assert(select(3, totals("Fix Er")) == 500, "700 of repairs aren't withdrawals, the rest is: " .. select(3, totals("Fix Er")))
-- the guild master's recount does the same
leader, myRank = true, 0
assert(ns.SaveSettings("10", "lqvac", "1") == nil)
fixer.withdrawn = nil
local problem = ns.Recount()
assert(not problem and select(3, totals("Fix Er")) == 500, tostring(problem) .. " " .. select(3, totals("Fix Er")))
io.write("ok", string.char(10))
