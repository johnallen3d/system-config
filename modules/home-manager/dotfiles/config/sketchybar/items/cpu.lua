local style = require("style")
local p = style.p

Sbar.add("item", "cpu", {
	position = "e",
	icon = { string = "\u{f2db}", color = p.foam, padding_left = 6, padding_right = 6 },
	label = { color = p.text, padding_left = 0, padding_right = 6 },
	background = style.underline(p.foam),
	padding_left = style.gap,
	padding_right = style.gap,
	update_freq = 5,
	script = "~/.config/sketchybar/plugins/cpu.sh",
})

return { "cpu" }
