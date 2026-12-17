-- Shared look for the top bar (sketchybar) and bottom bar (bottombar).
--
-- Both bars are full-width strips pinned to the screen edge, pure black: the
-- Vorssaint Dynamic Island is always black, and any other shade leaves a
-- visible seam around the notch. Every item gets a 2pt accent underline on
-- the bar's inner edge and keeps its label in the text colour. The top bar
-- reserves a notch_width gap in the middle for the island.
local colors = require("colors")

local p = {
	text = colors.white,
	pine = colors.green,
	foam = colors.cyan,
	gold = colors.yellow,
	iris = colors.purple,
	love = colors.red,
}

local S = { p = p, gap = 5, notch_width = 540 }

S.bar = {
	height = 32,
	sticky = true,
	topmost = "window",
	padding_left = 12,
	padding_right = 12,
	color = colors.island,
	shadow = false,
	blur_radius = 0,
	border_width = 0,
}

-- Background used as a 2pt underline on the bar's inner edge. The top bar
-- draws it at the bottom (default); the bottom bar passes "bottom" and draws
-- it at the top.
function S.underline(accent, bar)
	return {
		drawing = true,
		color = accent,
		height = 2,
		corner_radius = 0,
		y_offset = (bar == "bottom") and 15 or -15,
	}
end

return S
