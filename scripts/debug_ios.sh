#!/bin/bash
# Interactive macOS launcher for debugging No Wave on a physical iOS device or iOS Simulator.
set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/lib/common.sh"

usage() {
  cat <<'EOF'
Usage: scripts/debug_ios.sh [--config env.json | --local-only] [--device UDID_OR_NAME] [--list-devices] [--boot-timeout SECONDS]

Lists connected physical iOS devices and available iOS Simulators, lets you pick one
interactively (↑/↓ move, Space select, Enter confirm), boots the simulator if needed,
and runs `flutter run --debug`. No simulator is erased or shut down.
EOF
}

config='env.json'
config_explicit=0
local_only=0
device=''
list_only=0
boot_timeout=300
while (($#)); do
  case "$1" in
    --config|--device|--boot-timeout)
      [[ $# -ge 2 ]] || fail "Missing value for $1."
      case "$1" in
        --config) config="$2"; config_explicit=1 ;;
        --device) device="$2" ;;
        --boot-timeout) boot_timeout="$2" ;;
      esac
      shift 2 ;;
    --local-only) local_only=1; shift ;;
    --list-devices) list_only=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) fail "Unknown option: $1" ;;
  esac
done

[[ "$boot_timeout" =~ ^[0-9]+$ ]] && ((boot_timeout >= 1 && boot_timeout <= 1800)) || fail 'Boot timeout must be 1–1800 seconds.'
require_macos
require_command open

discover_ios_targets() {
  local flutter_json sim_json
  flutter_json="$(flutter devices --machine 2>/dev/null || true)"
  sim_json="$(xcrun simctl list devices available -j 2>/dev/null || true)"
  FLUTTER_DEVICES_JSON="$flutter_json" SIMCTL_DEVICES_JSON="$sim_json" python3 - <<'PY'
import json, os, re, sys

targets = []

raw_flutter = os.environ.get('FLUTTER_DEVICES_JSON', '').strip()
if raw_flutter:
    start = raw_flutter.find('[')
    if start != -1:
        try:
            items = json.loads(raw_flutter[start:])
        except ValueError:
            items = []
        for item in items:
            if not isinstance(item, dict):
                continue
            platform = str(item.get('targetPlatform') or '').lower()
            if not platform.startswith('ios') or item.get('emulator', False):
                continue
            dev_id = str(item.get('id') or '').strip()
            name = str(item.get('name') or dev_id).strip()
            sdk = str(item.get('sdk') or 'iOS').strip()
            if dev_id:
                targets.append(('physical', dev_id, name, sdk, 'Connected'))

raw_sim = os.environ.get('SIMCTL_DEVICES_JSON', '').strip()
sims = []
if raw_sim:
    try:
        payload = json.loads(raw_sim)
    except ValueError:
        payload = {}
    for runtime, devices in (payload.get('devices') or {}).items():
        if 'iOS' not in runtime:
            continue
        match = re.search(r'iOS[- ](\d+)[-.](\d+)', runtime)
        version_tuple = (int(match.group(1)), int(match.group(2))) if match else (0, 0)
        version_label = f'iOS {version_tuple[0]}.{version_tuple[1]}' if match else runtime
        for dev in devices or []:
            if not isinstance(dev, dict) or not dev.get('isAvailable', True):
                continue
            udid = str(dev.get('udid') or '').strip()
            name = str(dev.get('name') or '').strip()
            state = str(dev.get('state') or 'Shutdown').strip()
            if not udid or not name:
                continue
            is_booted = 0 if state == 'Booted' else 1
            is_iphone = 0 if 'iPhone' in name else 1
            sort_key = (is_booted, is_iphone, -version_tuple[0], -version_tuple[1], name)
            sims.append((sort_key, ('simulator', udid, name, version_label, state)))

sims.sort(key=lambda pair: pair[0])
for _, entry in sims:
    targets.append(entry)

for kind, dev_id, name, sdk, state in targets:
    print(f'{kind}\t{dev_id}\t{name}\t{sdk}\t{state}')
PY
}

