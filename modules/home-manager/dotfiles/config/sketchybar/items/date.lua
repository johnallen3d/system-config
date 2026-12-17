local style = require("style")
local p = style.p

local date = Sbar.add("item", "date", {
	position = "right",
	icon = { string = "\u{f073}", color = p.iris, padding_left = 6, padding_right = 6 },
	label = { color = p.text, padding_left = 0, padding_right = 6 },
	background = style.underline(p.iris),
	padding_left = style.gap,
	padding_right = style.gap,
	update_freq = 1000,
})

local function update()
	date:set({ label = os.date("%Y-%m-%d") })
end

date:subscribe("routine", update)
date:subscribe("forced", update)

return { "date" }
