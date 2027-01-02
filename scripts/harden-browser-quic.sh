#!/usr/bin/env bash
# harden-browser-quic.sh — disable QUIC in every local browser via
# managed-policy files. Reversible with --undo. Diagnostic with --check.
#
# Mitigation for CVE-2026-147422 exposure paths that reach the
# operator via QUIC-enabled VPNs (Mullvad WG-over-QUIC, Cloudflare
# WARP, ExpressVPN Lightway-UDP), sibling HTTP/3 tabs, and
# DNS-over-QUIC. See docs/boringssl-risk-profile.md.
#
# Covered browsers
# ================
#   Chromium family (QuicAllowed=false in managed policy):
#       Chrome, Chromium, Brave, Edge, Opera, Vivaldi, Arc (macOS)
#   Firefox family (policies.json + about:config locked prefs):
#       Firefox, LibreWolf, Waterfox, Mullvad Browser, Tor Browser
#   WebKit:
#       Safari  — configuration profile (com.apple.Safari /
#                 QUICServicesEnabled=false)
#   Pale Moon: skipped (Goanna engine, never shipped HTTP/3).
#
# All writes are managed-policy drops — the same keys an MDM would
# push. No userscripts, no binary patching. Takes effect on browser
# restart. --undo removes every file this script wrote. --check is
# read-only and shows per-browser ✓/✗ enforcement state.
#
# Usage:
#   scripts/harden-browser-quic.sh              # enforce
#   scripts/harden-browser-quic.sh --undo
#   scripts/harden-browser-quic.sh --check
#   scripts/harden-browser-quic.sh --dry-run    # print commands only

set -Eeuo pipefail

MODE=enforce
DRY_RUN=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --enforce|--install) MODE=enforce; shift ;;
    --undo|--uninstall)  MODE=undo;    shift ;;
    --check)             MODE=check;   shift ;;
    --dry-run)           DRY_RUN=1;    shift ;;
    -h|--help)           sed -n '2,29p' "$0"; exit 0 ;;
    *) echo "unknown flag: $1" >&2; exit 2 ;;
  esac
done

run() {
  echo "$ $*"
  if [[ $DRY_RUN -eq 0 ]]; then "$@"; fi
}

# ============================================================
# Policy bodies — same JSON across every host because the
# browsers honor the same keys.
# ============================================================

CHROMIUM_POLICY_JSON='{"QuicAllowed": false}'

FIREFOX_POLICY_JSON='{
  "policies": {
    "DNSOverHTTPS":       { "Enabled": false, "Locked": true },
    "NetworkPrediction":  false,
    "Preferences": {
      "network.http.http3.enable":        { "Value": false, "Status": "locked" },
      "network.http.http3.enable_kyber":  { "Value": false, "Status": "locked" },
      "network.trr.mode":                 { "Value": 5,     "Status": "locked" }
    }
  }
}'

# ============================================================
# Per-OS per-browser policy locations.
#
# Format per browser: bash function `policy_path_<browser>` that
# echoes the managed-policy file path for the current OS, or
# empty string if the browser isn't detected. Chromium-family
# writes $CHROMIUM_POLICY_JSON; Firefox-family writes
# $FIREFOX_POLICY_JSON.
# ============================================================

OS=""
case "$(uname -s)" in
  Darwin)              OS=macos ;;
  Linux)               OS=linux ;;
  MINGW*|MSYS*|CYGWIN*) OS=windows ;;
  *) echo "unsupported OS: $(uname -s)" >&2; exit 2 ;;
esac

# --- Chromium family --------------------------------------------------

