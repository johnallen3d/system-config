#!/usr/bin/env bash
# Ember mug item: reads Home Assistant directly (temperature + state).

DOPPLER='@doppler@'
[[ -x $DOPPLER ]] || DOPPLER=doppler

data=$("$DOPPLER" run --no-read-env --no-check-version --scope / \
  --project home-assistant --config prod --only-secrets HOME_ASSISTANT_API_KEY -- \
  /bin/sh -c 'printf "header = \"Authorization: Bearer %s\"\n" "$HOME_ASSISTANT_API_KEY" |
    curl -fsS -m 5 -K - http://192.168.5.10:8123/api/states' 2>/dev/null) || data=""

read -r show label color < <(jq -r '
  def avail: if type == "string" then (ascii_downcase | if . == "" or . == "unavailable" or . == "unknown" then null else . end) else null end;
  def num: avail | if . == null then null else (try tonumber catch null) end;
  (map(select(.entity_id | contains(".ember_mug_2_"))) | map({(.entity_id): .state}) | add // {}) as $e |
  ($e["sensor.ember_mug_2_current_temperature"] | num) as $cur |
  ($e["number.ember_mug_2_target_temperature"] | num) as $tgt |
  ($e["sensor.ember_mug_2_state"] | avail) as $s |
  ($e["sensor.ember_mug_2_liquid_level"] | num) as $liq |
  if $cur != null and $s != null and (($s != "empty" and $s != "standby") or (($liq // 0) > 5)) then
    (if $s == "perfect" or ($tgt != null and (($cur - $tgt) | fabs) <= 3) then ["", "0xff9ccfd8"]
     elif $s == "heating" then ["Heating", "0xfff6c177"]
     elif $s == "cooling" then ["Cooling", "0xffebbcba"]
     else [($s[:1] | ascii_upcase) + $s[1:], "0xff6e6a86"] end) as [$l, $c] |
    "on \($cur | round)°\(if $l != "" then "_\($l)" else "" end) \($c)"
  else "off - -" end
' <<<"$data" 2>/dev/null || echo "off - -")

if [[ $show == on ]]; then
  bottombar -m --set ember drawing=on label="${label//_/ }" icon.color="$color"
else
  bottombar -m --set ember drawing=off
fi
