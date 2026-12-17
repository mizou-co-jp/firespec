#!/usr/bin/env bash
# Generates rules from test/rules/spec.yaml and runs them in the Firestore
# emulator with @firebase/rules-unit-testing, once per update mode.
#
# Needs Node 22+ and Java 21+ (the emulator). Everything from npm goes into
# test/rules/node_modules, the emulator jar into test/rules/.emulators and
# firebase-tools' settings into test/rules/.config. Nothing is installed
# globally, nothing logs in, and the project id starts with demo- so the
# emulator never talks to a real project.
#
# Usage: tool/test_rules.sh            (both update modes)
#        tool/test_rules.sh full       (one mode)
# Set FIRESPEC_JAVA_HOME to pick a JDK.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
dir="$root/test/rules"
modes=("${@:-full changed}")
read -r -a modes <<<"${modes[*]}"

java_major() {
  "$1/bin/java" -version 2>&1 | sed -n 's/.*version "\([0-9]*\).*/\1/p' | head -1
}

# A JDK of 21 or later.
pick_java() {
  local candidates=()
  [[ -n "${FIRESPEC_JAVA_HOME:-}" ]] && candidates+=("$FIRESPEC_JAVA_HOME")
  [[ -n "${JAVA_HOME:-}" ]] && candidates+=("$JAVA_HOME")
  if command -v java >/dev/null; then
    candidates+=("$(cd "$(dirname "$(readlink -f "$(command -v java)")")/.." && pwd)")
  fi
  local jh
  jh="$(/usr/libexec/java_home -v 21+ 2>/dev/null || true)"
  [[ -n "$jh" ]] && candidates+=("$jh")
  for brew in /opt/homebrew/opt/openjdk /usr/local/opt/openjdk; do
    [[ -d "$brew" ]] && candidates+=("$brew")
  done
  for c in "${candidates[@]}"; do
    [[ -x "$c/bin/java" ]] || continue
    local major
    major="$(java_major "$c")"
    if [[ -n "$major" && "$major" -ge 21 ]]; then
      echo "$c"
      return 0
    fi
  done
  return 1
}

if ! JAVA_HOME="$(pick_java)"; then
  echo "test_rules: Java 21 or later is required for the Firestore emulator." >&2
  echo "Install a JDK or set FIRESPEC_JAVA_HOME. Not running the emulator test." >&2
  exit 2
fi
export JAVA_HOME
export PATH="$JAVA_HOME/bin:$PATH"

if ! command -v node >/dev/null; then
  echo "test_rules: Node 22 or later is required." >&2
  exit 2
fi

if ! command -v dart >/dev/null; then
  echo "test_rules: dart is not on PATH." >&2
  exit 2
fi

cd "$dir"
if [[ ! -x node_modules/.bin/firebase ]]; then
  npm install --no-audit --no-fund
fi

# Keep firebase-tools' downloads and settings inside test/rules.
export FIREBASE_EMULATORS_PATH="$dir/.emulators"
export XDG_CONFIG_HOME="$dir/.config"
export CI=true

# The example spec's rules too (compiled and tried once per mode).
example="$dir/example.rules"

for mode in "${modes[@]}"; do
  rules="$dir/$mode.rules"
  echo "== update mode: $mode"
  (cd "$root" && dart run bin/firespec.dart gen rules test/rules/spec.yaml \
    -o "$rules" --update "$mode" --force)
  (cd "$root" && dart run bin/firespec.dart gen rules example/firestore.yaml \
    -o "$example" --update "$mode" --force)
  FIRESPEC_RULES="$rules" FIRESPEC_EXAMPLE_RULES="$example" \
    FIRESPEC_UPDATE="$mode" \
    node_modules/.bin/firebase emulators:exec --only firestore \
    --project demo-firespec \
    "node --test --test-reporter=spec rules.test.mjs"
done
