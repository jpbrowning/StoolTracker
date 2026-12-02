local _, ns = ...
if ns.off then return end -- a second copy, see Ed25519.lua

-- A guild's signing key comes from its recovery code, so the code is all the guild master has to keep.

local CODE = "0123456789ABCDEFGHJKMNPQRSTVWXYZ" -- no I, L, O or U
local BASE64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local CODE_LETTERS, CHECK_LETTERS = 24, 4
local MIN_STIRS = 100

-- The game has no secure random numbers, so collect what the player does while the tax menu is open.
local pool, stirs = {}, 0
function ns.Stir(a, b, c)
	stirs = stirs + 1
	pool[(stirs - 1) % 1024 + 1] = ("%s %s %s;"):format(tostring(a), tostring(b), tostring(c))
end

local function Letters(bytes, count)
	return (bytes:sub(1, count):gsub(".", function(char)
		local index = char:byte() % 32 + 1
		return CODE:sub(index, index)
	end))
end

local function Check(letters)
	return Letters(ns.Sha512("StoolTracker check " .. letters), CHECK_LETTERS)
end

-- Returns a new recovery code, or nil and the reason.
function ns.NewCode()
	if stirs < MIN_STIRS then return nil, "Move the mouse around for a few seconds, then save again." end
	local seed = { table.concat(pool), tostring(GetServerTime()), tostring(StoolTrackerDB.install) }
	for _ = 1, 16 do seed[#seed + 1] = tostring(math.random()) end
	local letters = Letters(ns.Sha512(table.concat(seed, " ")), CODE_LETTERS)
	return ((letters .. Check(letters)):gsub("....", "%0-"):sub(1, -2))
end

-- Returns the code as NewCode writes it, or nil when it has a typo.
function ns.ParseCode(text)
	text = text:upper():gsub("[^%w]", ""):gsub("O", "0"):gsub("[IL]", "1")
	local letters = text:sub(1, CODE_LETTERS)
	if #text ~= CODE_LETTERS + CHECK_LETTERS or Check(letters) ~= text:sub(CODE_LETTERS + 1) then return end
	return (text:gsub("....", "%0-"):sub(1, -2))
end

-- Returns the secret and the public key, as bytes.
function ns.CodeKeys(code)
	local secret = ns.Sha512("StoolTracker key " .. code):sub(1, 32)
	return secret, ns.PublicKey(secret)
end

function ns.ToText(bytes)
	local out, acc, size = {}, 0, 0
	for i = 1, #bytes do
		acc, size = acc * 256 + bytes:byte(i), size + 8
		while size >= 6 do
			size = size - 6
			local index = math.floor(acc / 2 ^ size)
			acc = acc % 2 ^ size
			out[#out + 1] = BASE64:sub(index + 1, index + 1)
		end
	end
	if size > 0 then
		local index = acc * 2 ^ (6 - size)
		out[#out + 1] = BASE64:sub(index + 1, index + 1)
	end
	return table.concat(out)
end

function ns.FromText(text)
	local out, acc, size = {}, 0, 0
	for char in text:gmatch(".") do
		acc, size = acc * 64 + BASE64:find(char, 1, true) - 1, size + 6
		if size >= 8 then
			size = size - 8
			out[#out + 1] = string.char(math.floor(acc / 2 ^ size))
			acc = acc % 2 ^ size
		end
	end
	return table.concat(out)
end