select_target_non_interactive() {
  local requested="$1"
  local list_data="$2"
  REQUESTED_DEVICE="$requested" TARGET_LIST="$list_data" python3 - <<'PY'
import os, sys

requested = os.environ.get('REQUESTED_DEVICE', '').strip()
lines = [line for line in os.environ.get('TARGET_LIST', '').splitlines() if line.strip()]
targets = [line.split('\t') for line in lines if len(line.split('\t')) == 5]
if not targets:
    sys.exit('No available iOS devices or simulators found. Connect an iPhone/iPad or install an iOS Simulator runtime in Xcode.')

if requested:
    exact_id = [t for t in targets if t[1] == requested]
    if len(exact_id) == 1:
        print('\t'.join(exact_id[0]))
        sys.exit(0)
    exact_name = [t for t in targets if t[2] == requested]
    if len(exact_name) == 1:
        print('\t'.join(exact_name[0]))
        sys.exit(0)
    if len(exact_name) > 1:
        sys.exit(f'Multiple iOS devices match "{requested}". Pass the exact UDID instead.')
    sys.exit(f'iOS device "{requested}" was not found. Run scripts/debug_ios.sh --list-devices to inspect available targets.')

print('\t'.join(targets[0]))
PY
}

select_target_interactive() {
  local -a kinds=() ids=() names=() sdks=() states=()
  local kind dev_id name sdk state
  while IFS=$'\t' read -r kind dev_id name sdk state; do
    [[ -n "$dev_id" ]] || continue
    kinds+=("$kind")
    ids+=("$dev_id")
    names+=("$name")
    sdks+=("$sdk")
    states+=("$state")
  done <<< "$1"

  local count="${#ids[@]}"
  ((count > 0)) || fail 'No available iOS devices or simulators found.'

  local cursor=0 selected=-1 key='' seq='' rendered=0 i mark prefix tag
  render_menu() {
    if ((rendered > 0)); then
      printf '\033[%dA' "$rendered" >&2
    fi
    printf '\033[2KSelect iOS device (↑/↓ move, Space select, Enter confirm, q cancel):\n' >&2
    for ((i = 0; i < count; i++)); do
      if ((i == cursor)); then prefix='>'; else prefix=' '; fi
      if ((i == selected)); then mark='x'; else mark=' '; fi
      if [[ "${kinds[$i]}" == physical ]]; then tag='Physical'; else tag='Simulator'; fi
      printf '\033[2K  %s [%s] %s (%s · %s · %s)\n' "$prefix" "$mark" "${names[$i]}" "${sdks[$i]}" "$tag" "${states[$i]}" >&2
    done
    rendered=$((count + 1))
  }

  printf '\033[?25l' >&2
  trap 'printf "\033[?25h" >&2' RETURN
  render_menu
  while true; do
    IFS= read -rsn1 key </dev/tty || break
    if [[ "$key" == $'\x1b' ]]; then
      IFS= read -rsn2 -t 0.1 seq </dev/tty || seq=''
      case "$seq" in
        '[A') ((cursor = (cursor - 1 + count) % count)) ;;
        '[B') ((cursor = (cursor + 1) % count)) ;;
      esac
      render_menu
    elif [[ "$key" == 'k' || "$key" == 'K' ]]; then
      ((cursor = (cursor - 1 + count) % count))
      render_menu
    elif [[ "$key" == 'j' || "$key" == 'J' ]]; then
      ((cursor = (cursor + 1) % count))
      render_menu
    elif [[ "$key" == ' ' ]]; then
      selected=$cursor
      render_menu
    elif [[ -z "$key" || "$key" == $'\n' || "$key" == $'\r' ]]; then
      if ((selected < 0)); then selected=$cursor; fi
      break
    elif [[ "$key" == 'q' || "$key" == 'Q' ]]; then
      printf '\033[?25h\n' >&2
      fail 'Cancelled by user.'
    fi
  done
  printf '\033[?25h' >&2
  printf '%s\t%s\t%s\t%s\t%s\n' "${kinds[$selected]}" "${ids[$selected]}" "${names[$selected]}" "${sdks[$selected]}" "${states[$selected]}"
}

