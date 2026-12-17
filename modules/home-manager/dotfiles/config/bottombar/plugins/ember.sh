#!/usr/bin/env bash
# Ember mug item: mirrors Marvin's coffee pill (temperature + state).

data=$(curl -fsS -m 5 https://marvin.jallen7usa.com/api/ember) || data=""

read -r show label color < <(jq -r '
  def tier: (.state // "") as $s |
    if .in_zone or $s == "perfect" then ["Ready", "0xff9ccfd8"]
    elif $s == "heating" then ["Heating", "0xfff6c177"]
    elif $s == "cooling" then ["Cooling", "0xffebbcba"]
    else [(if $s == "" then "Connected" else ($s | .[0:1] | ascii_upcase) + $s[1:] end), "0xff6e6a86"] end;
  if (.reachable and .connected) | not then "off - -"
  elif .active and (.current_temp != null) then
    tier as [$l, $c] | "on \("\(.current_temp | round)°_\($l)") \($c)"
  else tier as [$l, $c] | "on \($l) \($c)" end
' <<<"$data" 2>/dev/null || echo "off - -")

if [[ $show == on ]]; then
  bottombar -m --set ember drawing=on label="${label//_/ }" icon.color="$color"
else
  bottombar -m --set ember drawing=off
fi
