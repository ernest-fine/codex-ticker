#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

scratch=$(mktemp -d "${TMPDIR:-/tmp}/ticker-banked-test.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
mkdir -p "$scratch/home"
cat > "$scratch/codex" <<'STUB'
#!/bin/bash
while IFS= read -r line; do
    case "$line" in
        *'"initialize"'*) echo '{"id":1,"result":{}}' ;;
        *'"account/rateLimits/read"'*|*'"account\/rateLimits\/read"'*)
            reset=$(( $(date +%s) + 3600 ))
            summary=""
            if [[ -n "${TICKER_EXPECT_BANKED:-}" ]]; then
                summary=",\"rateLimitResetCredits\":{\"availableCount\":$TICKER_EXPECT_BANKED,\"credits\":[{\"status\":\"available\",\"expiresAt\":$reset}]}"
            fi
            printf '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":20,"windowDurationMins":10080,"resetsAt":%s}}%s}}\n' "$reset" "$summary"
            ;;
        *'"model/list"'*|*'"model\/list"'*) echo '{"id":3,"result":{"data":[]}}' ;;
        *'"initialized"'*) ;;
        *) printf "%s\n" "$line" > "$TICKER_STUB_UNEXPECTED"; exit 1 ;;
    esac
done
STUB
chmod +x "$scratch/codex"
swiftc -parse-as-library -module-cache-path "$scratch/modules" Telemetry.swift tests/BankedResetTests.swift -o "$scratch/tests"
for count in 2 0 ""; do
    if ! CODEX_HOME="$scratch/home" CODEX_TICKER_CODEX="$scratch/codex" TICKER_EXPECT_BANKED="$count" \
        TICKER_STUB_UNEXPECTED="$scratch/unexpected" "$scratch/tests"; then
        if [[ -f "$scratch/unexpected" ]]; then
            printf "Unexpected request: "
            cat "$scratch/unexpected"
        fi
        exit 1
    fi
done
