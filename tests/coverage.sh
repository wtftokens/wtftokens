#!/bin/bash
# Requires rustup component add llvm-tools-preview. Use a fresh profile directory per run.
set -euo pipefail
cd "$(dirname "$0")/.."
export CARGO_TARGET_DIR="$PWD/target/coverage"
mkdir -p "$CARGO_TARGET_DIR"
run=$(mktemp -d "$CARGO_TARGET_DIR/run.XXXXXX")
echo "Reports: $run"
host=$(rustc -vV | awk '/^host:/ {print $2}')
tools="$(rustc --print sysroot)/lib/rustlib/$host/bin"
export LLVM_PROFILE_FILE="$run/rust-%m-%p.profraw"
export RUSTFLAGS="-C instrument-coverage"
cargo test --locked --all-targets --message-format=json > "$run/tests.json"
cargo build --locked --quiet
bin="$CARGO_TARGET_DIR/debug/wtftokens"
python3 tests/replay.py
WTFTOKENS_REPLAY_DIR=tests/replay-data cargo test --locked --lib local_usage_history -- --ignored
for test in cli watch menu_watch smart_alerts menu_usage terminal; do
    python3 "tests/$test.py" "$bin" >/dev/null
done
objects=()
while IFS= read -r exe; do objects+=(-object "$exe"); done < <(python3 - "$run/tests.json" <<'PY'
import json,sys
for line in open(sys.argv[1]):
    if line.startswith("{"):
        row=json.loads(line)
        if row.get("executable") and row.get("profile",{}).get("test"):
            print(row["executable"])
PY
)
"$tools/llvm-profdata" merge -sparse "$run"/rust*.profraw -o "$run/rust.profdata"
for action in report show; do
    "$tools/llvm-cov" "$action" "$bin" "${objects[@]}" -instr-profile="$run/rust.profdata" "$PWD/src" > "$run/rust-$action.txt"
done
cat "$run/rust-report.txt"
if [[ $(uname) == Darwin ]]; then
    export LLVM_PROFILE_FILE="$run/swift-%m-%p.profraw"
    export CODEX_HOME="$run/demo" CLAUDE_CONFIG_DIR="$run/demo"
    mkdir -p "$run/demo/sessions" "$run/demo/projects"
    swiftc -parse-as-library -D PREVIEW -module-cache-path "$PWD/target/swift-cache" -profile-generate -profile-coverage-mapping macos/*.swift -o "$run/menu"
    ln -s "$bin" "$run/engine"
    # The bridge launches both Swift and Rust with different LLVM profile formats.
    LLVM_PROFILE_FILE="$run/bridge-%m-%p.profraw" python3 tests/menu_usage.py "$bin" "$run/menu"
    for test in away smart history links monitor quota first-run; do "$run/menu" --verify-$test; done
    for screen in --budgets --settings --history --usage --weekly --away --alerts --welcome --feedback --claude --review; do "$run/menu" "$screen"; done
    xcrun llvm-profdata merge -sparse "$run"/swift*.profraw -o "$run/swift.profdata"
    for action in report show; do
        xcrun llvm-cov "$action" "$run/menu" -instr-profile="$run/swift.profdata" -ignore-filename-regex='Preview.swift' > "$run/swift-$action.txt"
    done
    cat "$run/swift-report.txt"
fi
