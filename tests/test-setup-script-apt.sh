#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# SPDX-FileCopyrightText: 2026 The Linux Foundation
#
# Check that every job running the consumer's setup_script first
# switches APT to HTTPS.
#
# A job runs the script when a step passes setup_script to an action
# or is named 'Run the setup script'. Each such job must have exactly
# one apt-https-enforce-action step, placed before the first of those,
# with the condition below (compared without whitespace) and
# http_fallback_override set from vars.APT_HTTP_FALLBACK. No other job
# may call the action. Every reference to the action must be a plain
# 'uses: <action>@<40-hex SHA>  # vX.Y.Z' line, and all must agree;
# the check holds no SHA or version, so a Dependabot bump passes.
#
# With no arguments it checks the three lanes, then mutates copies of
# them in each way it must catch and expects every mutant to fail, and
# reformats a copy in a way it must accept and expects that to pass.
# With --check <workflow>..., it checks those files alone.
#
# Usage: bash tests/test-setup-script-apt.sh [--check <workflow>...]
#
# Requires yq (mikefarah, v4).

set -euo pipefail

ACTION='lfreleng-actions/apt-https-enforce-action'
SCRIPT_STEP='Run the setup script'
CONDITION="inputs.setup_script != '' && runner.os == 'Linux'"
CONDITION+=" && runner.environment == 'github-hosted'"
# Split so no runner evaluates the expression.
OVERRIDE="$(printf '%s{{ vars.APT_HTTP_FALLBACK }}' '$')"
LANES=(
  .github/workflows/build-test.yaml
  .github/workflows/build-test-release.yaml
  .github/workflows/merge.yaml
)

if ! command -v yq >/dev/null; then
  echo "::error::$0 requires yq (mikefarah, v4)" >&2
  exit 2
fi

action_re="${ACTION//./\\.}"
line_re="^[[:space:]]*(-[[:space:]]+)?uses:[[:space:]]+${action_re}@"
line_re+="([0-9a-f]{40})[[:space:]]+#[[:space:]]+(v[0-9]+\.[0-9]+\.[0-9]+)"
line_re+="[[:space:]]*$"

