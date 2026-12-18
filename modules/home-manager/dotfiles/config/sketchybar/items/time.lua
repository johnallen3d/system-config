local style = require("style")
local p = style.p

-- Font Awesome 6 Pro half-hour clock faces, 12:00 through 11:30. FA has no
-- separate clock-four; its default clock (U+F017) shows four o'clock.
local faces = {
	0xe358, 0xe359, 0xe34e, 0xe34f, 0xe35a, 0xe35b, 0xe356, 0xe357,
	0xf017, 0xe34b, 0xe349, 0xe34a, 0xe352, 0xe353, 0xe350, 0xe351,
	0xe345, 0xe346, 0xe34c, 0xe34d, 0xe354, 0xe355, 0xe347, 0xe348,
}

-- Face nearest the given time, rounded to the half hour.
local function face(t)
	local slot = ((t.hour * 60 + t.min + 15) // 30) % 24
	return utf8.char(faces[slot + 1])
end

local time = Sbar.add("item", "time", {
	position = "right",
	icon = { string = face(os.date("*t")), color = p.love, padding_left = 6, padding_right = 6 },
	label = { color = p.text, padding_left = 0, padding_right = 6 },
	background = style.underline(p.love),
	padding_left = style.gap,
	padding_right = style.gap,
	update_freq = 15,
})

local function update()
	time:set({ icon = face(os.date("*t")), label = os.date("%H:%M") })
end

time:subscribe("routine", update)
time:subscribe("forced", update)

return { "time" }
