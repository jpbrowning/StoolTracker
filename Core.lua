local addonName, ns = ...
if ns.off then return end -- a second copy, see Ed25519.lua

ns.VERSION = C_AddOns.GetAddOnMetadata(addonName, "Version") or "0"

local PREFIX = "StoolTracker"
local BANK = "ba" -- payment id for guild bank deposits, must be hex
local MIN_PROMPT = 500 -- copper; don't nag about less than 5 silver
local DEFAULT_RANKS = "1" -- digits, rank indexes that confirm payments besides the guild master (0)
local ALTS_SECONDS = 60 -- how often to pass on our other characters
local ANSWER_SECONDS = 60 -- after someone answered a history request, others leave the same one alone this long
local RETRY_SECONDS = 5 -- after the game refused a message for sending too many
local HISTORY_ANSWERS = 3 -- ask for the history at each login until this many answers are complete
local HISTORY_MONTHS = 3 -- sent to someone new, besides all-time totals
local HISTORY_RETRY = 120 -- seconds without a history message before asking again, longer than ANSWER_SECONDS
local MAX_COPPER = 1e12
local BANK_LOG_SIZE = 25 -- money log entries the game keeps
local OFF_SECONDS = 120 -- played time unaccounted for before it counts as played without the addon
local CRASH_SECONDS = 20 -- after login, how long guildmates have to say the last session ran with the addon
local EXPECT_SECONDS = 5 -- how long after a mail/quest/trade/bank take its gold can still arrive
local DEFAULT_KINDS = "lqvac"
local TRANSFERS = "gmrt" -- from other players: only counted as earned when taxed
local NEVER = "x" -- refunds and bank withdrawals

ns.MAX_BRACKETS = 5
ns.PAYMENT_VERSION = "0.6.4" -- older versions could count a deposit more than once, so their payment totals are ignored

ns.KINDS = { -- letter saved and sent, label
	{ "l", "Loot" },
	{ "q", "Quest rewards" },
	{ "v", "Vendor sales" },
	{ "a", "Auction sales" },
	{ "c", "COD payments" },
	{ "g", "Mail from guild members" },
	{ "m", "Mail from non-guild members" },
	{ "r", "Trades with guild members" },
	{ "t", "Trades with non-guild members" }, -- before 0.6: all trades
}

ns.Refresh = function() end -- replaced by UI.lua, redraws soon
ns.Redraw = function() end -- at once

-- Forever characters are "First Surname"; chat and roster APIs may return "First-Surname".
local function Key(name)
	return (name:gsub("%-", " "))
end

local function MyKey()
	local first, surname = UnitName("player")
	return surname and surname ~= "" and first .. " " .. surname or first
end

-- Saved data for the current guild, or nil when unguilded or not loaded yet.
function ns.Guild()
	local name, _, _, realm = GetGuildInfo("player")
	if not name then return end
	local id = name .. "-" .. (realm or GetNormalizedRealmName() or "")
	local guild = StoolTrackerDB[id]
	if not guild then
		guild = { rate = 0, members = {} }
		StoolTrackerDB[id] = guild
	end
	return guild
end

-- A member's totals are kept per install (a random id for each saved data file) and merged by
-- maximum, so a wiped or edited file can only add to what others already know, never lower it.
--   installs[id] = { earned, tax, untracked, kinds, months = { [month] = { earned, tax, kinds } } }
--   repaired = what the member's guild repairs cost, by their own addon: the money log shows those as withdrawals
--   kinds = { [letter from ns.KINDS] = earned }   off, offTimes = seconds and times played without the addon   payments[id] = copper confirmed deposited, withdrawn = confirmed taken back
local function Member(guild, key)
	local member = guild.members[key]
	if not member or not member.installs then
		local old = key == MyKey() and member -- 1.0 data: keep our own, others resend theirs
		member = { installs = {}, payments = {}, sent = 0 }
		if old then
			member.installs[StoolTrackerDB.install] = { earned = old.earned, tax = old.tax, untracked = 0 }
		end
		guild.members[key] = member
	end
	return member
end

local function Install(member, id)
	member.installs[id] = member.installs[id] or { earned = 0, tax = 0, untracked = 0 }
	return member.installs[id]
end

-- Records passed on by someone who can't vouch for them are marked relayed. They only fill in for characters
-- we know nothing about first hand, and make way as soon as we do.
local function FirstHand(member)
	for _, install in pairs(member.installs or {}) do
		if not install.relayed then return true end
	end
	return false
end

local function DropRelayed(member)
	for id, install in pairs(member.installs) do
		if install.relayed then
			member.installs[id] = nil
			member.sent = 0
		end
	end
	member.relayedAlts = nil
end

