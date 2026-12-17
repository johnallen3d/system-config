local style = require("style")
local p = style.p

-- Repeat / shuffle are only drawn while on (yem-updater toggles drawing).
local function mode(name, glyph, accent)
	Sbar.add("item", name, {
		icon = {
			drawing = false,
			string = glyph,
			font = "Font Awesome 6 Pro:Regular:14.0",
			color = accent,
			padding_left = 6,
			padding_right = 6,
		},
		label = { drawing = false },
		background = style.underline(accent, "bottom"),
		padding_left = style.gap,
		padding_right = style.gap,
		position = "center",
	})
end

mode("music_repeat", "\u{f363}", p.foam)
mode("music_shuffle", "\u{f074}", p.pine)

return { "music_repeat", "music_shuffle" }
