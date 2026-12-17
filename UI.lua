local _, ns = ...
if ns.off then return end -- a second copy, see Ed25519.lua

local REDRAW_SECONDS = 10
local COLUMNS = { -- label, x, width
	{ "Member", 0, 155 },
	{ "Earned", 155, 85 },
	{ "Taxed", 240, 80 },
	{ "Paid", 320, 80 },
	{ "Owed", 400, 178 },
}
local ROW_WIDTH, ROW_HEIGHT = 578, 20
local GUILD_ART = "Interface/GuildFrame/GuildFrame"

local function CreateRow(parent)
	local row = CreateFrame("Frame", nil, parent)
	row:SetSize(ROW_WIDTH, ROW_HEIGHT)
	local highlight = row:CreateTexture(nil, "HIGHLIGHT")
	highlight:SetAllPoints()
	highlight:SetColorTexture(1, 1, 1, 0.1)
	row:EnableMouse(true)
	row:SetScript("OnMouseUp", function(self, button)
		if button == "LeftButton" then self.onClick(self.name) end
	end)
	row.bar = row:CreateTexture(nil, "BACKGROUND")
	row.bar:SetPoint("BOTTOMRIGHT", 0, 1)
	for i, column in ipairs(COLUMNS) do
		local text = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		text:SetPoint("LEFT", column[2] + 8, 0)
		text:SetWidth(column[3] - 8)
		text:SetJustifyH("LEFT")
		text:SetWordWrap(false)
		row[i] = text
	end
	local approve = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
	approve:SetSize(66, 18)
	approve:SetPoint("RIGHT", -2, 0)
	approve:SetText("Approve")
	approve:SetScript("OnClick", function()
		local payers, names = {}, {}
		for _, entry in ipairs(row.group) do
			if entry.pending > 0 then
				payers[#payers + 1] = entry
				local seen = ns.LogDeposits(entry.name, 3)
				names[#names + 1] = GetMoneyString(entry.pending, true) .. " from " .. entry.name
					.. (seen and "\n   money log, newest first: " .. seen or "\n   open the guild bank to see the money log")
			end
		end
		StaticPopup_Show("STOOLTRACKER_APPROVE", table.concat(names, "\n"), nil, payers)
	end)
	row.approve = approve
	row:SetScript("OnEnter", function(self)
		if not self.untracked and not self.off and not self.oldVersion then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(self.name)
		if self.untracked then
			GameTooltip:AddLine("Untracked gold: gained " .. self.untracked .. " while Stool Tracker was not running. Not taxed: it may include mail or trades.", 1, 1, 1, true)
		end
		if self.off then
			GameTooltip:AddLine(self.off, 1, 0.5, 0.5, true)
		end
		if self.oldVersion then
			local which = self.oldVersion == "older" and "an older version" or "version " .. self.oldVersion
			GameTooltip:AddLine(("Out of date: last seen with %s of Stool Tracker. You have %s."):format(which, ns.VERSION), 1, 1, 1, true)
		end
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", GameTooltip_Hide)
	return row
end

local function CreateDialog(panel, width, height)
	local menu = CreateFrame("Frame", nil, panel, "TranslucentFrameTemplate")
	menu:SetSize(width, height)
	menu:SetPoint("TOPRIGHT", -8, -36)
	menu:SetFrameLevel(panel:GetFrameLevel() + 100)
	menu:EnableMouse(true)
	menu:Hide()
	local background = menu:CreateTexture(nil, "BACKGROUND")
	background:SetPoint("TOPLEFT", 10, -10)
	background:SetPoint("BOTTOMRIGHT", -10, 10)
	background:SetColorTexture(0, 0, 0, 1)
	local title = menu:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	title:SetPoint("TOPLEFT", 24, -18)
	menu.title = title
	local close = CreateFrame("Button", nil, menu, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", -4, -4)
	return menu
end

-- How one character earned its gold
StaticPopupDialogs.STOOLTRACKER_CORRECT = {
	text = "Set what %s has paid in total.\nThis replaces it in everyone's addon, also when it's lower.",
	button1 = "Correct",
	button2 = CANCEL,
	hasMoneyInputFrame = 1,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
	OnShow = function(dialog, data)
		MoneyInputFrame_SetCopper(dialog.MoneyInputFrame, data.paid)
	end,
	OnAccept = function(dialog, data)
		local problem = ns.CorrectPayment(data.name, MoneyInputFrame_GetCopper(dialog.MoneyInputFrame))
		if problem then print("Stool Tracker: " .. problem) end
	end,
	OnHide = function(dialog)
		MoneyInputFrame_ResetMoney(dialog.MoneyInputFrame)
	end,
}

StaticPopupDialogs.STOOLTRACKER_CLEAR = {
	text = "Set every account's balance to zero?\nOwed tax is forgiven and credit is removed, in everyone's addon. Earnings and tax stay.",
	button1 = "Clear Balances",
	button2 = CANCEL,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
	OnAccept = function()
		local problem, count = ns.ClearBalances()
		print("Stool Tracker: " .. (problem or ("cleared %d %s."):format(count, count == 1 and "account" or "accounts")))
	end,
}

StaticPopupDialogs.STOOLTRACKER_RECOUNT = {
	text = "Set what everyone has paid to their deposits less their withdrawals in the guild bank's money log?\nThis replaces wrong totals in everyone's addon. Open the guild bank first.",
	button1 = "Recount",
	button2 = CANCEL,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
	OnAccept = function()
		local problem, count = ns.Recount()
		print("Stool Tracker: " .. (problem or ("corrected %d %s."):format(count, count == 1 and "character" or "characters")))
	end,
}

local function CreateDetails(panel)
	local details = CreateDialog(panel, 380, 272)
	local correct = CreateFrame("Button", nil, details, "UIPanelButtonTemplate")
	correct:SetSize(130, 22)
	correct:SetPoint("BOTTOMRIGHT", -16, 14)
	correct:SetText("Correct Payment")
	correct:SetScript("OnClick", function()
		local member = ns.Guild().members[details.name]
		local _, _, paid = ns.Totals(member)
		details:Hide()
		StaticPopup_Show("STOOLTRACKER_CORRECT", details.name, nil, { name = details.name, paid = paid })
	end)
	local dismiss = CreateFrame("Button", nil, details, "UIPanelButtonTemplate")
	dismiss:SetSize(110, 22)
	dismiss:SetPoint("BOTTOMLEFT", 16, 14)
	dismiss:SetText("Dismiss")
	dismiss:SetScript("OnClick", function()
		local problem = ns.Dismiss(details.name)
		if problem then print("Stool Tracker: " .. problem) end
		details:Hide()
	end)
	dismiss:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Dismiss")
		GameTooltip:AddLine("Stop showing this member's untracked gold and time without the addon in red, for example after a crash. Anything new shows again.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	dismiss:SetScript("OnLeave", GameTooltip_Hide)
	local lines = {}
	for i = 1, #ns.KINDS + 2 do -- also gold without a source, and the total
		local line = {}
		for j = 1, 2 do
			line[j] = details:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
			line[j]:SetPoint(j == 1 and "TOPLEFT" or "TOPRIGHT", j == 1 and 24 or -24, -28 - i * 18)
		end
		lines[i] = line
	end
	function details:Update(guild, names, month, period)
		local member = guild.members[self.name]
		correct:SetShown(IsGuildLeader() and member ~= nil and member.installs ~= nil)
		local flaggedGold, flaggedOff = ns.Flagged(member or {})
		dismiss:SetShown(IsGuildLeader() and member ~= nil and (flaggedGold > 0 or flaggedOff > 0))
		self.title:SetText(self.name .. (#names > 1 and " and alts: " or ": ") .. period)
		local list, total = ns.Breakdown(guild, names, month)
		list[#list + 1] = { NORMAL_FONT_COLOR:WrapTextInColorCode("Total earned"), total }
		for i, line in ipairs(lines) do
			local entry = list[i]
			line[1]:SetText(entry and entry[1] or "")
			local share = entry and total > 0 and (" (%.0f%%)"):format(entry[2] / total * 100) or ""
			line[2]:SetText(entry and GetMoneyString(entry[2], true) .. share or "")
		end
	end
	return details
end

-- The brackets as everyone sees them
local function CreateBracketView(panel)
	local view = CreateDialog(panel, 330, 220)
	view.title:SetText("Monthly Tax Brackets")
	local heading = view:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	heading:SetPoint("TOPLEFT", 24, -42)
	heading:SetWidth(282)
	heading:SetJustifyH("LEFT")
	heading:SetText("Each rate applies only to gold your account earns in that range. Restarts each month, Pacific time.")
	local lines = {}
	for i = 1, ns.MAX_BRACKETS + 1 do -- also the untaxed gold below the first
		local line = {}
		for j = 1, 2 do
			line[j] = view:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
			line[j]:SetPoint(j == 1 and "TOPLEFT" or "TOPRIGHT", j == 1 and 24 or -24, -62 - i * 20)
		end
		lines[i] = line
	end
	function view:Update(guild)
		local list = {}
		for i, bracket in ipairs(guild.brackets) do
			local following = guild.brackets[i + 1]
			if i == 1 and bracket[1] > 0 then
				list[1] = { "Up to " .. GetMoneyString(bracket[1], true), 0 }
			end
			local from = GetMoneyString(bracket[1], true)
			list[#list + 1] = { following and from .. " to " .. GetMoneyString(following[1], true) or "Above " .. from, bracket[2] }
		end
		for i, line in ipairs(lines) do
			line[1]:SetText(list[i] and list[i][1] or "")
			line[2]:SetText(list[i] and list[i][2] .. "%" or "")
		end
	end
	return view
end

-- Guild master's bracket menu
local function CreateBrackets(panel)
	local dialog = CreateDialog(panel, 330, 300)
	dialog.title:SetText("Monthly Tax Brackets")
	local use = CreateFrame("CheckButton", nil, dialog, "UICheckButtonTemplate")
	use:SetSize(24, 24)
	use:SetPoint("TOPLEFT", 22, -38)
	use.Text:SetText("Use these instead of the tax rate")
	local heading = dialog:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	heading:SetPoint("TOPLEFT", 24, -68)
	heading:SetWidth(282)
	heading:SetJustifyH("LEFT")
	heading:SetText("Each rate applies to gold an account earns above that amount in a month. Empty rows are skipped.")
	local rows = {}
	local function CreateInput(x, y, width, letters, after)
		local input = CreateFrame("EditBox", nil, dialog, "InputBoxTemplate")
		input:SetPoint("TOPLEFT", x, y)
		input:SetSize(width, 22)
		input:SetAutoFocus(false)
		input:SetMaxLetters(letters)
		local text = dialog:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		text:SetPoint("LEFT", input, "RIGHT", 6, 0)
		text:SetText(after)
		return input
	end
	for i = 1, ns.MAX_BRACKETS do
		local y = -72 - i * 26
		rows[i] = { CreateInput(32, y, 90, 9, "gold and up:"), CreateInput(216, y, 50, 6, "%") }
	end
	local status = dialog:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	status:SetPoint("TOPLEFT", 24, -232)
	status:SetWidth(282)
	status:SetJustifyH("LEFT")
	local save = CreateFrame("Button", nil, dialog, "UIPanelButtonTemplate")
	save:SetSize(110, 22)
	save:SetPoint("BOTTOM", 0, 16)
	save:SetText("Save")
	save:SetScript("OnClick", function()
		local list = {}
		for i, row in ipairs(rows) do list[i] = { row[1]:GetText(), row[2]:GetText() } end
		local problem = ns.SaveBrackets(use:GetChecked(), list)
		status:SetText(problem or "")
		if not problem then dialog:Hide() end
	end)
	dialog:SetScript("OnShow", function()
		local guild = ns.Guild()
		use:SetChecked(guild and guild.useBrackets or false)
		local brackets = guild and (guild.brackets or { { 0, guild.rate } }) or {}
		for i, row in ipairs(rows) do
			row[1]:SetText(brackets[i] and tostring(brackets[i][1] / 10000) or "")
			row[2]:SetText(brackets[i] and tostring(brackets[i][2]) or "")
		end
		status:SetText("")
	end)
	return dialog
end

-- Guild master's tax menu
local function CreateMenu(panel)
	local menu = CreateDialog(panel, 500, 370)
	menu.title:SetText("Guild Tax Settings")

	local function CreateInput(label, y, letters)
		local text = menu:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		text:SetPoint("TOPLEFT", 24, y)
		text:SetText(label)
		local input = CreateFrame("EditBox", nil, menu, "InputBoxTemplate")
		input:SetPoint("TOPLEFT", text, "BOTTOMLEFT", 6, -2)
		input:SetSize(260, 22)
		input:SetAutoFocus(false)
		input:SetMaxLetters(letters)
		return input
	end
	local rate = CreateInput("Tax rate (%)", -44, 6)

	local brackets
	local open = CreateFrame("Button", nil, menu, "UIPanelButtonTemplate")
	open:SetSize(130, 22)
	open:SetPoint("TOPLEFT", 330, -56)
	open:SetText("Tax Brackets")
	open:SetScript("OnClick", function()
		brackets = brackets or CreateBrackets(panel)
		menu.brackets = brackets
		menu:Hide()
		brackets:Show()
	end)

	local heading = menu:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	heading:SetPoint("TOPLEFT", 24, -90)
	heading:SetText("What gets taxed")
	local checks = {}
	for i, kind in ipairs(ns.KINDS) do
		local check = CreateFrame("CheckButton", nil, menu, "UICheckButtonTemplate")
		check:SetSize(24, 24)
		check:SetPoint("TOPLEFT", 24, -82 - i * 21)
		check.Text:SetText(kind[2])
		checks[i] = check
	end

	heading = menu:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	heading:SetPoint("TOPLEFT", 280, -90)
	heading:SetText("Who confirms payments besides you")
	local ranks = {} -- by rank index, 0 is the guild master
	for rank = 1, 9 do
		local check = CreateFrame("CheckButton", nil, menu, "UICheckButtonTemplate")
		check:SetSize(24, 24)
		check:SetPoint("TOPLEFT", 280, -82 - rank * 21)
		ranks[rank] = check
	end

	local status = menu:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	status:SetPoint("TOPLEFT", 24, -300)
	status:SetWidth(240)
	status:SetJustifyH("LEFT")

	local save = CreateFrame("Button", nil, menu, "UIPanelButtonTemplate")
	save:SetSize(110, 22)
	save:SetPoint("BOTTOM", 0, 16)
	save:SetText("Save")
	save:SetScript("OnClick", function()
		local kinds = ""
		for i, kind in ipairs(ns.KINDS) do
			if checks[i]:GetChecked() then kinds = kinds .. kind[1] end
		end
		local chosen = ""
		for index, check in ipairs(ranks) do
			if check:IsShown() and check:GetChecked() then chosen = chosen .. index end
		end
		local problem = ns.SaveSettings(rate:GetText(), kinds, chosen)
		status:SetText(problem or "")
		if not problem then menu:Hide() end
	end)

	local recount = CreateFrame("Button", nil, menu, "UIPanelButtonTemplate")
	recount:SetSize(130, 22)
	recount:SetPoint("BOTTOMRIGHT", -24, 16)
	local clear = CreateFrame("Button", nil, menu, "UIPanelButtonTemplate")
	clear:SetSize(130, 22)
	clear:SetPoint("BOTTOM", recount, "TOP", 0, 4)
	clear:SetText("Clear Balances")
	clear:SetScript("OnClick", function()
		menu:Hide()
		StaticPopup_Show("STOOLTRACKER_CLEAR")
	end)
	recount:SetText("Recount Payments")
	recount:SetScript("OnClick", function()
		menu:Hide()
		StaticPopup_Show("STOOLTRACKER_RECOUNT")
	end)

	local code = CreateFrame("Button", nil, menu, "UIPanelButtonTemplate")
	code:SetSize(120, 22)
	code:SetPoint("BOTTOMLEFT", 24, 16)
	code:SetText("Recovery Code")
	code:SetScript("OnClick", function()
		menu:Hide()
		StaticPopup_Show("STOOLTRACKER_CODE")
	end)

	menu:SetScript("OnShow", function()
		local guild = ns.Guild()
		rate:SetText(guild and tostring(guild.rate) or "0")
		for i, kind in ipairs(ns.KINDS) do
			checks[i]:SetChecked(guild and ns.Taxes(guild, kind[1]) or false)
		end
		for index, check in ipairs(ranks) do
			check:SetShown(index < GuildControlGetNumRanks())
			check.Text:SetText(GuildControlGetRankName(index + 1)) -- counts from 1
			check:SetChecked(guild and ns.Confirms(guild, index) or false)
		end
		status:SetText("")
	end)
	return menu
end

-- The panel sits on top of the guild window instead of joining COMMUNITIES_FRAME_DISPLAY_MODES:
-- editing Blizzard's table would taint the window's protected guild actions.
local function Build()
	local blizzardTabs = {
		CommunitiesFrame.ChatTab, CommunitiesFrame.RosterTab, CommunitiesFrame.GuildBenefitsTab,
		CommunitiesFrame.GuildInfoTab, CommunitiesFrame.GuildPreferredPlaySettingsTab,
	}

	local panel = CreateFrame("Frame", nil, CommunitiesFrame)
	panel:SetPoint("TOPLEFT", CommunitiesFrame.CommunitiesList, "TOPRIGHT", 16, 0) -- clear of the list's scrollbar
	panel:SetPoint("BOTTOMRIGHT", -5, 4)
	panel:SetFrameLevel(1300) -- the chat edit box is at 1200
	panel:EnableMouse(true)
	panel:EnableMouseWheel(true)
	panel:Hide()
	local rock = panel:CreateTexture(nil, "BACKGROUND")
	rock:SetAllPoints()
	rock:SetTexture("Interface/FrameGeneral/UI-Background-Rock", "REPEAT", "REPEAT")
	rock:SetHorizTile(true)
	rock:SetVertTile(true)
	local streaks = panel:CreateTexture(nil, "BORDER", "_UI-Frame-TopTileStreaks")
	streaks:SetPoint("TOPLEFT")
	streaks:SetPoint("TOPRIGHT")

	local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalMed1")
	title:SetPoint("LEFT", panel, "TOPLEFT", 18, -20)
	title:SetWidth(122) -- clear of the month arrows
	title:SetJustifyH("LEFT")
	title:SetWordWrap(false)

	local menu, details, view
	local settings = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	settings:SetSize(110, 22)
	settings:SetPoint("RIGHT", panel, "TOPRIGHT", -8, -20)
	settings:SetScript("OnClick", function()
		if details then details:Hide() end
		if not IsGuildLeader() then
			view = view or CreateBracketView(panel)
			view:SetShown(not view:IsShown())
			ns.Redraw()
			return
		end
		menu = menu or CreateMenu(panel)
		menu:SetShown(not menu:IsShown())
		if menu.brackets then menu.brackets:Hide() end
	end)
	local month -- nil for all time
	local monthText = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	monthText:SetPoint("CENTER", panel, "TOPLEFT", 245, -20)
	local function CreateArrow(text, x, step)
		local button = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
		button:SetSize(24, 22)
		button:SetPoint("CENTER", panel, "TOPLEFT", x, -20)
		button:SetText(text)
		button:SetScript("OnClick", function()
			local now = ns.Month()
			month = (month or now + 1) + step -- all time comes after the current month
			if month > now then month = nil end
			ns.Redraw()
		end)
		return button
	end
	local earlier, later = CreateArrow("<", 160, -1), CreateArrow(">", 330, 1)
	local showAlts = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
	showAlts:SetSize(24, 24)
	showAlts.Text:SetText("Show Alts")
	showAlts:SetScript("OnClick", function(self)
		StoolTrackerDB.hideAlts = not self:GetChecked()
		ns.Redraw()
	end)
	-- The chat scrollbar is in the HIGH strata, so no frame level can cover it.
	panel:SetScript("OnShow", function()
		CommunitiesFrame.Chat.ScrollBar:Hide()
	end)
	panel:SetScript("OnHide", function()
		CommunitiesFrame.Chat.ScrollBar:Show()
		if menu then
			menu:Hide()
			if menu.brackets then menu.brackets:Hide() end
		end
		if details then details:Hide() end
		if view then view:Hide() end
	end)

	-- Same paper and header bar as the Guild Info tab (see Blizzard_Communities/GuildInfo.xml).
	local inset = CreateFrame("Frame", nil, panel, "InsetFrameTemplate")
	inset:SetFrameLevel(panel:GetFrameLevel() + 1)
	inset:SetPoint("TOPLEFT", 5, -37)
	inset:SetPoint("BOTTOMRIGHT", -1, 22)
	local paper = inset:CreateTexture(nil, "BACKGROUND")
	paper:SetPoint("TOPLEFT", 3, -3)
	paper:SetPoint("BOTTOMRIGHT", -22, 3)
	paper:SetTexture(GUILD_ART)
	paper:SetTexCoord(0, 0.3154296875, 0, 0.595703125)
	local bar = inset:CreateTexture(nil, "BACKGROUND", nil, 1)
	bar:SetPoint("TOPLEFT", paper, 2, -2)
	bar:SetPoint("TOPRIGHT", paper, -2, -2)
	bar:SetHeight(22)
	bar:SetTexture(GUILD_ART)
	bar:SetTexCoord(0.00097656, 0.31445313, 0.93164063, 0.97460938)
	local info = inset:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	info:SetPoint("LEFT", bar, 10, 0)
	info:SetPoint("RIGHT", bar, -10, 0)
	info:SetJustifyH("LEFT")
	info:SetWordWrap(false)

	for _, column in ipairs(COLUMNS) do
		local header = CreateFrame("Button", nil, inset, "ColumnDisplayButtonShortTemplate")
		header:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", column[2], -2)
		header:SetWidth(column[3])
		header:SetText(column[1])
		header:EnableMouse(false)
	end

	local scroll = CreateFrame("ScrollFrame", nil, inset, "ScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -23)
	scroll:SetPoint("BOTTOMRIGHT", paper, -2, 4)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(ROW_WIDTH, 1)
	scroll:SetScrollChild(content)

	local rows = {}
	local function ToggleDetails(name)
		if not details then
			details = CreateDetails(panel)
			details:SetScript("OnShow", function(self) self:RegisterEvent("GLOBAL_MOUSE_DOWN") end)
			details:SetScript("OnHide", function(self) self:UnregisterEvent("GLOBAL_MOUSE_DOWN") end)
			details:SetScript("OnEvent", function(self)
				-- these update it instead, and rows toggle it themselves
				for _, other in ipairs({ self, earlier, later, showAlts }) do
					if other:IsMouseOver() then return end
				end
				for _, row in ipairs(rows) do
					if row:IsVisible() and row:IsMouseOver() and scroll:IsMouseOver() then return end
				end
				self:Hide()
			end)
		end
		if menu then
			menu:Hide()
			if menu.brackets then menu.brackets:Hide() end
		end
		if view then view:Hide() end
		details:SetShown(not details:IsShown() or details.name ~= name)
		details.name = name
		ns.Redraw()
	end
	local shown = {} -- the entries to list
	local drawn, redrawing = 0, false
	-- Only the rows in view.
	local function DrawRows()
		local count = math.ceil(scroll:GetHeight() / ROW_HEIGHT) + 1
		local first = math.max(0, math.min(math.floor(scroll:GetVerticalScroll() / ROW_HEIGHT), #shown - count + 1))
		for i = 1, math.max(count, #rows) do
			local entry, row = i <= count and shown[first + i], rows[i]
			if entry then
				if not row then
					row = CreateRow(content)
					rows[i] = row
				end
				row:SetPoint("TOPLEFT", 0, -(first + i - 1) * ROW_HEIGHT)
				row.name, row.onClick = entry.name, ToggleDetails
				row.bar:SetPoint("TOPLEFT", entry.indent, 0)
				row.bar:SetColorTexture(0, 0, 0, entry.group and 0.5 or 0.15) -- mains dark, alts faint
				row[1]:SetPoint("LEFT", COLUMNS[1][2] + 8 + entry.indent, 0)
				row[1]:SetWidth(COLUMNS[1][3] - 8 - entry.indent)
				local name = entry.group and entry.name or "- " .. entry.name
				if StoolTrackerDB.hideAlts and entry.group and #entry.group > 1 then name = ("%s (+%d)"):format(name, #entry.group - 1) end
				local member = ns.Guild().members[entry.name]
				row.oldVersion = member and ns.OldVersion(entry.name, member)
				local sees = ns.SeesNotices(ns.Guild()) -- the guild master and the ranks that confirm payments
				local flaggedGold, off, times = ns.Flagged(member or {})
				local untracked = (sees or StoolTrackerDB.money[entry.name]) and flaggedGold or 0 -- and each player their own
				if not sees then off = 0 end
				row.off = off > 0 and ("Played %d min without Stool Tracker, %d %s. The addon was off, or the game crashed while no guildmate with the addon was online.")
					:format(math.ceil(off / 60), times, times == 1 and "time" or "times") or nil
				if untracked > 0 or row.off then
					name = RED_FONT_COLOR:WrapTextInColorCode(name)
				elseif row.oldVersion then
					name = GRAY_FONT_COLOR:WrapTextInColorCode(name) -- out of date
				end
				row[1]:SetText(name)
				row.untracked = untracked > 0 and GetMoneyString(untracked, true) or nil
				row[2]:SetText(GetMoneyString(entry.earned, true))
				local group = entry.group
				row[3]:SetText(GetMoneyString(group and StoolTrackerDB.hideAlts and group.tax or entry.tax, true))
				row[4]:SetText(group and (group.paid < 0 and "-" or "") .. GetMoneyString(math.abs(group.paid), true) or "")
				local canApprove = group and group.pending > 0 and IsGuildLeader() or false
				row.group = group
				row.approve:SetShown(canApprove)
				row[5]:SetWidth(COLUMNS[5][3] - (canApprove and 76 or 8))
				local owed = ""
				if group then
					owed = GetMoneyString(math.abs(group.owed), true)
					if group.owed < 0 then owed = "Credit " .. owed end
					if group.overdue > 0 and group.pending == 0 then
						local overdue = RED_FONT_COLOR:WrapTextInColorCode("Overdue " .. GetMoneyString(group.overdue, true))
						owed = group.overdue == group.owed and overdue or overdue .. " of " .. owed
					elseif group.overdue > 0 then
						owed = RED_FONT_COLOR:WrapTextInColorCode(owed)
					end
					if group.pending > 0 then
						local pending = NORMAL_FONT_COLOR:WrapTextInColorCode("Pending " .. GetMoneyString(group.pending, true))
						owed = group.owed == 0 and pending or owed .. " " .. pending
					end
				end
				row[5]:SetText(owed)
				row:Show()
			elseif row then
				row:Hide()
			end
		end
	end
	scroll:HookScript("OnVerticalScroll", DrawRows)
	scroll:HookScript("OnSizeChanged", DrawRows)
	panel:HookScript("OnUpdate", function()
		if IsGuildLeader() then ns.Stir(debugprofilestop(), GetCursorPosition()) end
	end)
	local function Refresh()
		if not panel:IsVisible() then return end
		local guild = ns.Guild()
		if not guild then return end
		local leader = IsGuildLeader()
		settings:SetText(leader and "Change Tax" or "Tax Brackets")
		settings:SetShown(leader or guild.useBrackets or false)
		showAlts:SetPoint("RIGHT", panel, "TOPRIGHT", settings:IsShown() and -190 or -75, -20) -- left of the button
		if view and view:IsShown() then
			if guild.useBrackets then view:Update(guild) else view:Hide() end
		end
		showAlts:SetChecked(not StoolTrackerDB.hideAlts)
		title:SetText(guild.useBrackets and "Tax Brackets" or ("Guild Tax: %s%%"):format(guild.rate))
		if guild.waiting then
			info:SetText(guild.waiting.conflict and "Members sent different taxes. Gold counts once an officer or the guild master is online."
				or ("Checking the tax (%s) with other members. Gold earned until then counts after."):format(guild.waiting.label))
		elseif guild.trust == 1 and not leader then
			info:SetText("This tax is from other members. An officer or the guild master online will confirm it.")
		elseif leader and not guild.code and (guild.key or guild.heard) then
			info:SetText("This guild has a signed tax. Use Change Tax, then Recovery Code, to continue it.")
		elseif leader and not guild.code and guild.configured then
			info:SetText("Save the tax once in Change Tax, so that members can pass it on.")
		elseif guild.rate == 0 and not guild.useBrackets then
			info:SetText("No tax set. The guild master can set one here.")
		elseif not C_GuildBank.IsGuildBankEnabled() then
			info:SetText("Guild banks aren't enabled in this version of the game, so tax can't be paid.")
		else
			info:SetText("Pay tax into the guild bank; extra becomes credit. Payments confirm when an officer opens the bank.")
		end

		local now = ns.Month()
		monthText:SetText(month and ("%s %d"):format(CALENDAR_FULLDATE_MONTH_NAMES[month % 12 + 1], math.floor(month / 12)) or "All time")
		earlier:SetEnabled(not month or month > now - ns.MONTHS + 1)
		later:SetEnabled(month ~= nil)

		local list = {}
		local detailNames = { details and details.name }
		for _, group in ipairs(ns.Groups(guild, month)) do
			for i, entry in ipairs(group) do
				if StoolTrackerDB.hideAlts and details and details.name == group[1].name then detailNames[i] = entry.name end -- with the hidden alts
				if StoolTrackerDB.hideAlts and i > 1 then group[1].earned = group[1].earned + entry.earned end
				entry.indent = i > 1 and 14 or 0 -- alts sit under their main
				entry.group = i == 1 and group or nil -- the main's row has what the account paid and owes
				if i == 1 or not StoolTrackerDB.hideAlts then list[#list + 1] = entry end
			end
		end
		if details and details:IsShown() then details:Update(guild, detailNames, month, monthText:GetText()) end
		shown = list
		content:SetHeight(math.max(1, #list * ROW_HEIGHT))
		DrawRows()
	end
	function ns.Redraw()
		drawn = GetTime()
		Refresh()
	end
	-- At most every 10 seconds, so that a big guild's messages don't slow the game down.
	function ns.Refresh()
		if redrawing or not panel:IsVisible() then return end
		local wait = REDRAW_SECONDS - (GetTime() - drawn)
		if wait <= 0 then return ns.Redraw() end
		redrawing = true
		C_Timer.After(wait, function()
			redrawing = false
			ns.Redraw()
		end)
	end

	local tab = CreateFrame("CheckButton", nil, CommunitiesFrame, "RightSideTabTemplate")
	tab.Icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
	tab.tooltip = "Guild Tax"
	tab:SetFrameLevel(510)
	tab:Hide()

	local function UpdateChecked()
		local shown = panel:IsShown()
		tab:SetChecked(shown)
		for _, other in ipairs(blizzardTabs) do
			other:SetChecked(not shown and other.displayMode == CommunitiesFrame.displayMode)
		end
	end

	tab:SetScript("OnClick", function()
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
		panel:Show()
		UpdateChecked()
		ns.Redraw()
	end)

	local function UpdateTab()
		local club = CommunitiesFrame.selectedClubInfo
		local available = CommunitiesFrame.ChatTab:IsShown() and club and club.clubType == Enum.ClubType.Guild or false
		tab:SetShown(available)
		if not available then panel:Hide() end
		local last
		for _, other in ipairs(blizzardTabs) do
			if other:IsShown() then last = other end
		end
		if last then
			tab:ClearAllPoints()
			tab:SetPoint("TOPLEFT", last, "BOTTOMLEFT", 0, -20)
		end
		if panel:IsShown() then UpdateChecked() else tab:SetChecked(false) end
	end

	hooksecurefunc(CommunitiesFrame, "UpdateCommunitiesTabs", UpdateTab)
	-- Any Blizzard tab click goes through SetDisplayMode, even for the mode already selected.
	hooksecurefunc(CommunitiesFrame, "SetDisplayMode", function()
		panel:Hide()
		UpdateTab()
	end)
	CommunitiesFrame:HookScript("OnHide", function()
		if panel:IsShown() then
			panel:Hide()
			UpdateChecked()
		end
	end)
end

EventUtil.ContinueOnAddOnLoaded("Blizzard_Communities", Build)
