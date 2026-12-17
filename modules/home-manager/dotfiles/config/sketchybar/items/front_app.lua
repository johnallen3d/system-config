local style = require("style")
local p = style.p

local front_app = Sbar.add("item", "front_app", {
	position = "left",
	icon = { string = "\u{f37e}", color = p.pine, padding_left = 6, padding_right = 6 },
	label = { color = p.text, padding_left = 0, padding_right = 6 },
	background = style.underline(p.pine),
	padding_left = style.gap,
	padding_right = style.gap,
	update_freq = 5,
})

front_app:subscribe("front_app_switched", function(env)
	front_app:set({ label = { string = env.INFO } })
end)

return { "front_app" }
