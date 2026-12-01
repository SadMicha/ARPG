#!/usr/bin/env bash
# Runs every CI check locally (same order as .github/workflows/ci.yml) and stops at the first failure.
#   bash scripts/check.sh          check only
#   bash scripts/check.sh --fix    format with StyLua first
# Needs the aftman tools (rojo, selene, stylua, lune). luau-lsp is optional: the strict type check is skipped
# with a warning when it is not on PATH (or in aftman's tool storage).
set -euo pipefail
cd "$(dirname "$0")/.."

LSP_DEFS_VERSION="${LSP_DEFS_VERSION:-}"
step() { printf '\n== %s\n' "$1"; }

if [[ "${1:-}" == "--fix" ]]; then
	step "Format (StyLua, writing)"
	stylua src tests
fi

step "Format check (StyLua)"
stylua --check src tests

step "Lint (Selene)"
selene src tests

step "Build places (Rojo)"
mkdir -p build
for project in default prologue hub run; do
	rojo build "$project.project.json" --output "build/$project.rbxl" >/dev/null
	echo "built $project"
done

step "Compile (real Luau compiler: register limits and other compile-time errors)"
lune run scripts/compile.luau src tests

step "Logic and Config tests"
if command -v luau >/dev/null 2>&1; then
	luau tests/run.luau
else
	lune run tests/run.luau
fi

step "No debug remotes in shipped code"
if grep -rnE 'Debug[A-Za-z]*"' src --include='*.luau' | grep -iE 'Remote(Event|Function)|Remotes'; then
	echo "Debug remotes found in src/"
	exit 1
fi
echo "none"

step "Strict type check (luau-lsp)"
LSP="$(command -v luau-lsp || true)"
if [[ -z "$LSP" ]]; then
	LSP="$(ls -d "$HOME"/.aftman/tool-storage/johnnymorganz/luau-lsp/*/ 2>/dev/null | tail -1)"
	[[ -n "$LSP" ]] && LSP="$(ls "$LSP"luau-lsp* | head -1)"
fi
if [[ -z "$LSP" ]]; then
	echo "WARNING: luau-lsp not found, strict type check skipped (CI still runs it)"
else
	# The definitions file must match the luau-lsp version, so read the version from the binary.
	version="${LSP_DEFS_VERSION:-$("$LSP" --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)}"
	defs="build/globalTypes-$version.d.luau"
	if [[ ! -s "$defs" ]]; then
		curl -sSfL -o "$defs" "https://raw.githubusercontent.com/JohnnyMorganz/luau-lsp/$version/scripts/globalTypes.d.luau"
	fi
	rojo sourcemap default.project.json -o build/sourcemap.json >/dev/null
	out="$("$LSP" analyze --sourcemap=build/sourcemap.json --definitions="$defs" --base-luaurc=.luaurc src 2>&1 || true)"
	errors="$(printf '%s\n' "$out" | grep -E 'TypeError|SyntaxError|UnknownType|\): [A-Z][A-Za-z]+Error' || true)"
	printf '%s\n' "$out" | grep -vE '^\[(INFO|WARN)\]' || true
	if [[ -n "$errors" ]]; then
		echo "strict type errors found"
		exit 1
	fi
fi

printf '\nAll checks passed.\n'
