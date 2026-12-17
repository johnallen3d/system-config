local colors = require("colors")

-- Ember mug status from Home Assistant (hidden while disconnected/idle)
Sbar.add("item", "ember", {
	drawing = false,
	icon = {
		string = "\u{f7b6}", -- mug-hot
		color = colors.grey,
		padding_left = 8,
	},
	background = {
		height = 32,
		color = colors.bg1,
	},
	label = {
		padding_right = 8,
	},
	position = "right",
	update_freq = 30,
	script = "~/.config/bottombar/plugins/ember.sh",
})

return { "ember" }
