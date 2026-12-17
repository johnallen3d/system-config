local style = require("style")
local p = style.p

-- Now playing: play/pause glyph + track (yem-updater fills both).
Sbar.add("item", "music", {
	icon = { drawing = true, string = "", color = p.iris, padding_left = 6, padding_right = 6 },
	label = { string = "Loading…", color = p.text, padding_left = 0, padding_right = 6 },
	background = style.underline(p.iris, "bottom"),
	padding_left = style.gap,
	padding_right = style.gap,
	position = "center",
})

return { "music" }
