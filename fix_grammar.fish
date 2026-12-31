#!/usr/bin/env fish

set -l script_dir (dirname (status filename))
set -l providers_dir "$script_dir/grammar-fixer/providers"
set -l proxy_file "$script_dir/grammar-fixer/proxies.txt"
set -l icons_dir "$script_dir/icons"

source "$script_dir/grammar-fixer/proxy.fish"
for provider_file in "$providers_dir"/*.fish
    source "$provider_file"
end

set -l state_dir "$HOME/.local/state/grammar-fixer"
if set -q XDG_STATE_HOME; and test -n "$XDG_STATE_HOME"
    set state_dir "$XDG_STATE_HOME/grammar-fixer"
end
mkdir -p "$state_dir"

set -l cooldown_seconds 900 # 15 minutes
set -l providers grammatikai gpt0

function _gf_cooldown_file --argument-names state_dir provider
    printf "%s/%s.cooldown" "$state_dir" "$provider"
end

function _gf_is_in_cooldown --argument-names state_dir provider
    set -l file (_gf_cooldown_file "$state_dir" "$provider")
    if not test -f "$file"
        return 1
    end

    set -l blocked_until (string trim -- (cat "$file" 2>/dev/null))
    if not string match -rq '^\d+$' -- "$blocked_until"
        rm -f "$file"
        return 1
    end

    set -l now (date +%s)
    if test $now -lt $blocked_until
        return 0
    end

    rm -f "$file"
    return 1
end

function _gf_set_cooldown --argument-names state_dir provider seconds
    # Do not reset/extend an already-active cooldown
    if _gf_is_in_cooldown "$state_dir" "$provider"
        return 0
    end

    set -l file (_gf_cooldown_file "$state_dir" "$provider")
    set -l blocked_until (math (date +%s) + $seconds)
    printf "%s\n" "$blocked_until" >"$file"
end

function _gf_clear_cooldown --argument-names state_dir provider
    set -l file (_gf_cooldown_file "$state_dir" "$provider")
    rm -f "$file"
end

# Get text from clipboard (Wayland wl-paste)
set -l text (wl-paste 2>/dev/null | string collect)

if not string match -rq '\S' -- "$text"
    notify-send -u critical -a "Grammar Fixer" -i "$icons_dir/grammar-warning.svg" "Grammar Fix Warning" "Clipboard is empty! Copy some text first."
    exit 1
end

# Truncate preview for notification
set -l preview (string sub -l 40 -- "$text" | string replace -ra '\s+' ' ')
notify-send -a "Grammar Fixer" -i "$icons_dir/grammar-loading.svg" "Grammar Fixer" "Fixing grammar for: \"$preview...\""

set -l skipped_providers
set -l rate_limited_count 0

function _gf_run_provider --argument-names provider text state_dir cooldown_seconds icons_dir
    set -l fn "gf_provider_$provider"
    set -l result ($fn "$text" | string collect)
    set -l rc $pipestatus[1]

    if test $rc -eq 0; and test -n "$result"
        _gf_clear_cooldown "$state_dir" "$provider"
        printf "%s" "$result" | wl-copy
        notify-send -a "Grammar Fixer" -i "$icons_dir/grammar-success.svg" "Grammar Fixed! ✨ ($provider)" "Copied to clipboard:\n\"$result\""
        return 0
    else if test $rc -eq 2
        _gf_set_cooldown "$state_dir" "$provider" "$cooldown_seconds"
        return 2
    end

    return 1
end

# Pass 1: try providers not currently in rate-limit cooldown
for provider in $providers
    if _gf_is_in_cooldown "$state_dir" "$provider"
        set -a skipped_providers "$provider"
        continue
    end

    _gf_run_provider "$provider" "$text" "$state_dir" "$cooldown_seconds" "$icons_dir"
    set -l rc $status
    if test $rc -eq 0
        exit 0
    else if test $rc -eq 2
        set rate_limited_count (math $rate_limited_count + 1)
    end
end

# Pass 2: if all providers were in cooldown (or just hit rate limit), retry paused ones
# in case their limit has refreshed (existing cooldown timers are NOT reset on 429)
if test (count $skipped_providers) -gt 0
    for provider in $skipped_providers
        _gf_run_provider "$provider" "$text" "$state_dir" "$cooldown_seconds" "$icons_dir"
        set -l rc $status
        if test $rc -eq 0
            exit 0
        else if test $rc -eq 2
            set rate_limited_count (math $rate_limited_count + 1)
        end
    end
end

set -l total_providers (count $providers)
if test $rate_limited_count -ge $total_providers
    # Pass 3: direct IP is rate-limited on all providers, try via proxies
    set -l proxy_out (gf_try_with_proxies "$proxy_file" "$text" 6 | string collect)
    if test $pipestatus[1] -eq 0; and test -n "$proxy_out"
        set -l lines (string split \n -- "$proxy_out")
        set -l used_provider $lines[1]
        set -l corrected (string join \n -- $lines[2..-1])
        if test -n "$corrected"
            printf "%s" "$corrected" | wl-copy
            notify-send -a "Grammar Fixer" -i "$icons_dir/grammar-success.svg" "Grammar Fixed! ✨ ($used_provider via proxy)" "Copied to clipboard:\n\"$corrected\""
            exit 0
        end
    end
    notify-send -u critical -a "Grammar Fixer" -i "$icons_dir/grammar-error.svg" "Grammar Fix Failed" "All providers faced rate limiting (and proxies failed). Please try again later."
else
    notify-send -u critical -a "Grammar Fixer" -i "$icons_dir/grammar-error.svg" "Grammar Fix Error" "Failed to process text. Check internet connection or API status."
end

exit 1
