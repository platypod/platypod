#!/usr/bin/env bash
# Render the stack's charts offline and diff the working tree against a git ref.
# Read-only: no cluster access, no secrets decrypted, nothing written to the repo.
#
# Usage: render-diff.sh [-e local|prd] [-r <git-ref>] [-s key=value]... [module...]
#   -e      environment name used for namespace/release (default: prd)
#   -r      baseline ref in the stack repo (default: HEAD)
#   -s      extra helm --set, on both sides; use it to switch on a service that
#           is only enabled in platypod-sops. Dummy values only, never secrets.
#   module  default: every chart in src/
#
# Renders apps/base/values only. NOT included: platypod-sops overrides (per-env
# enable flags, domain, externalIP) and apps/local-overlay image pins.
# Checks flag only problems the baseline did not already have.
# Renders are kept in a temp folder (path printed) for inspection.
# Exit: 0 rendered (with or without a diff), 1 a check failed, 2 usage.
set -euo pipefail

usage() { sed -n '2,16p' "$0"; exit 2; }

env=prd
ref=HEAD
extra=()
while getopts "e:r:s:h" o; do
  case $o in
    e) env=$OPTARG ;;
    r) ref=$OPTARG ;;
    s) extra+=(--set "$OPTARG") ;;
    *) usage ;;
  esac
done
shift $((OPTIND - 1))
case $env in local | prd) ;; *) usage ;; esac

stack=$(cd "$(dirname "$0")/../../../../stack" && pwd)
git -C "$stack" rev-parse --verify -q "$ref^{commit}" >/dev/null ||
  { echo "unknown ref: $ref" >&2; exit 2; }

modules=("$@")
if [ $# -eq 0 ]; then
  for d in "$stack"/src/*/; do modules+=("$(basename "$d")"); done
fi
for m in "${modules[@]}"; do
  [ -d "$stack/src/$m" ] || { echo "no such module: $m" >&2; exit 2; }
done

work=$(mktemp -d)
mkdir -p "$work/tree" "$work/old" "$work/new"
git -C "$stack" archive "$ref" src apps/base | tar -x -C "$work/tree"

render() { # <tree> <module>
  local args=() t
  # Same order as every HelmRelease's valuesFrom.
  for t in substrate registry core dev-tools files finance games media observability security; do
    [ -f "$1/apps/base/values/$t.yaml" ] && args+=(-f "$1/apps/base/values/$t.yaml")
  done
  # Dummy values: the security chart refuses to render its placeholders.
  helm template "$env--platypod--$2" "$1/src/$2" -n "$env-platypod" "${args[@]}" \
    --set "project.env=$env,k8s.namespace=$env-platypod" \
    --set "lldap.jwtSecret=render-only,lldap.adminPassword=render-only" \
    --set "authelia.oidc.hmac_secret=render-only" ${extra[@]+"${extra[@]}"} |
    sed -E 's/-----BEGIN .*-----END [A-Z ]+-----/<generated at render>/'
}

# Lines matching a pattern in the new render that the baseline did not have.
added() { # <pattern> <module>
  local old="$work/old/$2.yaml"
  [ -f "$old" ] || old=/dev/null
  grep -E "$1" "$work/new/$2.yaml" | grep -vxFf <(grep -E "$1" "$old") || true
}

rc=0
fail() { echo "FAIL $*" >&2; rc=1; }

for m in "${modules[@]}"; do
  if ! render "$stack" "$m" >"$work/new/$m.yaml"; then
    fail "$m does not render"
    continue
  fi
  if [ -d "$work/tree/src/$m" ]; then
    render "$work/tree" "$m" >"$work/old/$m.yaml" || echo "WARN $m does not render at $ref" >&2
  fi
  hits=$(added '\{\{-? *\.Values' "$m")
  [ -z "$hits" ] || fail "$m: unrendered template, a value is missing tpl: ${hits:0:300}"
  hits=$(added '^ *(- )?image: *"?[^ "]+:latest' "$m")
  [ -z "$hits" ] || fail "$m: unpinned image: $hits"
done

# Flux's postBuild.substitute scans all of apps/base, comments included.
if grep -rnE '(^|[^$])\$\{' "$stack/apps/base/values"; then
  fail 'unescaped ${...} above breaks the apps Kustomization on every cluster; write $${...}'
fi
for k in base local-overlay; do
  kubectl kustomize "$stack/apps/$k" >/dev/null || fail "apps/$k does not build"
done

echo "--- rendered diff, $ref -> working tree ($env)"
(cd "$work" && diff -ruN old new) || [ $? -eq 1 ]
echo "--- end of diff (renders in $work)"
exit $rc
