local settings = require("settings")
local style = require("style")
local p = style.p

-- weather-updater sets weather_logo's icon and weather's label, so these stay
-- two items; they touch (no padding between) so the underline is continuous.
Sbar.add("item", "weather_logo", {
	position = "e",
	icon = {
		font = { family = settings.font.nerd.family, style = settings.font.nerd.style, size = 16.0 },
		color = p.gold,
		padding_left = 6,
		padding_right = 6,
	},
	label = { drawing = false },
	background = style.underline(p.gold),
	padding_left = style.gap,
	padding_right = 0,
})

Sbar.add("item", "weather", {
	position = "e",
	icon = { drawing = false },
	label = { color = p.text, padding_left = 0, padding_right = 6 },
	background = style.underline(p.gold),
	padding_left = 0,
	padding_right = style.gap,
	update_freq = 1800,
})

return { "weather", "weather_logo" }