wait_for_simulator_boot() {
  local udid="$1" timeout="$2"
  python3 - "$udid" "$timeout" <<'PY'
import subprocess, sys

udid = sys.argv[1]
timeout = int(sys.argv[2])
try:
    result = subprocess.run(
        ['xcrun', 'simctl', 'bootstatus', udid, '-b'],
        timeout=timeout,
        check=False,
    )
except subprocess.TimeoutExpired:
    sys.exit(f'Simulator boot timed out after {timeout}s.')
if result.returncode != 0:
    sys.exit(f'Simulator bootstatus failed with exit code {result.returncode}.')
PY
}

targets="$(discover_ios_targets)"
if ((list_only == 1)); then
  if [[ -z "$targets" ]]; then
    printf 'No available iOS devices or simulators found.\n'
    exit 0
  fi
  printf '%-10s %-38s %-28s %-14s %s\n' 'TYPE' 'ID' 'NAME' 'SDK' 'STATE'
  while IFS=$'\t' read -r kind dev_id name sdk state; do
    [[ -n "$dev_id" ]] || continue
    printf '%-10s %-38s %-28s %-14s %s\n' "$kind" "$dev_id" "$name" "$sdk" "$state"
  done <<< "$targets"
  exit 0
fi

check_flutter_version

is_interactive=0
if [[ -t 0 && -t 1 && -z "${CI:-}" && "${BELOG_NO_PROMPT:-0}" != '1' ]]; then
  is_interactive=1
fi

if ((local_only == 0)); then
  config_candidate="$config"
  [[ "$config_candidate" = /* ]] || config_candidate="$PROJECT_ROOT/$config_candidate"
  if [[ ! -f "$config_candidate" ]]; then
    if ((config_explicit == 0 && is_interactive == 1)); then
      printf 'No %s found.\n' "$config"
      printf 'Enter API_BASE_URL (e.g. http://localhost:3000) to create %s, or press Enter for offline local-only mode: ' "$config"
      IFS= read -r entered_url </dev/tty || entered_url=''
      entered_url="$(printf '%s' "$entered_url" | xargs)"
      if [[ -z "$entered_url" ]]; then
        local_only=1
        printf 'Starting in offline local-only mode (no backend configured).\n'
      else
        API_URL="$entered_url" TARGET_CFG="$config_candidate" python3 - <<'PY'
import json, os
from pathlib import Path
Path(os.environ['TARGET_CFG']).write_text(
    json.dumps({'API_BASE_URL': os.environ['API_URL'], 'WEB_BASE_URL': ''}, indent=2) + '\n',
    encoding='utf-8',
)
PY
        resolve_config "$config"
        validate_config ios debug
      fi
    else
      fail "Config not found: $config. Copy env.example.json to env.json, or pass --local-only for offline mode."
    fi
  else
    resolve_config "$config"
    validate_config ios debug
  fi
fi

cd "$PROJECT_ROOT"

if [[ -z "$device" && "$is_interactive" -eq 1 ]]; then
  selection="$(select_target_interactive "$targets")"
else
  selection="$(select_target_non_interactive "$device" "$targets")" || fail "$selection"
fi

IFS=$'\t' read -r target_kind udid target_name target_sdk target_state <<< "$selection"
[[ -n "$udid" ]] || fail 'Selected iOS target did not have a UDID.'

if [[ "$target_kind" == physical ]]; then
  printf 'Using physical iOS device: %s (%s, %s).\n' "$target_name" "$udid" "$target_sdk"
else
  printf 'Using iOS simulator: %s (%s, %s, %s).\n' "$target_name" "$udid" "$target_sdk" "$target_state"
  if [[ "$target_state" != Booted ]]; then
    xcrun simctl boot "$udid" || fail 'Could not boot the selected simulator.'
  fi
  open -a Simulator
  wait_for_simulator_boot "$udid" "$boot_timeout"
fi

flutter pub get
if ((local_only == 1)); then
  flutter run --debug -d "$udid"
else
  flutter run --debug -d "$udid" --dart-define-from-file="$CONFIG_PATH" --dart-define=BELOG_DEV_BACKEND_CHECK=true
fi
