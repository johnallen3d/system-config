local style = require("style")
local p = style.p

local time = Sbar.add("item", "time", {
	position = "right",
	icon = { string = "\u{e35b}", color = p.love, padding_left = 6, padding_right = 6 },
	label = { color = p.text, padding_left = 0, padding_right = 6 },
	background = style.underline(p.love),
	padding_left = style.gap,
	padding_right = style.gap,
	update_freq = 15,
})

local function update()
	time:set({ label = os.date("%H:%M") })
end

time:subscribe("routine", update)
time:subscribe("forced", update)

return { "time" }
