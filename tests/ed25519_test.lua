-- Run from the addon folder: lua tests/ed25519_test.lua (Lua 5.1, like the game)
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
local ns = {}
assert(loadfile("Ed25519.lua"))("StoolTracker", ns)
local function hex(s) return (s:gsub("%x%x", function(h) return string.char(tonumber(h, 16)) end)) end
local function unhex(s) return (s:gsub(".", function(c) return ("%02x"):format(c:byte()) end)) end

assert(unhex(ns.Sha512("abc")) == "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f")
assert(unhex(ns.Sha512("")):sub(1, 32) == "cf83e1357eefb8bdf1542850d66d8007")

local vectors = { -- RFC 8032, 7.1: secret, public, text, signature
	{ "9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60", "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a", "",
		"e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b" },
	{ "4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb", "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c", "72",
		"92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00" },
	{ "c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7", "fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025", "af82",
		"6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a" },
	{ "833fe62409237b9d62ec77587520911e9a759cec1d19755b7da901b96dca3d42", "ec172b93ad5e563bf4932c70e1245034c35467ef2efd4d64ebf819683467e2bf",
		"ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f",
		"dc2a4459e7369633a52b1bf277839a00201009a3efbf3ecb69bea2186c26b58909351fc9ac90b3ecfdfbc7c66431e0303dca179c138ac17ad9bef1177331a704" },
}
for i, v in ipairs(vectors) do
	local secret, public, text, signature = hex(v[1]), hex(v[2]), hex(v[3]), hex(v[4])
	assert(ns.PublicKey(secret) == public, "public key " .. i)
	assert(ns.Sign(secret, public, text) == signature, "signature " .. i)
	assert(ns.Verify(public, text, signature), "verify " .. i)
	assert(not ns.Verify(public, text .. "x", signature), "other text " .. i)
	for at = 1, 64, 21 do
		local bad = signature:sub(1, at - 1) .. string.char((signature:byte(at) + 1) % 256) .. signature:sub(at + 1)
		assert(not ns.Verify(public, text, bad), "changed signature " .. i)
	end
	assert(not ns.Verify(hex(vectors[i % #vectors + 1][2]), text, signature), "other key " .. i)
end
assert(not ns.Verify("short", "", "short") and not ns.Verify(("\255"):rep(32), "", ("\255"):rep(64)))
print("ok")