chromium_policy_path() {
  local browser="$1"
  case "$OS-$browser" in
    macos-chrome)   [[ -d "/Applications/Google Chrome.app"      ]] && echo "/Library/Managed Preferences/com.google.Chrome.plist" ;;
    macos-brave)    [[ -d "/Applications/Brave Browser.app"      ]] && echo "/Library/Managed Preferences/com.brave.Browser.plist" ;;
    macos-edge)     [[ -d "/Applications/Microsoft Edge.app"     ]] && echo "/Library/Managed Preferences/com.microsoft.Edge.plist" ;;
    macos-opera)    [[ -d "/Applications/Opera.app"              ]] && echo "/Library/Managed Preferences/com.operasoftware.Opera.plist" ;;
    macos-vivaldi)  [[ -d "/Applications/Vivaldi.app"            ]] && echo "/Library/Managed Preferences/com.vivaldi.Vivaldi.plist" ;;
    macos-arc)      [[ -d "/Applications/Arc.app"                ]] && echo "/Library/Managed Preferences/company.thebrowser.Browser.plist" ;;
    macos-chromium) [[ -d "/Applications/Chromium.app"           ]] && echo "/Library/Managed Preferences/org.chromium.Chromium.plist" ;;
    linux-chrome)   command -v google-chrome >/dev/null 2>&1 || command -v google-chrome-stable >/dev/null 2>&1 \
                      && echo "/etc/opt/chrome/policies/managed/qrl-quic.json" ;;
    linux-chromium) command -v chromium        >/dev/null 2>&1 || command -v chromium-browser >/dev/null 2>&1 \
                      && echo "/etc/chromium/policies/managed/qrl-quic.json" ;;
    linux-brave)    command -v brave-browser   >/dev/null 2>&1 || command -v brave >/dev/null 2>&1 \
                      && echo "/etc/brave/policies/managed/qrl-quic.json" ;;
    linux-edge)     command -v microsoft-edge  >/dev/null 2>&1 || command -v microsoft-edge-stable >/dev/null 2>&1 \
                      && echo "/etc/opt/edge/policies/managed/qrl-quic.json" ;;
    linux-opera)    command -v opera           >/dev/null 2>&1 && echo "/etc/opera/policies/managed/qrl-quic.json" ;;
    linux-vivaldi)  command -v vivaldi         >/dev/null 2>&1 \
                      && echo "/etc/opt/vivaldi/policies/managed/qrl-quic.json" ;;
    windows-chrome)   echo 'HKLM\Software\Policies\Google\Chrome' ;;
    windows-chromium) echo 'HKLM\Software\Policies\Chromium' ;;
    windows-brave)    echo 'HKLM\Software\Policies\BraveSoftware\Brave' ;;
    windows-edge)     echo 'HKLM\Software\Policies\Microsoft\Edge' ;;
    windows-opera)    echo 'HKLM\Software\Policies\Opera Software\Opera Stable' ;;
    windows-vivaldi)  echo 'HKLM\Software\Policies\Vivaldi' ;;
  esac
}

write_chromium_policy() {
  local browser="$1"
  local path; path="$(chromium_policy_path "$browser")"
  [[ -z "$path" ]] && return 0

  case "$OS" in
    macos)
      run sudo defaults write "$path" QuicAllowed -bool false
      ;;
    linux)
      run sudo mkdir -p "$(dirname "$path")"
      if [[ $DRY_RUN -eq 0 ]]; then
        echo "$CHROMIUM_POLICY_JSON" | sudo tee "$path" >/dev/null
      else
        echo "$ echo '$CHROMIUM_POLICY_JSON' | sudo tee $path"
      fi
      ;;
    windows)
      run reg add "$path" //v QuicAllowed //t REG_DWORD //d 0 //f
      ;;
  esac
  printf '  \xe2\x9c\x93 %-10s %s\n' "$browser" "$path"
}

undo_chromium_policy() {
  local browser="$1"
  local path; path="$(chromium_policy_path "$browser")"
  [[ -z "$path" ]] && return 0
  case "$OS" in
    macos)   run sudo defaults delete "$path" QuicAllowed 2>/dev/null || true ;;
    linux)   [[ -f "$path" ]] && run sudo rm "$path" ;;
    windows) run reg delete "$path" //v QuicAllowed //f 2>/dev/null || true ;;
  esac
  printf '  removed %s\n' "$path"
}

check_chromium_policy() {
  local browser="$1"
  local path; path="$(chromium_policy_path "$browser")" || true
  [[ -z "$path" ]] && return 0
  local state=absent
  local val
  case "$OS" in
    macos)
      val="$(defaults read "$path" QuicAllowed 2>/dev/null || true)"
      [[ "$val" == "0" ]] && state=set
      ;;
    linux)
      [[ -f "$path" ]] && state=present
      ;;
    windows)
      if reg query "$path" //v QuicAllowed >/dev/null 2>&1; then state=set; fi
      ;;
  esac
  if [[ "$state" != absent ]]; then
    printf '  \xe2\x9c\x93 %-14s QUIC disabled (%s)\n' "$browser" "$path"
  else
    printf '  \xe2\x9c\x97 %-14s not enforced (%s)\n' "$browser" "$path"
  fi
  return 0
}

# --- Firefox family ---------------------------------------------------

