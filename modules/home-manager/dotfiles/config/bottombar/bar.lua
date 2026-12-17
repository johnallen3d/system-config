local style = require("style")

local bar = { position = "bottom" }
for k, v in pairs(style.bar) do
	bar[k] = v
end

Sbar.bar(bar)
