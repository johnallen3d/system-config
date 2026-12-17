-- require("items.apple")
-- require("items.spaces")
-- Layout order: "left" items run left-to-right in the order added; "right"
-- items run right-to-left; "q"/"e" items start next to the notch and run
-- outward.
require("items.front_app")
require("items.llm_usage")

require("items.time")
require("items.date")

-- e: nearest the notch first -> cpu, then weather.
require("items.cpu")
require("items.weather")
-- require("items.uname")
-- require("items.volume")
-- require("items.battery")
-- require("items.media")
