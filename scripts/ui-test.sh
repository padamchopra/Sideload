#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCREEN_DIR="${TMPDIR:-/tmp}/sideload-ui-test"
mkdir -p "$SCREEN_DIR"

fail() { echo "FAIL  $*"; exit 1; }
pass() { echo "PASS  $*"; }

# Sideload must already be running from /Applications.
pgrep -f '/Applications/Sideload.app/Contents/MacOS/Sideload' >/dev/null \
  || fail "Sideload is not running"

osascript <<'EOF' || fail "could not click Sideload status item (grant Accessibility to the terminal if this fails)"
tell application "System Events"
  tell process "Sideload"
    set frontmost to true
    delay 0.2
    if (count of menu bar items of menu bar 1) is 0 then error "no menu bar items"
    click menu bar item 1 of menu bar 1
  end tell
end tell
EOF
sleep 0.4

screencapture -x "$SCREEN_DIR/01-popover.png"
pass "opened popover ($SCREEN_DIR/01-popover.png)"

UI_DUMP="$(osascript <<'EOF' || true
tell application "System Events"
  tell process "Sideload"
    set out to ""
    try
      set out to entire contents of window 1 as string
    end try
    return out
  end tell
end tell
EOF
)"
echo "INFO  UI dump:"
echo "$UI_DUMP" | tr ',' '\n' | sed 's/^/      /' | head -80

echo "$UI_DUMP" | grep -qi "Install\|Register project" && pass "shows project actions" || fail "Install/Register missing from popover"
echo "$UI_DUMP" | grep -qi "Start\|Stop\|No devices\|Default" && pass "shows device section" || fail "device section missing from popover"

# Click the project ellipsis if a project row is present.
osascript <<'EOF' || true
tell application "System Events"
  tell process "Sideload"
    -- buttons/menus inside the popover window
    set menuButtons to pop up buttons of window 1
    if (count of menuButtons) is 0 then
      set menuButtons to menus of window 1
    end if
  end tell
end tell
EOF

# Click footer ellipsis via last button-like control named nothing — dump buttons.
BUTTONS="$(osascript <<'EOF' || true
tell application "System Events"
  tell process "Sideload"
    set names to {}
    repeat with b in (buttons of window 1)
      set end of names to (name of b as string)
    end repeat
    return names as string
  end tell
end tell
EOF
)"
echo "INFO  buttons: $BUTTONS"

# Open footer menu by clicking the last button if possible; otherwise click via description.
osascript <<'EOF' || true
tell application "System Events"
  tell process "Sideload"
    set bs to buttons of window 1
    if (count of bs) ≥ 1 then
      click item -1 of bs
      delay 0.3
    end if
  end tell
end tell
EOF
sleep 0.3
screencapture -x "$SCREEN_DIR/02-footer-menu.png"
pass "clicked a footer/control ($SCREEN_DIR/02-footer-menu.png)"

MENU_DUMP="$(osascript <<'EOF' || true
tell application "System Events"
  tell process "Sideload"
    set out to ""
    try
      set out to entire contents of menu 1 of window 1 as string
    end try
    try
      if out is "" then set out to (name of menu items of menu 1 of window 1) as string
    end try
    return out
  end tell
end tell
EOF
)"
echo "INFO  menu dump: $MENU_DUMP"
if echo "$MENU_DUMP" | grep -qi "Open at login"; then
  if echo "$MENU_DUMP" | grep -qi "checkbox"; then
    pass "Open at login is a checkbox"
  else
    echo "WARN  Open at login present but checkbox role not confirmed: $MENU_DUMP"
  fi
fi
if echo "$MENU_DUMP" | grep -qi "Remove "; then
  fail "Remove still in the bottom menu"
else
  pass "Remove is not in the bottom menu"
fi

# Click outside (menu bar clock area / desktop) and ensure process stays.
osascript <<'EOF' || true
tell application "System Events"
  key code 53 -- escape
end tell
EOF
sleep 0.4

# Click the desktop to mimic click-outside.
osascript <<'EOF' || true
tell application "System Events"
  tell process "Finder"
    set frontmost to true
  end tell
end tell
click at {50, 80}
EOF
sleep 0.5

pgrep -f '/Applications/Sideload.app/Contents/MacOS/Sideload' >/dev/null \
  || fail "Sideload quit after click-outside"
pass "status item process still running after click-outside"

screencapture -x "$SCREEN_DIR/03-after-dismiss.png"
echo "INFO  screenshots in $SCREEN_DIR"
echo "ALL UI CHECKS DONE"
