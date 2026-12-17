#!/usr/bin/env bash
set -euo pipefail

chart=$(cd "${1:-$(dirname "$0")/..}" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

render() {
  helm template schema-check "$chart" "$@"
}

reject() {
  local key=$1
  shift
  local output
  if output=$(render "$@" 2>&1); then
    echo "Expected Helm to reject $key" >&2
    exit 1
  fi
  grep -F "values don't meet the specifications" <<<"$output" >/dev/null || {
    printf '%s\n' "$output" >&2
    exit 1
  }
  # Helm 3.20 reports JSON Pointer paths instead of dotted field names.
  grep -F -e "- $key:" -e "- at '/${key//./\/}':" <<<"$output" >/dev/null || {
    printf '%s\n' "$output" >&2
    exit 1
  }
}

reject inference.framework --set inference.framework=vlllm
reject inference.accelerator --set inference.accelerator=unknown
reject modelParameters --set inference.framework=diffusers
reject modelParameters.pipeline --set inference.framework=diffusers,modelParameters.pipeline=unknown
reject inference.modelServer.deployment.replicas --set inference.framework=vllm,inference.modelServer.deployment.replicas=-1
reject service.port --set service.port=65536

render >/dev/null
render --set inference.framework=vllm,inference.modelServer.deployment.replicas=0,modelParameters.customLaunchFlag=true \
  | grep -F -e '--custom-launch-flag' >/dev/null

find "$chart" -type f -name 'values-*.yaml' -print | while IFS= read -r preset; do
  render -f "$preset" >/dev/null || { echo "Preset failed: $preset" >&2; exit 1; }
done

helm package "$chart" --destination "$work" >/dev/null
tar -xzf "$work"/inference-charts-*.tgz -C "$work"
packaged="$work/inference-charts"
[[ -f "$packaged/values.schema.json" ]]
jq -er '.schemaVersion as $version | select($version == 1) | .preferredStarters | select(length > 0)[]' "$packaged/workload-catalog.json" \
  | while IFS= read -r starter; do
    helm template schema-check "$packaged" -f "$packaged/$starter" >/dev/null
  done

echo 'Chart schema, presets, and packaged starter catalog passed.'