firefox_policy_path() {
  local browser="$1"
  case "$OS-$browser" in
    macos-firefox)         [[ -d "/Applications/Firefox.app"              ]] \
                             && echo "/Library/Application Support/Mozilla/policies.json" ;;
    macos-librewolf)       [[ -d "/Applications/LibreWolf.app"            ]] \
                             && echo "/Library/Application Support/LibreWolf/policies.json" ;;
    macos-waterfox)        [[ -d "/Applications/Waterfox.app"             ]] \
                             && echo "/Library/Application Support/Waterfox/policies.json" ;;
    macos-mullvad-browser) [[ -d "/Applications/Mullvad Browser.app"      ]] \
                             && echo "/Applications/Mullvad Browser.app/Contents/Resources/distribution/policies.json" ;;
    macos-tor-browser)     [[ -d "/Applications/Tor Browser.app"          ]] \
                             && echo "/Applications/Tor Browser.app/Contents/Resources/distribution/policies.json" ;;
    linux-firefox)         command -v firefox        >/dev/null 2>&1 && echo "/etc/firefox/policies/policies.json" ;;
    linux-librewolf)       command -v librewolf      >/dev/null 2>&1 && echo "/etc/librewolf/policies/policies.json" ;;
    linux-waterfox)        command -v waterfox       >/dev/null 2>&1 && echo "/etc/waterfox/policies/policies.json" ;;
    linux-mullvad-browser) [[ -d "$HOME/.mullvad-browser" || -d "/opt/mullvad-browser" ]] \
                             && echo "${HOME}/.mullvad-browser/Browser/distribution/policies.json" ;;
    linux-tor-browser)     [[ -d "$HOME/.tor-browser"     || -d "/opt/tor-browser"     ]] \
                             && echo "${HOME}/.tor-browser/Browser/distribution/policies.json" ;;
    windows-firefox)       echo 'HKLM\Software\Policies\Mozilla\Firefox' ;;
    windows-librewolf)     echo 'HKLM\Software\Policies\Mozilla\LibreWolf' ;;
    windows-waterfox)      echo 'HKLM\Software\Policies\Mozilla\Waterfox' ;;
    windows-mullvad-browser) [[ -d "$LOCALAPPDATA/Mullvad Browser" ]] \
                             && echo "$LOCALAPPDATA/Mullvad Browser/Browser/distribution/policies.json" ;;
    windows-tor-browser)   [[ -d "$LOCALAPPDATA/Tor Browser"        ]] \
                             && echo "$LOCALAPPDATA/Tor Browser/Browser/distribution/policies.json" ;;
  esac
}