-- Whether version a is newer than b, like "0.5.10" and "0.5.9".
function ns.Newer(a, b)
	local x, y = {}, {}
	for n in a:gmatch("%d+") do x[#x + 1] = tonumber(n) end
	for n in b:gmatch("%d+") do y[#y + 1] = tonumber(n) end
	for i = 1, math.max(#x, #y) do
		if (x[i] or 0) ~= (y[i] or 0) then return (x[i] or 0) > (y[i] or 0) end
	end
	return false
end

-- The member's addon version when it is older than ours: "older" for versions that don't send it.
function ns.OldVersion(name, member)
	if StoolTrackerDB.money[name] then return end -- our own characters run this copy
	if member.version then return ns.Newer(ns.VERSION, member.version) and member.version or nil end
	return FirstHand(member) and "older" or nil
end

-- Whether payment totals from that member's addon can be believed.
local function CountsRight(guild, key)
	local member = guild.members[key]
	return key == MyKey() or not ns.Newer(ns.PAYMENT_VERSION, member and member.version or "0") -- versions before 0.5.9 never say theirs
end

local function Names(member, alt)
	return member.alts and member.alts[alt] or member.relayedAlts and not FirstHand(member) and member.relayedAlts[alt]
end

ns.MONTHS = 12 -- kept

-- The current month as a running number, in Pacific time so that every client agrees.
function ns.Month()
	-- April to November start in daylight time (UTC-7), the other months in standard time (UTC-8)
	local now = date("!*t", GetServerTime() - 7 * 3600)
	if now.month < 4 or now.month > 11 then now = date("!*t", GetServerTime() - 8 * 3600) end
	return now.year * 12 + now.month - 1
end

-- This account's own months. Gold from before the history started counts in its first month.
local function Months(install)
	install.months = install.months or { [ns.Month()] = { earned = install.earned, tax = install.tax } }
	return install.months
end

-- Returns earned and tax in that month, tax from that month on, and tax of installs without a history.
local function MonthTotals(member, month)
	local earned, tax, since, undated = 0, 0, 0, 0
	for _, install in pairs(member.installs or { member }) do
		if install.months then
			local later = 0
			for n, entry in pairs(install.months) do
				if n == month then earned, tax = earned + entry.earned, tax + math.min(entry.tax, install.tax) end
				if n >= month then later = later + entry.tax end
			end
			since = since + math.min(math.ceil(later), install.tax) -- up, so a fraction never looks overdue
		else
			undated = undated + install.tax
		end
	end
	return earned, math.ceil(tax), since, undated
end

-- How these characters earned their gold, in that month or over all time: a list of { label, amount } and the total.
function ns.Breakdown(guild, names, month)
	local amounts, total = {}, 0
	for _, name in ipairs(names) do
		local member = guild.members[name]
		for _, install in pairs(member and (member.installs or { member }) or {}) do
			local source = install
			if month then source = install.months and install.months[month] end
			if source then
				total = total + source.earned
				for kind, amount in pairs(source.kinds or {}) do amounts[kind] = (amounts[kind] or 0) + amount end
			end
		end
	end
	local list, rest = {}, total
	for i, kind in ipairs(ns.KINDS) do
		local amount = amounts[kind[1]] or 0
		list[i] = { kind[2], amount }
		rest = rest - amount
	end
	if rest > 0 then list[#list + 1] = { "Earned before sources were recorded", rest } end
	return list, total
end

-- Returns earned, tax, confirmed payments and untracked gold.
function ns.Totals(member)
	-- 1.0 data: shown until that character logs in or resends, which replaces it
	if not member.installs then return member.earned, math.floor(member.tax), 0, 0 end
	local earned, tax, paid, untracked = 0, 0, 0, 0
	for _, install in pairs(member.installs) do
		earned, tax, untracked = earned + install.earned, tax + install.tax, untracked + install.untracked
	end
	for _, amount in pairs(member.payments) do paid = paid + amount end
	return earned, math.floor(tax), paid - (member.withdrawn or 0), untracked
end

-- Confirmed deposits alone, before withdrawals.
local function Deposits(member)
	local total = 0
	for _, amount in pairs(member.payments or {}) do total = total + amount end
	return total
end

-- What the member says they deposited that isn't confirmed yet. Only a label: the
-- member reports it themselves, so it never lowers the debt.
function ns.Pending(member)
	local paid = Deposits(member) -- a withdrawal isn't a deposit waiting to be confirmed
	local fixed = member.corrected -- the guild master set what was paid when the member had reported fixed.sent
	if fixed then return math.max(0, (member.sent or 0) - fixed.sent - (paid - math.max(0, fixed.total))) end
	return math.max(0, (member.sent or 0) - paid)
end

-- Rows grouped by account, the main first. Two characters are linked only when each one
-- named the other (see Names), so nobody can put their bill on someone else's account.
-- With a month, only that month's earnings and bill: payments cover the oldest tax first.
function ns.Groups(guild, month)
	local now = ns.Month()
	local ranks, levels = {}, {}
	for i = 1, GetNumGuildMembers() do
		local name, _, rankIndex, level = GetGuildRosterInfo(i)
		if name then ranks[Key(name)], levels[Key(name)] = rankIndex, level end
	end
	local list, seen = {}, {}
	for first in pairs(guild.members) do
		local group = { tax = 0, paid = 0, pending = 0 }
		local monthTax, since, undated = 0, 0, 0
		local queue = { first }
		while #queue > 0 do
			local name = table.remove(queue)
			if not seen[name] then
				seen[name] = true
				local member = guild.members[name]
				local earned, tax, paid, untracked = ns.Totals(member)
				local pending = ns.Pending(member)
				local monthEarned, t, s, u = MonthTotals(member, month or now)
				monthTax, since, undated = monthTax + t, since + s, undated + u
				if month then earned = monthEarned end
				local shownTax = month and t or tax
				group[#group + 1] = {
					name = name, earned = earned, tax = shownTax, paid = paid, pending = pending, untracked = untracked,
					rank = ranks[name] or math.huge, level = levels[name] or 0,
				}
				group.tax, group.paid, group.pending = group.tax + tax, group.paid + paid, group.pending + pending
				for _, alts in ipairs({ member.alts or {}, member.relayedAlts or {} }) do
					for alt in pairs(alts) do
						local other = guild.members[alt]
						if other and Names(member, alt) and Names(other, name) then queue[#queue + 1] = alt end
					end
				end
			end
		end
		if #group > 0 then
			local owed, before = group.tax - group.paid, group.tax - since
			group.owed = owed
			-- tax without a date is never overdue, and is paid first
			group.overdue = math.max(0, math.floor(math.min(owed, before - undated, before - group.paid)))
			if month then
				group.owed = math.max(0, math.min(owed, monthTax, before + monthTax - group.paid))
				group.tax, group.paid, group.pending = monthTax, monthTax - group.owed, 0
				group.overdue = month < now and group.owed or 0
			end
			table.sort(group, function(a, b)
				if a.rank ~= b.rank then return a.rank < b.rank end
				if a.level ~= b.level then return a.level > b.level end
				return a.name < b.name
			end)
			list[#list + 1] = group
		end
	end
	table.sort(list, function(a, b)
		if a.owed ~= b.owed then return a.owed > b.owed end
		return a[1].name < b[1].name
	end)
	return list
end

function ns.Taxes(guild, kind)
	return (guild.kinds or DEFAULT_KINDS):find(kind, 1, true) ~= nil
end

-- Returns the rate, or nil and the reason. Also checks settings received from other clients.
local function ParseRate(rate)
	rate = strtrim(rate)
	if not rate:match("^%d+%.?%d*$") or tonumber(rate) > 100 then
		return nil, "Enter a rate from 0 to 100."
	end
	return tonumber(rate)
end

-- Takes a list of { from in copper, rate text }. Returns it sorted with number rates, or nil and the reason.
local function ParseBrackets(list)
	local brackets = {}
	for i, entry in ipairs(list) do
		local rate, problem = ParseRate(entry[2])
		if not rate then return nil, problem end
		brackets[i] = { entry[1], rate }
	end
	if #brackets == 0 then return nil, "Add at least one bracket." end
	if #brackets > ns.MAX_BRACKETS then return nil, "Too many brackets." end
	table.sort(brackets, function(a, b) return a[1] < b[1] end)
	for i, bracket in ipairs(brackets) do
		if bracket[1] > MAX_COPPER then return nil, "That amount is too high." end
		if i > 1 and bracket[1] == brackets[i - 1][1] then return nil, "Two brackets start at the same amount." end
	end
	return brackets
end

-- The brackets in a message, or nil.
local function ReadBrackets(text)
	local list = {}
	for part in text:gmatch("[^,]+") do
		local from, rate = part:match("^(%d+)=([%d%.]+)$")
		if not from then return end
		list[#list + 1] = { tonumber(from), rate }
	end
	return (ParseBrackets(list))
end

-- Tax on amount when base was already earned this month.
function ns.Tax(guild, base, amount)
	if not guild.useBrackets then return amount * guild.rate / 100 end
	local tax = 0
	for i, bracket in ipairs(guild.brackets) do
		local following = guild.brackets[i + 1]
		local from, to = math.max(base, bracket[1]), math.min(base + amount, following and following[1] or math.huge)
		if to > from then tax = tax + (to - from) * bracket[2] / 100 end
	end
	return tax
end

-- Taxable gold this account earned this month. base is never synced, so others can't change it.
local function MonthBase(guild, month)
	local base = 0
	for _, member in pairs(guild.members) do
		local install = member.installs and member.installs[StoolTrackerDB.install]
		local entry = install and install.months and install.months[month]
		base = base + (entry and entry.base or 0)
	end
	return base
end

---------- Income ----------

local lastMoney
local expected, expectExpires = {}, 0
local merchantUntil = 0
local tradeIn, tradeKind = 0, "t"
local pendingDeposit, depositUntil -- a deposit on its way, and until when
local DEPOSIT_SECONDS = 10 -- a deposit the game hasn't taken by then failed
local pendingBuyback -- shortcut: one at a time, queue them if buybacks faster than the server answers get missed
local dirty, settingsDirty, altsDirty = false, false, false
local versionDirty, warned = false, false
local gapGold, gapOff, gapsDone, crashed = 0, 0, false, false -- see ApplyGaps
local ledger = {} -- names whose confirmed records we must send: true for all, "P" for payments only
local Broadcast
local SendWithdrawals -- below

-- Gold about to arrive from a known source.
local function Expect(kind, amount)
	if GetTime() > expectExpires then wipe(expected) end
	if amount > 0 then expected[#expected + 1] = { kind = kind, amount = amount } end
	expectExpires = GetTime() + EXPECT_SECONDS
end

local function Count(guild, kind, amount)
	if guild.waiting then -- counted by Release, once we know how it is taxed
		if amount <= 0 or kind == NEVER then return end
		local me = Member(guild, MyKey())
		me.held = me.held or {}
		me.held[kind] = (me.held[kind] or 0) + amount
		return
	end
	local taxed = ns.Taxes(guild, kind)
	if amount <= 0 or kind == NEVER or not taxed and TRANSFERS:find(kind, 1, true) then return end
	local me = Member(guild, MyKey())
	if kind == "v" then
		local skip = math.min(amount, me.credit or 0)
		me.credit, amount = (me.credit or 0) - skip, amount - skip
	end
	local mine, now = Install(me, StoolTrackerDB.install), ns.Month()
	local months = Months(mine)
	local entry = months[now] or { earned = 0, tax = 0 }
	months[now] = entry
	for _, record in ipairs({ mine, entry }) do
		record.kinds = record.kinds or {}
		record.kinds[kind] = (record.kinds[kind] or 0) + amount
	end
	local tax = 0
	if taxed then
		tax = ns.Tax(guild, MonthBase(guild, now), amount)
		entry.base = (entry.base or 0) + amount
	end
	mine.earned, entry.earned = mine.earned + amount, entry.earned + amount
	mine.tax, entry.tax = mine.tax + tax, entry.tax + tax
	dirty = true
end

local function Release(guild)
	local me = guild.members[MyKey()]
	local held = me and not guild.waiting and me.held
	if not held then return end
	me.held = nil
	for kind, amount in pairs(held) do Count(guild, kind, amount) end
end

local function OnMoney()
	local money = GetMoney()
	local delta = money - lastMoney
	lastMoney = money
	StoolTrackerDB.money[MyKey()] = money
	if delta < 0 then
		local guild = ns.Guild()
		if pendingDeposit and GetTime() > depositUntil then pendingDeposit = nil end
		if guild and pendingDeposit and delta == -pendingDeposit then
			local me = Member(guild, MyKey())
			-- only what we reported: what was paid can be a correction or Clear Balances, which aren't deposits
			me.sent = me.sent + pendingDeposit
			pendingDeposit = nil
			dirty = true
			Broadcast()
			ns.Refresh()
		elseif guild and pendingBuyback and delta == -pendingBuyback then
			-- totals only grow, so the sale is undone by not counting as much of the next vendor sales
			local me = Member(guild, MyKey())
			me.credit = (me.credit or 0) + pendingBuyback
			pendingBuyback = nil
		end
		return
	end
	local guild = ns.Guild()
	local function take(kind, amount)
		amount = math.min(amount, delta)
		delta = delta - amount
		if guild then Count(guild, kind, amount) end
		return amount
	end
	if GetTime() > expectExpires then wipe(expected) end
	while delta > 0 and expected[1] do
		local entry = expected[1]
		entry.amount = entry.amount - take(entry.kind, entry.amount)
		if entry.amount == 0 then table.remove(expected, 1) end
	end
	tradeIn = tradeIn - take(tradeKind, tradeIn)
	-- shortcut: any other gold at a vendor counts as a sale, match item prices if party loot there matters
	take(GetTime() < merchantUntil and "v" or "l", delta)
	ns.Refresh()
end

local COD_SUBJECT = strtrim((COD_PAYMENT:gsub("%%s", "")))

local function IsGuildie(name)
	for i = 1, GetNumGuildMembers() do
		local member = GetGuildRosterInfo(i)
		if member and Key(member) == Key(name) then return true end
	end
end

local function OnTakeMail(index)
	local _, _, sender, subject, money, _, _, _, _, _, _, canReply = GetInboxHeaderInfo(index)
	if not money or money <= 0 then return end
	local invoice, _, _, _, _, deposit = GetInboxInvoiceInfo(index)
	if invoice == "seller" then
		deposit = math.min(deposit or 0, money)
		Expect(NEVER, deposit)
		Expect("a", money - deposit)
	elseif subject and subject:find(COD_SUBJECT, 1, true) then
		Expect("c", money)
	elseif canReply then
		Expect(sender and IsGuildie(sender) and "g" or "m", money)
	else
		Expect(NEVER, money) -- auction refunds can't be replied to
	end
end
hooksecurefunc("TakeInboxMoney", OnTakeMail)
hooksecurefunc("AutoLootMailItem", OnTakeMail)
hooksecurefunc("GetQuestReward", function() Expect("q", GetRewardMoney() or 0) end)
-- Guild repairs show in the money log as withdrawals: say how much of ours were repairs.
if RepairAllItems then
	hooksecurefunc("RepairAllItems", function(guildBank)
		local cost = GetRepairAllCost()
		local guild = guildBank and cost and cost > 0 and ns.Guild()
		if not guild then return end
		local me = Member(guild, MyKey())
		me.repaired = (me.repaired or 0) + cost
		dirty = true
		Broadcast() -- before an officer reads the log, or it counts as a withdrawal
	end)
end
hooksecurefunc("BuybackItem", function(index)
	local _, _, price = GetBuybackItemInfo(index)
	pendingBuyback = price
end)
if WithdrawGuildBankMoney then
	hooksecurefunc("WithdrawGuildBankMoney", function(amount) Expect(NEVER, amount) end)
end
if C_Bank and C_Bank.WithdrawMoney then
	hooksecurefunc(C_Bank, "WithdrawMoney", function(_, amount) Expect(NEVER, amount) end)
end

---------- Paying ----------

if DepositGuildBankMoney then
	hooksecurefunc("DepositGuildBankMoney", function(amount)
		pendingDeposit, depositUntil = amount, GetTime() + DEPOSIT_SECONDS
	end)
end

StaticPopupDialogs.STOOLTRACKER_PAY = {
	text = "You owe %s in guild tax.\n%s",
	button1 = "Pay Tax",
	button2 = "Later",
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
	OnAccept = function(_, data)
		if GuildBankFrame and GuildBankFrame:IsShown() then
			DepositGuildBankMoney(data.amount)
		else
			print("Stool Tracker: the guild bank closed, so nothing was paid. Open it again to pay.")
		end
	end,
}

local function Prompt()
	local guild = ns.Guild()
	if not guild then return end
	Member(guild, MyKey())
	local owed, overdue = 0, 0
	for _, group in ipairs(ns.Groups(guild)) do
		for _, entry in ipairs(group) do
			if entry.name == MyKey() then
				owed = group.owed - group.pending -- don't ask again for deposits that aren't confirmed yet
				overdue = math.min(owed, group.overdue - group.pending)
			end
		end
	end
	local amount = math.min(owed, GetMoney())
	if owed < MIN_PROMPT or amount <= 0 then return end
	StaticPopup_Show("STOOLTRACKER_PAY", GetMoneyString(owed),
		(overdue > 0 and GetMoneyString(overdue) .. " of it is overdue.\n" or "") .. "Deposit " .. GetMoneyString(amount) .. " in the guild bank?", { amount = amount })
end

---------- Confirming payments: clients of the guild master and the ranks they chose read the bank's money log, the guild master can also approve by hand ----------

-- Confirmed payments only grow, except by a correction from the guild master.
local function SetPaid(member, total)
	local paid = member.payments[BANK] or 0
	total = math.min(total, MAX_COPPER)
	member.payments[BANK] = math.max(paid, total)
end

local function Rank(key)
	for i = 1, GetNumGuildMembers() do
		local name, _, rankIndex = GetGuildRosterInfo(i)
		if name and Key(name) == key then return rankIndex end
	end
	return math.huge
end

function ns.Confirms(guild, rank)
	return rank == 0 or (guild.ranks or DEFAULT_RANKS):find(tostring(rank), 1, true) ~= nil
end

local function MyRank()
	return IsGuildLeader() and 0 or select(3, GetGuildInfo("player")) or math.huge
end

-- Raises what name has paid to total.
function ns.Approve(name, total)
	local guild = ns.Guild()
	if not guild or not IsGuildLeader() then return end
	local member = Member(guild, name)
	local _, _, paid = ns.Totals(member)
	if total <= paid then return end -- already confirmed
	SetPaid(member, (member.payments[BANK] or 0) + total - paid)
	ledger[name] = ledger[name] or "P"
	Broadcast()
	ns.Redraw()
end

StaticPopupDialogs.STOOLTRACKER_APPROVE = {
	text = "Approve this payment?\n%s\nCheck the guild bank's money log first: a member's addon could report too much.",
	button1 = "Approve",
	button2 = CANCEL,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
	OnAccept = function(_, data)
		for _, entry in ipairs(data) do ns.Approve(entry.name, entry.paid + entry.pending) end
	end,
}

-- Returns the money log, oldest first, or nil while names are still loading.
local function ReadBankLog()
	local log, ages = {}, {}
	for i = 1, GetNumGuildBankMoneyTransactions() do
		local kind, name, amount, years, months, days, hours = GetGuildBankMoneyTransaction(i)
		if not name and kind == "deposit" then return end
		log[i] = { kind = kind, name = name, amount = amount, id = ("%s:%s:%.0f"):format(kind, name or "", amount or 0) }
		ages[i] = ((years * 12 + months) * 30 + days) * 24 + hours
	end
	if #log > 1 and ages[1] < ages[#log] then
		local reversed = {}
		for i = #log, 1, -1 do reversed[#reversed + 1] = log[i] end
		log = reversed
	end
	return log
end

-- How many entries of the new log were already seen: its start matches the end of the old one.
local function Overlap(old, new)
	for length = math.min(#old, #new), 1, -1 do
		local same = true
		for i = 1, length do
			if old[#old - length + i] ~= new[i].id then
				same = false
				break
			end
		end
		if same then return length end
	end
	return 0
end


local function QueryLog()
	local guild = ns.Guild()
	if not guild or not ns.Confirms(guild, MyRank()) then return end
	QueryGuildBankLog(MAX_GUILDBANK_TABS + 1)
end

-- shortcut: the server keeps only the latest log entries, deposits that scroll off between visits are missed
-- What our own log reads prove a member paid: deposits we saw, counted once each by us, and never added to what
-- others confirmed. Their counts can only raise ours, so several readers can't add up the same deposit.
--   logPaid = deposits we counted, logOffset = logPaid when the guild master last corrected the member
local function LogPaid(member)
	local fixed = member.corrected
	return (fixed and math.max(0, fixed.total) or 0) + (member.logPaid or 0) - (member.logOffset or 0)
end

-- Withdrawals count in full, also an officer's for the guild: paid can go below zero.
local function LogTaken(member)
	local fixed = member.corrected
	return (fixed and math.max(0, -fixed.total) or 0) + (member.logTaken or 0) - (member.takenOffset or 0)
end

local function SetTaken(member, total)
	member.withdrawn = math.max(member.withdrawn or 0, math.min(total, MAX_COPPER))
	if member.withdrawn == 0 then member.withdrawn = nil end
end

local lastLog -- our last read, for a recount and for approving

-- The newest deposits by name in the money log we last read, as text, or nil when we haven't read it.
function ns.LogDeposits(name, count)
	if not lastLog then return end
	local found = {}
	for i = #lastLog, 1, -1 do
		local entry = lastLog[i]
		if entry.kind == "deposit" and entry.name and Key(entry.name) == name then
			found[#found + 1] = GetMoneyString(entry.amount, true)
			if #found == count then break end
		end
	end
	return #found > 0 and table.concat(found, ", ") or "none"
end

local function ConfirmDeposits()
	local guild = ns.Guild()
	local log = guild and ns.Confirms(guild, MyRank()) and ReadBankLog()
	if not log then return end
	local seen = guild.bankLog
	if seen and #seen > 0 and #log == 0 then return end
	lastLog = log
	local function Counted(key) -- the member, with logPaid started where earlier versions' reads left it
		local member = Member(guild, key)
		if not member.logPaid then
			-- before 0.6.1 a correction set base to its total: counting from there would count it twice
			member.logPaid = member.corrected and not member.logOffset and 0 or member.base or 0
			if member.corrected then member.logOffset = member.logOffset or 0 end
		end
		member.base, member.sentBase = nil, nil
		return member
	end
	local known = seen and Overlap(seen, log) or #log -- the first read only marks where to start
	if seen and known == 0 and #seen > 0 then
		print("Stool Tracker: the guild bank log has moved on since you last opened it, so some tax payments may be missing.")
	end
	local changed = {}
	for i = known + 1, #log do
		local entry = log[i]
		if entry.kind == "deposit" then
			local member = Counted(Key(entry.name))
			member.logPaid = member.logPaid + entry.amount
			SetPaid(member, LogPaid(member))
			changed[Key(entry.name)] = member
		elseif entry.kind == "withdraw" and entry.name then
			local member = Counted(Key(entry.name))
			local repair = math.min(entry.amount, math.max(0, (member.repaired or 0) - (member.repairsSeen or 0)))
			member.repairsSeen = (member.repairsSeen or 0) + repair -- repairs, not taking tax back
			member.logTaken = (member.logTaken or 0) + entry.amount - repair
			SetTaken(member, LogTaken(member))
			changed[Key(entry.name)] = member
		end
	end
	-- deposits from before our first read still count when the member reported them
	local totals = {}
	for _, entry in ipairs(log) do
		if entry.kind == "deposit" then totals[Key(entry.name)] = (totals[Key(entry.name)] or 0) + entry.amount end
	end
	for key, amount in pairs(totals) do
		local member = guild.members[key]
		if member and member.installs and not member.corrected and (member.sent or 0) > 0 then
			Counted(key)
			member.logPaid = math.max(member.logPaid, math.min(amount, member.sent))
			changed[key] = member
		end
	end
	for key, member in pairs(changed) do
		SetPaid(member, LogPaid(member))
		ledger[key] = ledger[key] or "P"
	end
	guild.bankLog = {}
	for i, entry in ipairs(log) do guild.bankLog[i] = entry.id end
	Broadcast()
	ns.Refresh()
end

---------- Sync: each client broadcasts its own totals and the settings ----------

local function Send(text)
	return C_ChatInfo.SendAddonMessage(PREFIX, text, "GUILD") == Enum.SendAddonMessageResult.Success
end

local function GuildMasterKey()
	for i = 1, GetNumGuildMembers() do
		local name, _, rankIndex = GetGuildRosterInfo(i)
		if name and rankIndex == 0 then return Key(name) end
	end
end

-- What others know, as short hashes, so that after a login only those who have something new answer.
local DIGITS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local BUCKETS, HASH_LETTERS = 60, 4 -- of payments, and letters for each

local function Hash(text, letters)
	local hash = 7
	for i = 1, #text do hash = (hash * 131 + text:byte(i)) % 2147483647 end
	local out = ""
	for _ = 1, letters do
		local digit = hash % 64
		out, hash = out .. DIGITS:sub(digit + 1, digit + 1), (hash - digit) / 64
	end
	return out
end

-- What name's client with that install id sends about its account. The same on both sides when nothing is missing.
local function AccountHash(guild, name, id)
	local names, month = { name }, ns.Month()
	for alt in pairs(guild.members[name].alts or {}) do names[#names + 1] = alt end
	table.sort(names)
	for i, key in ipairs(names) do
		local member = guild.members[key]
		local install = member and member.installs and member.installs[id]
		local entry = install and install.months and install.months[month]
		names[i] = install and ("%s:%.0f:%.0f:%.0f:%.0f:%.0f:%.0f"):format(key, install.earned, math.floor(install.tax),
			install.untracked, member.sent or 0, entry and entry.earned or 0, install.off or 0) or key
	end
	return Hash(name, 3) .. Hash(id .. table.concat(names, ";"), 3)
end

local function PaymentHashes(guild)
	local buckets = {}
	for i = 1, BUCKETS do buckets[i] = {} end
	local function Bucket(name)
		local sum = 0
		for i = 1, #name do sum = (sum * 131 + name:byte(i)) % 2147483647 end
		return sum % BUCKETS + 1
	end
	for name, member in pairs(guild.members) do
		local paid, taken = member.payments and member.payments[BANK] or 0, member.withdrawn or 0
		if paid > 0 or taken > 0 then table.insert(buckets[Bucket(name)], ("%s=%.0f/%.0f"):format(name, paid, taken)) end
	end
	for i, bucket in ipairs(buckets) do
		table.sort(bucket)
		buckets[i] = Hash(table.concat(bucket, ","), HASH_LETTERS)
	end
	return table.concat(buckets), Bucket
end

-- Asks everyone online for what we lack. Whatever doesn't get through only means more answers.
local function Ask(guild)
	local text, sent = "I:", 0
	for i = 1, GetNumGuildMembers() do
		local name, _, _, _, _, _, _, _, online = GetGuildRosterInfo(i)
		local member = name and online and guild.members[Key(name)]
		for id, install in pairs(member and Key(name) ~= MyKey() and member.installs or {}) do
			if not install.relayed and sent < 4 then
				text = text .. AccountHash(guild, Key(name), id)
				if #text > 248 then
					Send(text)
					text, sent = "I:", sent + 1
				end
			end
		end
	end
	if text ~= "I:" then Send(text) end
	if ns.Confirms(guild, MyRank()) then Send("L:" .. PaymentHashes(guild)) end
	Send("N:" .. ns.VERSION)
	Send("?")
end

-- Announces all payments, or with the hashes of someone else's only those that differ.
local function QueuePayments(guild, hashes)
	local ours, Bucket = PaymentHashes(guild)
	for name, member in pairs(guild.members) do
		if member.payments and member.payments[BANK] or member.withdrawn then
			local at = (Bucket(name) - 1) * HASH_LETTERS
			if not hashes or hashes:sub(at + 1, at + HASH_LETTERS) ~= ours:sub(at + 1, at + HASH_LETTERS) then
				ledger[name] = ledger[name] or "P"
			end
		end
	end
end

-- Announces names' payments, several to a message (Q) when there are many.
local function SendPayments(guild, names)
	local text, count, packed = "", 0, #names > 3
	for _, name in ipairs(names) do
		if guild.members[name] and guild.members[name].corrected then packed = true end -- only Q says which correction
	end
	local function Flush()
		if count == 0 then return true end
		if not Send(text) then return false end
		for i = 1, count do ledger[table.remove(names)] = nil end -- from the end, like they were added
		text, count = "", 0
		return true
	end
	for i = #names, 1, -1 do
		local name = names[i]
		local member = guild.members[name]
		local amount = member and member.payments and member.payments[BANK] or 0
		if packed then
			local part = ("%s=%.0f"):format(name, amount)
			if member and member.corrected then part = part .. "@" .. member.corrected.serial end
			if #text + #part > 250 and not Flush() then return end
			text = (count == 0 and "Q:" or text .. ",") .. part
		else
			text = ("P:%s:%s:%.0f"):format(name, BANK, amount)
		end
		count = count + 1
		if not packed and not Flush() then return end
	end
	Flush()
end

-- Announces names' confirmed withdrawals (D), several to a message, with the correction they follow.
function SendWithdrawals(guild, names)
	local text = ""
	for _, name in ipairs(names) do
		local member = guild.members[name]
		local part = ("%s=%.0f"):format(name, member.withdrawn)
		if member.corrected then part = part .. "@" .. member.corrected.serial end
		if text ~= "" and #text + #part > 250 then
			if not Send(text) then return false end
			text = ""
		end
		text = (text == "" and "D:" or text .. ",") .. part
	end
	return text == "" or Send(text)
end

local function SendRecords(guild, key)
	local member = guild.members[key]
	if not member or not member.installs then return true end
	for id, install in pairs(IsGuildLeader() and member.installs or {}) do
		if not Send(("E:%s:%s:%.0f:%.0f:%.0f"):format(key, id, install.earned, math.floor(install.tax), install.untracked)) then
			return false
		end
	end
	return true -- payments follow like everyone's, with the correction they belong to
end

local function TotalsText(id, install, sent)
	return ("T:%s:%.0f:%.0f:%.0f:%.0f"):format(id, install.earned, math.floor(install.tax), install.untracked, sent or 0)
end

-- Time played without the addon (U).
local function OffText(id, install)
	return ("U:%s:%.0f:%.0f"):format(id, install.off, install.offTimes or 1)
end

local function MonthText(id, month, entry) -- month 0 is all time
	local kinds = ""
	for kind, amount in pairs(entry.kinds or {}) do kinds = kinds .. ("%s%.0f"):format(kind, amount) end
	return ("M:%s:%d:%.0f:%.0f:%s"):format(id, month, entry.earned, math.ceil(entry.tax), kinds)
end

-- Records of other characters, passed on slowly so that they don't use up the game's message limit.
local outbox, queued = {}, {}

local function Queue(text)
	if queued[text] then return end
	queued[text] = true
	outbox[#outbox + 1] = text
end

local function Drain()
	if not outbox[1] or not IsInGuild() or not Send(outbox[1]) then return end
	queued[table.remove(outbox, 1)] = nil
end

local function QueueMember(name, member, fromMonth)
	local prefix = "X:" .. name .. ":"
	for id, install in pairs(member.installs or {}) do
		if not install.relayed then -- only what we know first hand
			Queue(prefix .. TotalsText(id, install, member.sent))
			Queue(prefix .. MonthText(id, 0, install))
			for month, entry in pairs(install.months or {}) do
				if month >= fromMonth then Queue(prefix .. MonthText(id, month, entry)) end
			end
		end
	end
	local text = "A:"
	for alt in pairs(member.alts or {}) do
		if #text + #alt > 200 then
			Queue(prefix .. text)
			text = "A:"
		end
		text = text .. alt .. ","
	end
	if text ~= "A:" then Queue(prefix .. text) end
end

-- This account's other characters, so that they needn't log in to be up to date.
local altsQueued
local altsWanted = false
local function QueueAlts(guild)
	altsWanted = true
	if altsQueued and GetTime() < altsQueued + ALTS_SECONDS then return end -- Broadcast tries again
	altsWanted, altsQueued = false, GetTime()
	for name in pairs(StoolTrackerDB.money) do
		local member = guild.members[name]
		if member and name ~= MyKey() then QueueMember(name, member, ns.Month() - 1) end
	end
end

-- One character in as few messages (Y) as possible: name and install, then its records without the install.
local function QueuePacked(name, member, fromMonth)
	local function Pack(id, records)
		local start = ("Y:%s:%s"):format(name, id)
		local text = start
		for _, record in ipairs(records) do
			record = record:gsub("^([TMU]):%x+:", "%1:")
			if #text + #record > 254 then
				Queue(text)
				text = start
			end
			text = text .. ";" .. record
		end
		if text ~= start then Queue(text) end
	end
	for id, install in pairs(member.installs or {}) do
		if not install.relayed then -- only what we know first hand
			local records = { TotalsText(id, install, member.sent), MonthText(id, 0, install) }
			if install.off then records[#records + 1] = OffText(id, install) end
			for month, entry in pairs(install.months or {}) do
				if month >= fromMonth then records[#records + 1] = MonthText(id, month, entry) end
			end
			Pack(id, records)
		end
	end
	local lists, text = {}, "A:"
	for alt in pairs(member.alts or {}) do
		if #text + #alt > 180 then
			lists[#lists + 1] = text
			text = "A:"
		end
		text = text .. alt .. ","
	end
	if text ~= "A:" then lists[#lists + 1] = text end
	Pack("0", lists)
end

-- Someone new asked for the guild's history: one client answers, the guild master's if possible.
local answered = {} -- when someone answered, by who asked

local answering = {} -- who each sender's history is for
local historyAsked, historyHeard -- whether our own is on its way, and when we last heard some

local function AskHistory(guild)
	historyAsked, historyHeard = true, GetTime()
	Send("J:" .. (guild.historyAt or ""))
end

-- How many complete answers we got ourselves.
local function Answers(guild)
	return guild.hasHistory == true and 1 or guild.hasHistory or 0 -- true up to 0.5.4
end

-- after is the last name they got, names are sent in order.
local function AnswerHistory(guild, key, after)
	if ns.Confirms(guild, MyRank()) then -- payments only count from those who confirm them
		QueuePayments(guild)
	end
	local delay = IsGuildLeader() and 1 or ns.Confirms(guild, MyRank()) and 3 + math.random() * 4 or 10 + math.random() * 20
	if guild.helped and guild.helped[key] then delay = delay + 35 end -- someone else may know more
	C_Timer.After(delay, function()
		guild = ns.Guild()
		if not guild or answered[key] and GetTime() < answered[key] + ANSWER_SECONDS then return end
		local present, names = {}, {}
		for i = 1, GetNumGuildMembers() do
			local name = GetGuildRosterInfo(i)
			if name then present[Key(name)] = true end
		end
		for name, member in pairs(guild.members) do
			if name ~= key and present[name] and FirstHand(member) then names[#names + 1] = name end
		end
		table.sort(names)
		if names[1] then
			Send("O:" .. key) -- at once, so that nobody else answers
			Queue("W:" .. key)
			for _, name in ipairs(names) do
				if name >= after then QueuePacked(name, guild.members[name], ns.Month() - HISTORY_MONTHS + 1) end -- the last one again, it may be incomplete
			end
			answered[key] = GetTime()
			guild.helped = guild.helped or {}
			guild.helped[key] = true
			Queue("Z:" .. key)
		end
	end)
end

-- Links this account's characters, locally and to the rest of the guild.
local function SendAlts(guild)
	local names = {}
	for name in pairs(StoolTrackerDB.money) do
		if guild.members[name] then names[#names + 1] = name end
	end
	for _, name in ipairs(names) do
		local member = guild.members[name]
		member.alts = member.alts or {}
		for _, alt in ipairs(names) do
			if alt ~= name then member.alts[alt] = true end
		end
	end
	local text = "A:"
	for _, name in ipairs(names) do
		if name ~= MyKey() then
			if #text + #name > 200 then -- the limit is 255, and others may pass it on
				if not Send(text) then return false end
				text = "A:"
			end
			text = text .. name .. ","
		end
	end
	return text == "A:" or Send(text)
end

local function BracketText(guild)
	local parts = {}
	for i, bracket in ipairs(guild.brackets or {}) do parts[i] = ("%.0f=%s"):format(bracket[1], bracket[2]) end
	return ("%d:%s"):format(guild.useBrackets and 1 or 0, table.concat(parts, ","))
end

local function SettingsText(guild)
	return ("%s:%s:%s:%s"):format(guild.rate, guild.kinds or DEFAULT_KINDS, guild.ranks or DEFAULT_RANKS, BracketText(guild))
end

-- The guild master's settings are signed (G: version, settings, signature), so anyone can pass them on.
-- The public key (K) comes along, with 1 when we have it from the guild master or an officer.
local function SendSettings(guild)
	if IsGuildLeader() and guild.configured then -- "configured" keeps a guild master who never set a tax from sending the defaults
		if not (Send(("S:%s:%s"):format(guild.rate, guild.kinds or DEFAULT_KINDS)) -- for versions up to 0.5.4
			and Send("R:" .. (guild.ranks or DEFAULT_RANKS))
			and (not guild.brackets or Send("B:" .. BracketText(guild)))) then return false end
	end
	local signed = guild.key and guild.signed
	return not signed or Send(("K:%d:%s"):format(guild.trust > 1 and 1 or 0, guild.key))
		and Send(("G:%.0f:%s:%s"):format(signed.version, signed.text, signed.signature))
end

local knownBy, paymentsOf = {}, {} -- by sender, what came just before their "?"
local crashAnswers = {} -- who we are about to tell their last session ran with the addon

-- Sends what's waiting in a few seconds instead of at the next 30-second round.
local soonAt = 0 -- when the next one is due
local function Soon(seconds)
	if GetTime() < soonAt then return end
	seconds = seconds or 1 + math.random() * 4 -- spread out, so that one answer can make others unnecessary
	soonAt = GetTime() + seconds
	C_Timer.After(seconds, Broadcast)
end

-- Signed corrections of confirmed payments (C), passed on by anyone. By name, the ones we owe someone.
local correctionsToSend = {}

-- Signed dismissals (DS): the guild master saw a member's untracked gold and time without the addon up to there.
local dismissalsToSend = {}

local function SendDismissals(guild)
	for name in pairs(dismissalsToSend) do
		local seen = guild.members[name] and guild.members[name].dismissed
		if seen and not Send(("DS:%s:%.0f:%.0f:%.0f:%s"):format(name, seen.untracked, seen.off, seen.serial, seen.signature)) then
			return false
		end
		dismissalsToSend[name] = nil
	end
	return true
end

local function SendCorrections(guild)
	for name in pairs(correctionsToSend) do
		local fixed = guild.members[name] and guild.members[name].corrected
		if fixed and not Send(("C:%s:%.0f:%.0f:%.0f:%s"):format(name, fixed.total, fixed.sent, fixed.serial, fixed.signature)) then
			return false
		end
		correctionsToSend[name] = nil
	end
	return true
end

function Broadcast()
	local guild = ns.Guild()
	if not guild then return end
	Release(guild)
	if next(correctionsToSend) and not SendCorrections(guild) then return Soon(RETRY_SECONDS) end
	if next(dismissalsToSend) and not SendDismissals(guild) then return Soon(RETRY_SECONDS) end
	if versionDirty and Send("N:" .. ns.VERSION) then versionDirty = false end
	if settingsDirty and SendSettings(guild) then settingsDirty = false end
	if dirty then
		local id = StoolTrackerDB.install
		local me = Member(guild, MyKey())
		local mine = Install(me, id)
		local sent = true
		local months, now = Months(mine), ns.Month()
		for n, entry in pairs({ [0] = mine, [now] = months[now], [now - 1] = altsDirty and months[now - 1] or nil }) do -- 0 is all time
			sent = sent and Send(MonthText(id, n, entry))
		end
		sent = sent and (not mine.off or Send(OffText(id, mine)))
		sent = sent and (not me.repaired or Send(("RP:%.0f"):format(me.repaired)))
		if sent and Send(TotalsText(id, mine, me.sent)) then
			dirty = false
		end
	end
	if altsDirty and not dirty and SendAlts(guild) then -- the totals above also need it
		altsDirty, altsWanted = false, true
	end
	if altsWanted then QueueAlts(guild) end
	local payments = {}
	for key, what in pairs(ledger) do
		if what == true then
			if not SendRecords(guild, key) then return Soon(RETRY_SECONDS) end -- at the game's limit, the rest waits
			local member = guild.members[key]
			ledger[key] = member and (member.payments and member.payments[BANK] or member.withdrawn) and "P" or nil
		end
		if ledger[key] then payments[#payments + 1] = key end
	end
	local takers = {}
	for _, name in ipairs(payments) do
		if guild.members[name] and guild.members[name].withdrawn then takers[#takers + 1] = name end
	end
	if not SendWithdrawals(guild, takers) then return Soon(RETRY_SECONDS) end
	SendPayments(guild, payments)
	if dirty or settingsDirty or altsDirty or next(ledger) then Soon(RETRY_SECONDS) end -- at the game's limit
end

-- Settings left out stay as they are.
local function Apply(guild, settings)
	for name, value in pairs(settings) do guild[name] = value end
	guild.configured, guild.waiting = true, nil
	ns.Refresh()
end

-- Where the guild's key came from (guild.trust).
local FROM_MEMBERS, FROM_OFFICER, FROM_MASTER = 1, 2, 3
local SETTLE_SECONDS = 20 -- how long someone new listens whether members agree on the key
local failed = {} -- senders of settings with a wrong signature
local confirmNewKey -- the guild that was warned about a new key

local function SetKey(guild, key, trust)
	if guild.key ~= key then
		guild.signed = nil
		wipe(failed)
	end
	guild.key, guild.trust = key, trust
end

local function SignedText(version, text)
	return ("StoolTracker:%s:%.0f:%s"):format((GetGuildInfo("player")), version, text)
end

local function CorrectionText(name, total, sent, serial)
	return ("StoolTracker:%s:correct:%s:%.0f:%.0f:%.0f"):format((GetGuildInfo("player")), name, total, sent, serial)
end

local function DismissText(name, untracked, off, serial)
	return ("StoolTracker:%s:dismiss:%s:%.0f:%.0f:%.0f"):format((GetGuildInfo("player")), name, untracked, off, serial)
end

-- A dismissal from anyone: applies when the guild master signed it and it is newer than ours.
local function OnDismissal(guild, name, untracked, off, serial, signature)
	local member = Member(guild, name)
	local seen = member.dismissed
	if seen and serial <= seen.serial then
		if serial == seen.serial then dismissalsToSend[name] = nil end -- someone else sent it
		return
	end
	if not guild.key or not ns.Verify(ns.FromText(guild.key), DismissText(name, untracked, off, serial), ns.FromText(signature)) then return end
	member.dismissed = { untracked = untracked, off = off, serial = serial, signature = signature }
	ns.Refresh()
end

-- The guild master marks name's untracked gold and time without the addon as seen. Returns a reason when it can't.
function ns.Dismiss(name)
	local guild = ns.Guild()
	if not guild or not IsGuildLeader() then return "Only the guild master can dismiss this." end
	if not guild.code then return "Use Recovery Code first, or save the tax once to make one." end
	local member = guild.members[name]
	if not member or not member.installs then return "No such member." end
	local untracked, off = ns.Unseen(member)
	local seen = member.dismissed
	local serial = math.max(GetServerTime(), seen and seen.serial + 1 or 0)
	local secret, public = ns.CodeKeys(guild.code)
	member.dismissed = nil -- so that ours applies
	OnDismissal(guild, name, untracked, off, serial, ns.ToText(ns.Sign(secret, public, DismissText(name, untracked, off, serial))))
	dismissalsToSend[name] = true
	Broadcast()
	ns.Redraw()
end

-- A correction from anyone: applies when the guild master signed it and it is newer than ours.
local function OnCorrection(guild, name, total, sent, serial, signature)
	local member = Member(guild, name)
	local fixed = member.corrected
	if fixed and serial <= fixed.serial then
		if serial == fixed.serial then correctionsToSend[name] = nil end -- someone else sent it
		return
	end
	if not guild.key or not ns.Verify(ns.FromText(guild.key), CorrectionText(name, total, sent, serial), ns.FromText(signature)) then return end
	member.corrected = { total = total, sent = sent, serial = serial, signature = signature }
	member.payments, member.withdrawn = { [BANK] = math.max(0, total) }, total < 0 and -total or nil
	member.logOffset, member.takenOffset = member.logPaid or 0, member.logTaken or 0 -- the bank log only counts what comes after this
	member.base, member.sentBase = nil, nil
	if ledger[name] == "P" then ledger[name] = nil end
	ns.Refresh()
end

StaticPopupDialogs.STOOLTRACKER_CODE = {
	text = "This guild's recovery code. Write it down and keep it private: with it, you can keep changing the tax after a reinstall or on another computer. Anyone who has it could fake the tax.\n\nTo use your old code, type it here.",
	button1 = "Use Code",
	button2 = CLOSE,
	hasEditBox = 1,
	editBoxWidth = 290,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
	OnShow = function(dialog)
		local guild, box = ns.Guild(), dialog:GetEditBox()
		box:SetMaxLetters(60)
		box:SetText(guild and guild.code or "")
		box:HighlightText()
	end,
	OnAccept = function(dialog)
		local problem = ns.UseCode(dialog:GetEditBox():GetText())
		if problem then
			print("Stool Tracker: " .. problem)
			return true -- stays open
		end
	end,
	EditBoxOnEscapePressed = function(box) box:GetParent():Hide() end,
}

-- Returns a reason when the code can't be used.
function ns.UseCode(text)
	local guild = ns.Guild()
	if not guild or not IsGuildLeader() then return "Only the guild master can use a recovery code." end
	local code = ns.ParseCode(text)
	if not code then return "That isn't a recovery code. Check it for typos." end
	guild.code = code
	local _, public = ns.CodeKeys(code)
	SetKey(guild, ns.ToText(public), FROM_MASTER)
	settingsDirty = true
	Send("?") -- members send the settings we may have lost
	ns.Redraw()
end

-- Saves and signs the guild master's settings. Returns a reason when that fails.
local function SaveSigned(guild, settings)
	local version = math.max(GetServerTime(), guild.signed and guild.signed.version + 1 or 0)
	local text = SettingsText(setmetatable(settings, { __index = guild }))
	if #text > 150 then return "Use fewer decimals, these settings are too long to send." end -- the message limit is 255
	local isNew = not guild.code
	if isNew then
		if (guild.key or guild.heard) and confirmNewKey ~= guild then
			confirmNewKey = guild
			return "Members already have a signed tax. Use Recovery Code, or save again for a new key."
		end
		local code, problem = ns.NewCode()
		if not code then return problem end
		guild.code = code
	end
	local secret, public = ns.CodeKeys(guild.code)
	SetKey(guild, ns.ToText(public), FROM_MASTER)
	Apply(guild, settings)
	guild.signed = { version = version, text = text, signature = ns.ToText(ns.Sign(secret, public, SignedText(version, text))) }
	settingsDirty = true
	Broadcast()
	ns.Redraw()
	if isNew then StaticPopup_Show("STOOLTRACKER_CODE") end
end

-- The guild master sets what name has paid. Returns a reason when that can't be done.
function ns.CorrectPayment(name, total)
	local guild = ns.Guild()
	if not guild or not IsGuildLeader() then return "Only the guild master can correct payments." end
	if not guild.code then return "Use Recovery Code first, or save the tax once to make one." end
	local member = guild.members[name]
	if not member or not member.installs then return "No such member." end
	total = math.max(-MAX_COPPER, math.min(math.floor(total), MAX_COPPER))
	local secret, public = ns.CodeKeys(guild.code)
	local fixed = member.corrected
	local serial = math.max(GetServerTime(), fixed and fixed.serial + 1 or 0)
	local sent = member.sent or 0
	local signature = ns.ToText(ns.Sign(secret, public, CorrectionText(name, total, sent, serial)))
	member.corrected = nil -- so that ours applies
	OnCorrection(guild, name, total, sent, serial, signature)
	correctionsToSend[name] = true
	Broadcast()
	ns.Redraw()
end

-- The guild master sets every account's balance to zero: what it paid becomes its tax, through corrections on the
-- main, and on alts when the main alone can't absorb a credit. Returns a reason when it can't, or the number of accounts.
function ns.ClearBalances()
	local guild = ns.Guild()
	if not guild or not IsGuildLeader() then return "Only the guild master can clear balances." end
	if not guild.code then return "Use Recovery Code first, or save the tax once to make one." end
	local count = 0
	for _, group in ipairs(ns.Groups(guild)) do
		if group.owed ~= 0 then
			local main = group[1]
			local fixes = { [main.name] = main.paid + group.owed }
			if fixes[main.name] < 0 then -- more credit than the main paid: alts paid it
				fixes[main.name] = group.tax
				for i = 2, #group do
					if group[i].paid > 0 then fixes[group[i].name] = 0 end
				end
			end
			for name, total in pairs(fixes) do
				local problem = ns.CorrectPayment(name, total)
				if problem then return problem end
			end
			count = count + 1
		end
	end
	return nil, count
end

-- The guild master sets everyone's paid total to their deposits less withdrawals in the guild bank's money log,
-- when the log still holds all of them. Returns a reason when it can't, or the number of members changed.
function ns.Recount()
	local guild = ns.Guild()
	if not guild or not IsGuildLeader() then return "Only the guild master can recount payments." end
	if not lastLog then return "Open the guild bank first, so that the addon can read its money log." end
	if #lastLog >= BANK_LOG_SIZE then return "The money log is full, so older deposits are missing from it. Use Correct Payment instead." end
	local totals, repairs = {}, {}
	for _, entry in ipairs(lastLog) do
		local key = entry.name and Key(entry.name)
		if entry.kind == "deposit" then
			totals[key] = (totals[key] or 0) + entry.amount
		elseif entry.kind == "withdraw" and key then
			repairs[key] = repairs[key] or (guild.members[key] and guild.members[key].repaired or 0)
			local repair = math.min(entry.amount, repairs[key])
			repairs[key] = repairs[key] - repair
			totals[key] = (totals[key] or 0) - entry.amount + repair
		end
	end
	local count = 0
	for name, member in pairs(guild.members) do
		local _, _, paid = ns.Totals(member)
		local target = totals[name] or 0
		if member.installs and paid ~= target then
			local problem = ns.CorrectPayment(name, target)
			if problem then return problem end
			count = count + 1
		end
	end
	return nil, count
end

-- Returns a reason when the settings can't be saved.
function ns.SaveSettings(text, kinds, ranks)
	local guild = ns.Guild()
	if not guild or not IsGuildLeader() then return "Only the guild master can change the tax." end
	local rate, problem = ParseRate(text)
	if not rate then return problem end
	return SaveSigned(guild, { rate = rate, kinds = kinds, ranks = ranks })
end

-- rows are { gold text, rate text }, empty ones are skipped. Returns a reason when they can't be saved.
function ns.SaveBrackets(enabled, rows)
	local guild = ns.Guild()
	if not guild or not IsGuildLeader() then return "Only the guild master can change the tax." end
	local list = {}
	for _, row in ipairs(rows) do
		local gold, rate = strtrim(row[1]), strtrim(row[2])
		if gold ~= "" or rate ~= "" then
			if not gold:match("^%d+%.?%d*$") then return "Enter gold amounts as numbers." end
			list[#list + 1] = { math.floor(tonumber(gold) * 10000 + 0.5), rate }
		end
	end
	local brackets, problem = ParseBrackets(list)
	if not brackets and (enabled or #list > 0) then return problem end
	return SaveSigned(guild, { brackets = brackets, useBrackets = enabled })
end

-- Settings wait here by sender until the roster can prove the sender's rank.
local pendingSettings, pendingShared = {}, {}

-- The settings in a G message, or nil.
local function ReadSettings(text)
	local rateText, kinds, ranks, on, bracketText = text:match("^([%d%.]+):(%l*):(%d*):([01]):([%d%.=,]*)$")
	if not rateText then return end
	local rate, brackets = ParseRate(rateText), ReadBrackets(bracketText)
	if not rate or not brackets and (on == "1" or bracketText ~= "") then return end
	return { rate = rate, kinds = kinds, ranks = ranks, useBrackets = on == "1", brackets = brackets }
end

local candidates = {} -- by guild, until someone new settles on a key: the keys heard, and the settings messages

local vouchers = {} -- senders who vouched for our key

-- Someone just sent our settings to the guild, so we don't have to. Those who vouch leave it only to others who did.
local function Heard(guild, sender)
	if IsGuildLeader() then return end
	if vouchers[sender] or not ns.Confirms(guild, MyRank()) then settingsDirty = false end
end

-- Settings that members pass on, whoever sends them: the signature proves they are the guild master's.
local function OnSettings(guild, sender, version, text, signature)
	local values = ReadSettings(text)
	if not values then return end
	if not guild.key then
		local heard = candidates[guild]
		if not heard or #heard.messages >= 50 then return end
		heard.messages[#heard.messages + 1] = { sender, version, text, signature }
		if not guild.waiting and (values.useBrackets or values.rate > 0) then
			guild.waiting = { label = values.useBrackets and "tax brackets" or values.rate .. "%" }
			ns.Refresh()
		end
		return
	end
	if guild.signed and guild.signed.signature == signature then Heard(guild, sender) end
	if failed[sender] or guild.signed and version <= guild.signed.version then return end
	if not ns.Verify(ns.FromText(guild.key), SignedText(version, text), ns.FromText(signature)) then
		failed[sender] = true
		return
	end
	guild.signed = { version = version, text = text, signature = signature }
	Heard(guild, sender)
	Apply(guild, values)
end

-- Someone new had time to hear the members: one key is used, different ones wait for an officer or the guild master.
local function Settle(guild)
	local heard = candidates[guild]
	if guild.key or guild.configured then return end
	local key, other = next(heard.keys)
	other = next(heard.keys, key)
	if other then
		guild.waiting = guild.waiting or { label = "" }
		guild.waiting.conflict = true
	else
		SetKey(guild, key, FROM_MEMBERS)
		for _, message in ipairs(heard.messages) do OnSettings(guild, unpack(message)) end
		guild.waiting = nil -- also when no signature was right
	end
	ns.Refresh()
end

local function OnKey(guild, sender, vouched, key)
	local rank = Rank(sender)
	if rank == math.huge then return end
	if IsGuildLeader() then -- our own key comes from our code
		guild.heard = guild.heard or not guild.code or nil
		ns.Refresh()
		return
	end
	local trust = rank == 0 and FROM_MASTER or vouched and ns.Confirms(guild, rank) and FROM_OFFICER or FROM_MEMBERS
	if trust > FROM_MEMBERS then vouchers[sender] = true end
	if guild.key == key then
		failed[sender] = nil
		guild.trust = math.max(guild.trust, trust)
	elseif trust == FROM_MASTER or trust == FROM_OFFICER and (guild.trust or 0) < FROM_OFFICER then
		SetKey(guild, key, trust)
		for _, message in ipairs(candidates[guild] and candidates[guild].messages or {}) do OnSettings(guild, unpack(message)) end
	elseif not guild.key and not guild.configured then
		if not candidates[guild] then
			candidates[guild] = { keys = {}, messages = {} }
			C_Timer.After(SETTLE_SECONDS, function() Settle(guild) end)
		end
		candidates[guild].keys[key] = true
	end
end

local function ApplyPendingSettings()
	local guild = ns.Guild()
	if not guild or not next(pendingSettings) and not next(pendingShared) then return end
	local master = GuildMasterKey()
	if not master then return end
	local settings = pendingSettings[master]
	if settings then Apply(guild, settings) end
	wipe(pendingSettings)
	local ready = pendingShared
	pendingShared = {}
	for _, shared in ipairs(ready) do shared[1](guild, unpack(shared, 2)) end
end

-- Untracked gold and time without the addon that the guild master hasn't dismissed.
function ns.Flagged(member)
	local untracked, off, times = ns.Unseen(member)
	local seen = member.dismissed
	return untracked - (seen and seen.untracked or 0), off - (seen and seen.off or 0), times
end

-- Untracked gold and time played without the addon, over all of a member's installs.
function ns.Unseen(member)
	local untracked, off, times = 0, 0, 0
	for _, install in pairs(member.installs or {}) do
		untracked, off, times = untracked + install.untracked, off + (install.off or 0), times + (install.offTimes or 0)
	end
	return untracked, off, times
end

local notices, noticeDue = {}, 0 -- names the guild master hasn't been told about yet, and when they will be

-- Whether we see when members play without the addon: the guild master and the ranks that confirm payments.
function ns.SeesNotices(guild)
	return ns.Confirms(guild, MyRank())
end

-- Tells them when a member's untracked gold or time without the addon grew.
local function Notice(guild, key)
	if not ns.SeesNotices(guild) or key == MyKey() then return end
	local member = guild.members[key]
	local untracked, off = ns.Unseen(member)
	local told = member.told
	member.told = { untracked = untracked, off = off }
	member.toldSince = member.toldSince or GetTime()
	if not told or GetTime() < member.toldSince + 30 then return end -- the first look, with the messages right after it, only marks where to start
	if untracked <= told.untracked and off <= told.off then return end
	if GetTime() >= noticeDue then
		noticeDue = GetTime() + 6
		C_Timer.After(6, function() -- once, after the messages of a login
			local lines = {}
			for name, change in pairs(notices) do
				local parts = {}
				if change.off > 0 then parts[#parts + 1] = ("played %d min without it"):format(math.ceil(change.off / 60)) end
				if change.untracked > 0 then parts[#parts + 1] = GetMoneyString(change.untracked, true) .. " gold it couldn't track" end
				lines[#lines + 1] = name .. ": " .. table.concat(parts, ", ")
			end
			wipe(notices)
			if not lines[1] then return end
			table.sort(lines)
			print("|cffffd100Stool Tracker:|r " .. table.concat(lines, "; ") .. ". The addon was off, or the game crashed while no guildmate with the addon was online.")
		end)
	end
	local change = notices[key] or { untracked = 0, off = 0 }
	change.untracked = change.untracked + math.max(0, untracked - told.untracked)
	change.off = change.off + math.max(0, off - told.off)
	notices[key] = change
end

local function Merge(guild, key, id, earned, tax, untracked)
	local install = Install(Member(guild, key), id)
	install.earned = math.max(install.earned, math.min(tonumber(earned), MAX_COPPER))
	install.tax = math.max(install.tax, math.min(tonumber(tax), MAX_COPPER))
	install.untracked = math.max(install.untracked, math.min(tonumber(untracked), MAX_COPPER))
	Notice(guild, key)
	ns.Refresh()
end

-- Takes a character's own message, or one passed on: relayed when the sender can't vouch for it. Returns true when handled.
local function Record(guild, key, text, passedOn, relayed)
	local function Target(id) -- the member's row and install to change, or nil
		local member = Member(guild, key)
		if relayed then
			if FirstHand(member) then return end
		else
			DropRelayed(member)
		end
		local install = id and Install(member, id)
		if install and relayed then install.relayed = true end
		return member, install
	end
	local id, earned, tax, untracked, sent = text:match("^T:(%x+):(%d+):(%d+):(%d+):(%d+)$")
	if id then
		local member = Target(id)
		if member then
			sent = math.min(tonumber(sent), MAX_COPPER)
			member.sent = passedOn and math.max(member.sent or 0, sent) or sent
			Merge(guild, key, id, earned, tax, untracked)
		end
		return true
	end
	local off, times
	id, off, times = text:match("^U:(%x+):(%d+):(%d+)$")
	if id then
		local _, install = Target(id)
		if install then
			install.off = math.max(install.off or 0, math.min(tonumber(off), MAX_COPPER))
			install.offTimes = math.max(install.offTimes or 0, math.min(tonumber(times), MAX_COPPER))
			Notice(guild, key)
			ns.Refresh()
		end
		return true
	end
	local month, kinds
	id, month, earned, tax, kinds = text:match("^M:(%x+):(%d+):(%d+):(%d+):([%l%d]*)$")
	if id then
		month = tonumber(month)
		local oldest = ns.Month() - (passedOn and ns.MONTHS - 1 or 1)
		if month ~= 0 and (month > ns.Month() or month < oldest) then return true end
		local _, entry = Target(id)
		if not entry then return true end
		if month > 0 then
			entry.months = entry.months or {}
			entry.months[month] = entry.months[month] or { earned = 0, tax = 0 }
			entry = entry.months[month]
			entry.earned = math.max(entry.earned, math.min(tonumber(earned), MAX_COPPER))
			entry.tax = math.max(entry.tax, math.min(tonumber(tax), MAX_COPPER))
		end
		entry.kinds = entry.kinds or {}
		for kind, amount in kinds:gmatch("(%l)(%d+)") do
			entry.kinds[kind] = math.max(entry.kinds[kind] or 0, math.min(tonumber(amount), MAX_COPPER))
		end
		ns.Refresh()
		return true
	end
	local repaired = not passedOn and text:match("^RP:(%d+)$")
	if repaired then
		local member = Member(guild, key)
		member.repaired = math.max(member.repaired or 0, math.min(tonumber(repaired), MAX_COPPER))
		return true
	end
	local alts = text:match("^A:([^|]+)$")
	if alts then
		local member = Target()
		if member then
			local field = relayed and "relayedAlts" or "alts"
			member[field] = member[field] or {}
			for alt in alts:gmatch("[^,]+") do member[field][alt] = true end
			ns.Refresh()
		end
		return true
	end
end

-- Someone who confirms announced a payment.
local function Announced(guild, name, amount, serial, taken)
	local member = Member(guild, name)
	local fixed = member.corrected
	if (fixed and fixed.serial or 0) ~= (serial or 0) then
		-- One of us missed a correction: ours goes to them, theirs comes to us.
		if fixed and (serial or 0) < fixed.serial then
			correctionsToSend[name] = true
			Soon()
		end
		return
	end
	if taken then
		SetTaken(member, amount)
		if (member.withdrawn or 0) > amount and ns.Confirms(guild, MyRank()) then ledger[name] = ledger[name] or "P" end
		ns.Refresh()
		return
	end
	SetPaid(member, amount)
	if member.payments[BANK] > amount then
		if ns.Confirms(guild, MyRank()) then ledger[name] = ledger[name] or "P" end -- they lack some
	elseif ledger[name] == "P" then
		ledger[name] = nil -- no need to repeat it
	end
	ns.Refresh()
end

-- shortcut: earnings are still self-reported, a modified client can under-report and nothing in the API can prove otherwise
local function OnMessage(prefix, text, channel, sender)
	if prefix ~= PREFIX or channel ~= "GUILD" then return end
	local guild, key = ns.Guild(), Key(sender)
	if not guild or key == MyKey() then return end
	if text == "?" then
		settingsDirty, versionDirty = true, true
		for name, member in pairs(guild.members) do
			if member.corrected then correctionsToSend[name] = true end
			if member.dismissed then dismissalsToSend[name] = true end
		end
		local mine = guild.members[MyKey()] and AccountHash(guild, MyKey(), StoolTrackerDB.install)
		if not mine or not knownBy[key] or not knownBy[key][mine] then dirty, altsDirty = true, true end
		knownBy[key] = nil
		Soon()
		if ns.Confirms(guild, MyRank()) then
			ledger[key] = true
			if ns.Confirms(guild, Rank(key)) then -- approvers need everyone's payments
				QueuePayments(guild, paymentsOf[key])
				paymentsOf[key] = nil
			end
		end
		return
	end
	local version = text:match("^N:(%d+[%d%.]*)$")
	if version and #version < 20 then
		Member(guild, key).version = version
		if ns.Newer(version, ns.VERSION) and not warned then
			warned = true
			print(("|cffffd100Stool Tracker:|r version %s is out, you have %s. Update it on CurseForge, then restart the game."):format(version, ns.VERSION))
		end
		ns.Refresh()
		return
	end
	local seenName, seenUntracked, seenOff, seenSerial, seenSignature = text:match("^DS:([^:|]+):(%d+):(%d+):(%d+):([%w_%-]+)$")
	if seenName and #seenSignature == 86 then
		OnDismissal(guild, seenName, math.min(tonumber(seenUntracked), MAX_COPPER), math.min(tonumber(seenOff), MAX_COPPER), tonumber(seenSerial), seenSignature)
		return
	end
	local fixedName, fixedTotal, fixedSent, fixedSerial, fixedSignature = text:match("^C:([^:|]+):(%-?%d+):(%d+):(%d+):([%w_%-]+)$")
	if fixedName and #fixedSignature == 86 then
		OnCorrection(guild, fixedName, math.max(-MAX_COPPER, math.min(tonumber(fixedTotal), MAX_COPPER)), math.min(tonumber(fixedSent), MAX_COPPER), tonumber(fixedSerial), fixedSignature)
		return
	end
	local askId, askEarned = text:match("^V:(%x+):(%d+)$")
	if askId then
		local member = guild.members[key]
		local install = member and member.installs and member.installs[askId]
		if install and not install.relayed and install.earned > tonumber(askEarned) then
			crashAnswers[key] = true
			C_Timer.After(1 + math.random() * 4, function() -- one answer is enough
				if crashAnswers[key] then
					crashAnswers[key] = nil
					Send("F:" .. key)
				end
			end)
		end
		return
	end
	local crashedName = text:match("^F:(.+)$")
	if crashedName then
		if crashedName == MyKey() then crashed = true end
		crashAnswers[crashedName] = nil
		return
	end
	local hashes = text:match("^I:([%w_%-]+)$")
	if hashes then
		knownBy[key] = knownBy[key] or {}
		for hash in hashes:gmatch("......") do knownBy[key][hash] = true end
		return
	end
	hashes = text:match("^L:([%w_%-]+)$")
	if hashes then
		paymentsOf[key] = hashes
		return
	end
	local rateText, kinds = text:match("^S:([^:]*):(%l*)$")
	if rateText then
		local rate = ParseRate(rateText)
		if rate then
			local settings = pendingSettings[key] or {}
			settings.rate, settings.kinds = rate, kinds
			pendingSettings[key] = settings
			ApplyPendingSettings()
		end
		return
	end
	local enabled, bracketText = text:match("^B:([01]):([%d%.=,]+)$")
	if enabled then
		local brackets = ReadBrackets(bracketText)
		if brackets then
			local settings = pendingSettings[key] or {}
			settings.brackets, settings.useBrackets = brackets, enabled == "1"
			pendingSettings[key] = settings
			ApplyPendingSettings()
		end
		return
	end
	local vouched, sharedKey = text:match("^K:([01]):([%w_%-]+)$")
	if vouched and #sharedKey == 43 then
		pendingShared[#pendingShared + 1] = { OnKey, key, vouched == "1", sharedKey }
		ApplyPendingSettings()
		return
	end
	local version, sharedText, signature = text:match("^G:(%d+):(.+):([%w_%-]+)$")
	if version and #signature == 86 then
		pendingShared[#pendingShared + 1] = { OnSettings, key, tonumber(version), sharedText, signature }
		ApplyPendingSettings()
		return
	end
	local ranks = text:match("^R:(%d*)$")
	if ranks then
		pendingSettings[key] = pendingSettings[key] or {}
		pendingSettings[key].ranks = ranks
		ApplyPendingSettings()
		return
	end
	if Record(guild, key, text) then return end
	local asker
	local after = text:match("^J:([^:|]*)$")
	if after then
		Soon() -- our totals, before the history
		AnswerHistory(guild, key, after)
		return
	end
	asker = text:match("^W:(.+)$")
	if asker then
		answering[key] = asker
		return
	end
	asker = text:match("^O:(.+)$")
	if asker then
		answered[asker] = GetTime()
		return
	end
	asker = text:match("^Z:(.+)$")
	if asker then
		answering[key] = nil
		if asker == MyKey() then
			guild.hasHistory, guild.historyAt, historyAsked = Answers(guild) + 1, nil, false
		end
		return
	end
	local about, record = text:match("^X:([^:|]+):(.+)$")
	local packedId
	if not about then
		about, packedId, record = text:match("^Y:([^:|;]+):(%x+);(.+)$")
		if about and answering[key] == MyKey() then guild.historyAt, historyHeard = about, GetTime() end
	end
	if about then
		if StoolTrackerDB.money[about] or Rank(about) == math.huge then return end -- we know our own, and only real members count
		local them = guild.members[about]
		local linked = them and them.alts and them.alts[key] and guild.members[key] and guild.members[key].alts and guild.members[key].alts[about]
		local relayed = not linked and key ~= GuildMasterKey()
		for part in record:gmatch(packedId and "[^;]+" or ".+") do
			if packedId then part = part:gsub("^([TMU]):", "%1:" .. packedId .. ":") end
			Record(guild, about, part, true, relayed)
		end
		return
	end
	local name, id, earned, tax, untracked, amount
	name, amount = text:match("^P:([^:|]+):" .. BANK .. ":(%d+)$")
	if name then
		if ns.Confirms(guild, Rank(key)) and CountsRight(guild, key) then Announced(guild, name, tonumber(amount)) end
		return
	end
	local list = text:match("^D:(.+)$")
	if list then
		if ns.Confirms(guild, Rank(key)) and CountsRight(guild, key) then
			for taker, total, serial in list:gmatch("([^=,:|@]+)=(%d+)@?(%d*)") do Announced(guild, taker, tonumber(total), tonumber(serial), true) end
		end
		return
	end
	list = text:match("^Q:(.+)$")
	if list then
		if ns.Confirms(guild, Rank(key)) and CountsRight(guild, key) then
			for payer, total, serial in list:gmatch("([^=,:|@]+)=(%d+)@?(%d*)") do Announced(guild, payer, tonumber(total), tonumber(serial)) end
		end
		return
	end
	if key ~= GuildMasterKey() then return end
	name, id, earned, tax, untracked = text:match("^E:([^:|]+):(%x+):(%d+):(%d+):(%d+)$")
	if name then
		DropRelayed(Member(guild, name))
		Merge(guild, name, id, earned, tax, untracked)
	end
end

---------- Events ----------

local AskPlayed -- below

-- Gold and played time from between our last logout and this login. Only a logout saves, so a crash leaves the
-- same gap as playing with the addon off. But during a crash the addon ran and told guildmates our totals:
-- if one of them has higher totals for us than we have now, the gap was a crash and doesn't count.
local function ApplyGaps()
	gapsDone = true
	local guild = ns.Guild()
	if crashed or not guild or gapGold <= 0 and gapOff <= 0 then return end
	local mine = Install(Member(guild, MyKey()), StoolTrackerDB.install)
	mine.untracked = mine.untracked + gapGold
	if gapOff > 0 then mine.off, mine.offTimes = (mine.off or 0) + gapOff, (mine.offTimes or 0) + 1 end
	gapGold, gapOff = 0, 0
	dirty = true
	Broadcast()
	ns.Refresh()
end

local handlers = {
	PLAYER_LOGIN = function()
		StoolTrackerDB = StoolTrackerDB or {}
		StoolTrackerDB.install = StoolTrackerDB.install or ("%x%x"):format(GetServerTime(), math.random(0, 0x7fffffff))
		StoolTrackerDB.money = StoolTrackerDB.money or {}
		lastMoney = GetMoney()
		-- Gold gained since this character last ran the addon: flagged, not taxed, as it may be a transfer.
		local gap = lastMoney - (StoolTrackerDB.money[MyKey()] or lastMoney)
		StoolTrackerDB.money[MyKey()] = lastMoney
		C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
		if IsInGuild() then C_GuildInfo.GuildRoster() end
		C_Timer.After(10, function()
			dirty, settingsDirty, altsDirty = true, true, true
			local guild = ns.Guild()
			gapGold, gapOff, gapsDone, crashed = math.max(0, gap), 0, false, false
			if guild and guild.configured then guild.waiting = nil end
			for _, member in pairs(guild and guild.members or {}) do
				member.replied, member.changedAt, member.paidAt = nil, nil, nil -- from a test version
				for id, install in pairs(member.installs or {}) do
					if id == StoolTrackerDB.install then Months(install) end -- also alts that haven't logged in since
					for n in pairs(install.months or {}) do
						if n <= ns.Month() - ns.MONTHS then install.months[n] = nil end
					end
				end
			end
			if guild then Ask(guild) elseif IsInGuild() then Send("?") end
			if guild and Answers(guild) < HISTORY_ANSWERS then AskHistory(guild) end
			AskPlayed()
			if guild then
				local mine = Install(Member(guild, MyKey()), StoolTrackerDB.install)
				Send(("V:%s:%.0f"):format(StoolTrackerDB.install, mine.earned)) -- does anyone know more of us than we do?
			end
			C_Timer.After(CRASH_SECONDS, ApplyGaps)
			Broadcast() -- also adds this character's row
			ns.Refresh()
		end)
		C_Timer.NewTicker(30, function()
			Broadcast()
			local guild = ns.Guild()
			if guild and historyAsked and GetTime() - historyHeard > HISTORY_RETRY then AskHistory(guild) end -- the answerer left
		end)
		C_Timer.NewTicker(2, Drain)
	end,
	GUILD_ROSTER_UPDATE = function()
		if not StoolTrackerDB then return end -- can fire before saved variables load
		ApplyPendingSettings()
		ns.Refresh()
	end,
	PLAYER_MONEY = function()
		if lastMoney then OnMoney() end
	end,
	CHAT_MSG_ADDON = function(...)
		if StoolTrackerDB then OnMessage(...) end
	end,
	PLAYER_INTERACTION_MANAGER_FRAME_SHOW = function(kind)
		if kind ~= Enum.PlayerInteractionType.GuildBanker then return end
		Prompt()
		QueryLog()
	end,
	GUILDBANK_UPDATE_MONEY = function() -- someone deposited while the bank is open
		if GuildBankFrame and GuildBankFrame:IsShown() then QueryLog() end
	end,
	GUILDBANKLOG_UPDATE = function()
		if StoolTrackerDB then ConfirmDeposits() end
	end,
	MERCHANT_SHOW = function() merchantUntil = math.huge end,
	MERCHANT_CLOSED = function()
		pendingBuyback = nil
		merchantUntil = GetTime() + 1 -- the last sale can still be on its way
	end,
	TRADE_SHOW = function()
		local first, surname = UnitName("NPC") -- the other player, "First Surname" in Forever
		local name = first and (surname and surname ~= "" and first .. " " .. surname or first)
		tradeIn, tradeKind = 0, name and IsGuildie(name) and "r" or "t"
	end,
	TRADE_ACCEPT_UPDATE = function()
		tradeIn = math.max(0, GetTargetTradeMoney() - GetPlayerTradeMoney())
	end,
	TRADE_CLOSED = function()
		Expect(tradeKind, tradeIn)
		tradeIn = 0
	end,
}

---------- Played time: what passed between our last logout and this login was played without the addon ----------

local playedAt, playedThen -- GetTime() and the played seconds the game last reported
local hushed = {} -- chat windows that don't show our /played request

local function Unhush()
	for _, chat in ipairs(hushed) do chat:RegisterEvent("TIME_PLAYED_MSG") end
	wipe(hushed)
end

function AskPlayed()
	playedAt = nil -- a new session
	for i = 1, NUM_CHAT_WINDOWS or 0 do
		local chat = _G["ChatFrame" .. i]
		if chat and chat:IsEventRegistered("TIME_PLAYED_MSG") then
			chat:UnregisterEvent("TIME_PLAYED_MSG")
			hushed[#hushed + 1] = chat
		end
	end
	RequestTimePlayed()
	C_Timer.After(10, Unhush) -- in case no answer comes
end

handlers.TIME_PLAYED_MSG = function(total)
	Unhush()
	if not StoolTrackerDB or not total then return end
	StoolTrackerDB.played = StoolTrackerDB.played or {}
	local last = StoolTrackerDB.played[MyKey()]
	local guild = ns.Guild()
	if not playedAt and last and total - last > OFF_SECONDS and guild then
		gapOff = total - last
		if gapsDone then ApplyGaps() end -- the answer came late
	end
	playedAt, playedThen = GetTime(), total
end

handlers.PLAYER_LOGOUT = function() -- also on /reload, which is how the addon gets turned off
	if not StoolTrackerDB then return end
	StoolTrackerDB.played = StoolTrackerDB.played or {}
	-- without an answer this session, the old figure would make all of it look played without the addon
	StoolTrackerDB.played[MyKey()] = playedAt and playedThen + GetTime() - playedAt or nil
end

local frame = CreateFrame("Frame")
for event in pairs(handlers) do frame:RegisterEvent(event) end
frame:SetScript("OnEvent", function(_, event, ...) handlers[event](...) end)