# One line per step: job, index, whether it calls the action, whether
# it runs the script, the step's if and its http_fallback_override.
# Bash gives each step its kind (apt, script or other): yq has no
# if-then-else before v4.54.1. Tab is IFS whitespace, so read would
# merge an empty field into the next: each free-text field carries a
# leading '='.
# shellcheck disable=SC2016  # yq variables, not shell expansions
steps_expr='.jobs | to_entries[] | .key as $job
  | (.value.steps // []) | to_entries[]
  | [$job, .key,
     ((.value.uses // "") | downcase
      | test("^'"${action_re//\\/\\\\}"'([/@]|$)")),
     (((.value.with // {}) | has("setup_script"))
      or (.value.name // "") == "'"$SCRIPT_STEP"'"),
     "=" + (.value.if // ""),
     "=" + (.value.with.http_fallback_override // "")]
  | @tsv'

squash() { tr -d '[:space:]' <<< "$1"; }

# check <workflow>...: print findings and return 1 on any.
check() {
  local failed=0 file job index is_apt is_script kind cond override
  local first='' pin
  local -A apt script before
  local -a jobs
  pass() { echo "✅ $1"; }
  miss() { echo "::error::$*"; failed=1; }
  for file in "$@"; do
    if [ ! -f "$file" ]; then
      miss "$file not found"
      continue
    fi
    apt=()
    script=()
    before=()
    jobs=()
    local rows
    if ! rows="$(yq -r "$steps_expr" "$file" 2>&1)"; then
      miss "$file does not parse as YAML: $rows"
      continue
    fi
    while IFS=$'\t' read -r job index is_apt is_script cond override; do
      [ -n "$job" ] || continue
      kind=other
      [ "$is_script" != true ] || kind=script
      [ "$is_apt" != true ] || kind=apt
      cond="${cond#=}"
      override="${override#=}"
      case "$kind" in
        apt)
          apt[$job]=$(( ${apt[$job]:-0} + 1 ))
          [[ -v script[$job] ]] || before[$job]=1
          if [ "$(squash "$cond")" != "$(squash "$CONDITION")" ]; then
            miss "$file: job $job step $index runs if '$cond'," \
              "not '$CONDITION'"
          fi
          if [ "$override" != "$OVERRIDE" ]; then
            miss "$file: job $job step $index passes" \
              "http_fallback_override '$override', not '$OVERRIDE'"
          fi
          ;;
        script)
          if [[ ! -v script[$job] ]]; then
            script[$job]=1
            jobs+=("$job")
          fi
          ;;
      esac
    done <<< "$rows"
    if [ "${#jobs[@]}" -eq 0 ]; then
      miss "$file has no job that runs setup_script"
    fi
    for job in "${jobs[@]}"; do
      if [ "${apt[$job]:-0}" -ne 1 ]; then
        miss "$file: job $job runs setup_script with" \
          "${apt[$job]:-0} $ACTION step(s), not 1"
      elif [[ ! -v before[$job] ]]; then
        miss "$file: job $job runs setup_script before its $ACTION step"
      else
        pass "$file: job $job enforces HTTPS before setup_script"
      fi
    done
    for job in "${!apt[@]}"; do
      if [[ ! -v script[$job] ]]; then
        miss "$file: job $job calls $ACTION but runs no setup_script"
      fi
    done
    local lines parsed
    lines="$(grep -iF "$ACTION@" "$file" \
      | grep -vE '^[[:space:]]*#' || true)"
    parsed="$(yq -r "[.. | select(tag == \"!!map\" and has(\"uses\"))
      | .uses | select(tag == \"!!str\")
      | select(downcase | contains(\"apt-https-enforce-action\"))]
      | length" "$file")"
    if [ "$parsed" -ne "$(grep -c . <<< "$lines" || true)" ]; then
      miss "$file has $parsed $ACTION call(s) in its YAML that are not" \
        "each one plain 'uses:' line"
    fi
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      if [[ ! "$line" =~ $line_re ]]; then
        miss "$file: '${line#"${line%%[![:space:]]*}"}' is not a plain" \
          "'uses: $ACTION@<40-hex commit SHA>  # vX.Y.Z'"
        continue
      fi
      # SHA and version alone, so spacing around the '#' is not a pin.
      # Group 1 is the optional '- ' list marker.
      pin="${BASH_REMATCH[2]} # ${BASH_REMATCH[3]}"
      if [ -z "$first" ]; then
        first="$pin"
      elif [ "$pin" != "$first" ]; then
        miss "$file pins $ACTION at '$pin', not '$first' as elsewhere"
      fi
    done <<< "$lines"
  done
  if [ "$failed" -eq 0 ]; then
    pass "Every $ACTION reference names one commit and its release"
  fi
  return "$failed"
}

if [[ "${1:-}" == --check ]]; then
  shift
  [ "$#" -gt 0 ] || { echo "Usage: $0 [--check <workflow>...]" >&2; exit 2; }
  check "$@"
  exit
fi

failed=0
check "${LANES[@]}" || failed=1

# Mutants: each must fail. The verify and release lanes' copies stand
# in for all three, each mutated in one way.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
apt_sel="select((.uses // \"\") | test(\"apt-https-enforce-action@\"))"
NEWER='0123456789abcdef0123456789abcdef01234567'

# mutate <name>: change the copy in the named way.
mutate() {
  case "$1" in
    drop-tests)
      yq -i "del(.jobs.tests.steps[] | $apt_sel)" "$copy" ;;
    drop-crate-verify)
      yq -i "del(.jobs[\"crate-verify\"].steps[] | $apt_sel)" "$copy" ;;
    move-after)
      yq -i ".jobs.build.steps |= ([.[] | select(. as \$s | [\$s | $apt_sel]
        | length == 0)] + [.[] | $apt_sel])" "$copy" ;;
    twice)
      yq -i ".jobs.build.steps |= ([.[] | $apt_sel] + .)" "$copy" ;;
    in-audit)
      yq -i ".jobs.audit.steps += [.jobs.build.steps[] | $apt_sel]" \
        "$copy" ;;
    no-guard)
      sed -i "0,/if: inputs.setup_script != '' \&\& runner/s//if: runner/" \
        "$copy" ;;
    self-hosted)
      sed -i "0,/ \&\& runner.environment == 'github-hosted'/s///" \
        "$copy" ;;
    no-override)
      sed -i "0,/http_fallback_override: .*/s//http_fallback_override: 'true'/" \
        "$copy" ;;
    on-tag)
      sed -i -E "0,/(apt-https-enforce-action@)[0-9a-f]{40}/s//\1v0.0.1/" \
        "$copy" ;;
    respaced)
      sed -i -E "0,/(apt-https-enforce-action@[0-9a-f]{40})[[:space:]]+#/s//\1 #/" \
        "$copy" ;;
    other-version)
      sed -i -E "0,/(apt-https-enforce-action@[0-9a-f]{40}[[:space:]]+#[[:space:]]+v[0-9]+\.[0-9]+\.[0-9]+)/s//\10/" \
        "$copy" ;;
    uses-first)
      # The first step's uses becomes its first key: '- uses: ...'.
      awk '
        done { print; next }
        !held && /^ *- name: .Enforce HTTPS for APT.$/ {
          held = 1; name = $0; buf = ""; next
        }
        held && /^ *uses: .*apt-https-enforce-action@/ {
          indent = name; sub(/-.*/, "", indent)
          uses = $0; sub(/^ */, "", uses)
          sub(/^ *- /, "", name)
          print indent "- " uses
          printf "%s", buf
          print indent "  " name
          done = 1; next
        }
        held { buf = buf $0 "\n"; next }
        { print }
      ' "$copy" > "$copy.new" && mv "$copy.new" "$copy" ;;
    other-commit)
      sed -i -E "0,/(apt-https-enforce-action@)[0-9a-f]{40}/s//\1$NEWER/" \
        "$copy" ;;
    *)
      echo "::error::Unknown mutant $1" >&2
      exit 2 ;;
  esac
}

