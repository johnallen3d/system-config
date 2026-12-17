local style = require("style")

local bar = { position = "top" }
for k, v in pairs(style.bar) do
	bar[k] = v
end
bar.notch_width = style.notch_width

Sbar.bar(bar)
