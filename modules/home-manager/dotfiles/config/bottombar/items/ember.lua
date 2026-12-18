local colors = require("colors")
local style = require("style")

-- Ember mug status from Home Assistant (hidden while disconnected/idle)
Sbar.add("item", "ember", {
	drawing = false,
	-- Override shared default updates="when_shown" so ember.sh keeps polling while hidden.
	updates = true,
	icon = {
		string = "\u{f7b6}", -- mug-hot
		color = colors.grey,
		padding_left = 6,
		padding_right = 6,
	},
	background = style.underline(style.p.gold, "bottom"),
	label = {
		color = style.p.text,
		padding_left = 0,
		padding_right = 6,
	},
	padding_left = style.gap,
	padding_right = style.gap,
	position = "right",
	update_freq = 30,
	script = "~/.config/bottombar/plugins/ember.sh",
})

return { "ember" }