# mutant <label> <lane index> <mutation>: copy the lane, mutate the
# copy, and expect the check to fail on it.
mutant() {
  local label="$1" lane="${LANES[$2]}" log rc=0
  copy="$work/$(basename "$lane")"
  cp "$lane" "$copy"
  mutate "$3"
  if cmp -s "$lane" "$copy"; then
    echo "::error::Mutant '$label' left $lane unchanged"
    failed=1
    return
  fi
  # gha-workflow-linter: stderr-merge-ok -- the ::error:: is on stdout; merged so a failing case also shows yq and bash errors
  log="$(bash "$0" --check "$copy" 2>&1)" || rc=$?
  if [ "$rc" -eq 1 ] && [[ "$log" == *"::error::"* ]]; then
    echo "✅ Mutant fails: $label"
  else
    echo "::error::Mutant '$label' gave exit $rc, expected 1: $log"
    failed=1
  fi
}

# variant <label> <lane index> <mutation>: as mutant, but the change
# is one the check must accept.
variant() {
  local label="$1" lane="${LANES[$2]}" log rc=0
  copy="$work/$(basename "$lane")"
  cp "$lane" "$copy"
  mutate "$3"
  if cmp -s "$lane" "$copy"; then
    echo "::error::Variant '$label' left $lane unchanged"
    failed=1
    return
  fi
  # gha-workflow-linter: stderr-merge-ok -- merged so a failing case also shows yq and bash errors
  log="$(bash "$0" --check "$copy" 2>&1)" || rc=$?
  if [ "$rc" -eq 0 ]; then
    echo "✅ Variant passes: $label"
  else
    echo "::error::Variant '$label' gave exit $rc, expected 0: $log"
    failed=1
  fi
}

mutant 'The step taken out of the tests job' 0 drop-tests
mutant 'The step taken out of crate-verify' 1 drop-crate-verify
mutant 'The step after the build' 0 move-after
mutant 'A second step in the build job' 0 twice
mutant 'The step in a job that runs no script' 0 in-audit
mutant 'No setup_script guard' 0 no-guard
mutant 'Self-hosted runners included' 1 self-hosted
mutant 'No fallback override' 0 no-override
mutant 'One reference on a tag' 1 on-tag
mutant 'One reference at another commit' 1 other-commit
mutant 'One reference with another release comment' 1 other-version
variant 'One reference spaced differently before its comment' 1 respaced
variant 'One step with uses as its first key' 1 uses-first

exit "$failed"
