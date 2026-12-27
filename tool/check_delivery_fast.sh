#!/usr/bin/env bash
# Quick development check. Release gates still run the complete suite.
set -euo pipefail
cd "$(dirname "$0")/.."
bash tool/verify_android.sh --preflight
flutter pub get --enforce-lockfile
tests=(test/direct_peer_test.dart test/direct_delivery_test.dart
       test/mqtt_relay_test.dart test/tor_policy_test.dart)
for optional in test/production_routes_test.dart test/delivery_plan_test.dart; do
  if [[ -f "$optional" ]]; then tests+=("$optional"); fi
done
flutter test --no-pub -j 2 "${tests[@]}"