write_firefox_policy() {
  local browser="$1"
  local path; path="$(firefox_policy_path "$browser")"
  [[ -z "$path" ]] && return 0
  local sudocmd="sudo"
  # Per-bundle distribution/policies.json in the .app lives under the
  # admin-owned /Applications on macOS but in the user's home on
  # Linux/Windows — no sudo needed when the file is in $HOME.
  case "$path" in
    "$HOME"/*|"$LOCALAPPDATA"/*) sudocmd="" ;;
  esac
  case "$OS" in
    macos|linux)
      if [[ -n "$sudocmd" ]]; then
        run $sudocmd mkdir -p "$(dirname "$path")"
        if [[ $DRY_RUN -eq 0 ]]; then
          echo "$FIREFOX_POLICY_JSON" | $sudocmd tee "$path" >/dev/null
        else
          echo "$ echo <firefox policy json> | $sudocmd tee $path"
        fi
      else
        run mkdir -p "$(dirname "$path")"
        if [[ $DRY_RUN -eq 0 ]]; then
          echo "$FIREFOX_POLICY_JSON" > "$path"
        else
          echo "$ echo <firefox policy json> > $path"
        fi
      fi
      ;;
    windows)
      # Windows path: managed prefs under HKLM\Software\Policies\Mozilla\...\Preferences
      for key_val in "network.http.http3.enable:0" "network.trr.mode:5"; do
        local k="${key_val%:*}" v="${key_val#*:}"
        run reg add "$path\\Preferences" //v "$k" //t REG_DWORD //d "$v" //f
      done
      ;;
  esac
  printf '  \xe2\x9c\x93 %-16s QUIC+DoH disabled (%s)\n' "$browser" "$path"
}

undo_firefox_policy() {
  local browser="$1"
  local path; path="$(firefox_policy_path "$browser")"
  [[ -z "$path" ]] && return 0
  local sudocmd="sudo"
  case "$path" in "$HOME"/*|"$LOCALAPPDATA"/*) sudocmd="" ;; esac
  case "$OS" in
    macos|linux)
      if [[ -f "$path" ]]; then
        if [[ -n "$sudocmd" ]]; then run $sudocmd rm "$path"
        else                         run rm "$path"; fi
      fi ;;
    windows) run reg delete "$path\\Preferences" //f 2>/dev/null || true ;;
  esac
  printf '  removed %s\n' "$path"
}

check_firefox_policy() {
  local browser="$1"
  local path; path="$(firefox_policy_path "$browser")" || true
  [[ -z "$path" ]] && return 0
  local state=absent
  case "$OS" in
    macos|linux)
      [[ -f "$path" ]] && state=present
      ;;
    windows)
      if reg query "$path\\Preferences" >/dev/null 2>&1; then state=present; fi
      ;;
  esac
  if [[ "$state" != absent ]]; then
    printf '  \xe2\x9c\x93 %-16s policy present (%s)\n' "$browser" "$path"
  else
    printf '  \xe2\x9c\x97 %-16s not enforced (%s)\n' "$browser" "$path"
  fi
  return 0
}

# --- Safari (macOS-only) ---------------------------------------------

SAFARI_MOBILECONFIG="${HOME}/.qrl-dashboard/qrl-disable-quic.mobileconfig"

generate_safari_mobileconfig() {
  [[ "$OS" != macos || ! -d /Applications/Safari.app ]] && return 0
  mkdir -p "$(dirname "$SAFARI_MOBILECONFIG")"
  cat > "$SAFARI_MOBILECONFIG" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>PayloadIdentifier</key>   <string>qrl.popup.node.disable-quic</string>
  <key>PayloadType</key>          <string>Configuration</string>
  <key>PayloadUUID</key>          <string>B7C2FB9E-0000-0000-0000-000000000001</string>
  <key>PayloadVersion</key>       <integer>1</integer>
  <key>PayloadDisplayName</key>   <string>QRL popup-node — disable QUIC</string>
  <key>PayloadOrganization</key>  <string>QRL popup-node</string>
  <key>PayloadContent</key>
  <array>
    <dict>
      <key>PayloadType</key>          <string>com.apple.Safari</string>
      <key>PayloadIdentifier</key>    <string>qrl.popup.node.safari.disable-quic</string>
      <key>PayloadUUID</key>          <string>B7C2FB9E-0000-0000-0000-000000000002</string>
      <key>PayloadVersion</key>       <integer>1</integer>
      <key>PayloadDisplayName</key>   <string>Safari: disable QUIC/HTTP3</string>
      <key>QUICServicesEnabled</key>  <false/>
    </dict>
  </array>
</dict>
</plist>
EOF
  printf '  \xe2\x9c\x93 %-16s mobileconfig written: %s\n' "safari" "$SAFARI_MOBILECONFIG"
  echo '                      double-click in Finder to install; requires login password.'
}

undo_safari_mobileconfig() {
  [[ -f "$SAFARI_MOBILECONFIG" ]] && run rm "$SAFARI_MOBILECONFIG"
  echo "  (installed Safari profile removed via System Settings → Privacy & Security → Profiles)"
}

check_safari_mobileconfig() {
  [[ "$OS" != macos || ! -d /Applications/Safari.app ]] && return 0
  if [[ -f "$SAFARI_MOBILECONFIG" ]]; then
    printf '  \xe2\x9c\x93 %-16s mobileconfig generated: %s\n' "safari" "$SAFARI_MOBILECONFIG"
  else
    printf '  \xe2\x9c\x97 %-16s mobileconfig not generated\n' "safari"
  fi
}

# ============================================================
# Drivers
# ============================================================

CHROMIUM_BROWSERS=(chrome chromium brave edge opera vivaldi arc)
FIREFOX_BROWSERS=(firefox librewolf waterfox mullvad-browser tor-browser)

enforce() {
  echo "=== $OS — enforcing QUIC-disabled across all installed browsers ==="
  [[ "$OS" != windows ]] && { sudo -v || true; }
  for b in "${CHROMIUM_BROWSERS[@]}"; do write_chromium_policy "$b"; done
  for b in "${FIREFOX_BROWSERS[@]}";   do write_firefox_policy  "$b"; done
  generate_safari_mobileconfig
  echo
  echo "Restart every browser for the policy to take effect."
  echo "Pale Moon is skipped — it uses Goanna, never shipped HTTP/3."
}

undo() {
  echo "=== $OS — removing QUIC-disable policies ==="
  [[ "$OS" != windows ]] && { sudo -v || true; }
  for b in "${CHROMIUM_BROWSERS[@]}"; do undo_chromium_policy "$b"; done
  for b in "${FIREFOX_BROWSERS[@]}";   do undo_firefox_policy  "$b"; done
  undo_safari_mobileconfig
  echo
  echo "Restart browsers to re-enable QUIC."
}

check() {
  echo "=== $OS — QUIC-disable enforcement state ==="
  echo "-- Chromium family --"
  for b in "${CHROMIUM_BROWSERS[@]}"; do check_chromium_policy "$b"; done
  echo "-- Firefox family --"
  for b in "${FIREFOX_BROWSERS[@]}";  do check_firefox_policy  "$b"; done
  echo "-- WebKit --"
  check_safari_mobileconfig
}

case "$MODE" in
  enforce) enforce ;;
  undo)    undo    ;;
  check)   check   ;;
esac
