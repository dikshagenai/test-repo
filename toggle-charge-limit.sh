#!/usr/bin/env bash

BAT_PATH="/sys/class/power_supply/BAT0"
START_FILE="$BAT_PATH/charge_control_start_threshold"
END_FILE="$BAT_PATH/charge_control_end_threshold"
TYPE_FILE="$BAT_PATH/charge_types"

if [ ! -f "$END_FILE" ] || [ ! -f "$START_FILE" ]; then
  notify-send -u critical -a "Battery Control" "Charge Limit Error" "Threshold files not found in $BAT_PATH"
  exit 1
fi

if [ ! -w "$END_FILE" ] || [ ! -w "$START_FILE" ]; then
  notify-send -u critical -a "Battery Control" "Charge Limit Error" "No write permission for threshold files in $BAT_PATH"
  exit 1
fi

# Ensure charge_types is set to Custom if the file exists and is writable
if [ -w "$TYPE_FILE" ]; then
  echo "Custom" >"$TYPE_FILE" 2>/dev/null
fi

CURRENT_END=$(cat "$END_FILE")

if [ "$CURRENT_END" -le 85 ]; then
  # Switching to "DISABLED" (Max 95% mode)
  echo 95 >"$END_FILE"
  echo 94 >"$START_FILE" 2>/dev/null || echo 90 >"$START_FILE"

  NEW_START=$(cat "$START_FILE")
  NEW_END=$(cat "$END_FILE")

  # Updated notification with custom 95% SVG
  notify-send -u normal -a "Power Management" \
    -i "/home/deepanshu/.config/userScripts/icons/limit-95.svg" \
    "Charge Limit: OFF (Max ${NEW_END}%)" \
    "Charging capped at ${NEW_END}% to protect battery health (Start: ${NEW_START}%)."
else
  # Switching to "ENABLED" (60% - 85% mode)
  echo 60 >"$START_FILE"
  echo 85 >"$END_FILE"

  NEW_START=$(cat "$START_FILE")
  NEW_END=$(cat "$END_FILE")

  # Updated notification with custom 85% SVG
  notify-send -u normal -a "Power Management" \
    -i "/home/deepanshu/.config/userScripts/icons/limit-85.svg" \
    "Charge Limit: ON (${NEW_START}%–${NEW_END}%)" \
    "Starts charging below ${NEW_START}% and stops at ${NEW_END}%."
fi
