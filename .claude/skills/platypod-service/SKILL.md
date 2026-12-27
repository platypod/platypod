---
name: platypod-service
description: Add, change, enable, disable or remove a service in the platypod Kubernetes stack, then verify and ship it through Flux. Use for any edit under stack/src or stack/apps, a new app to host, an image bump, a values, ingress or access-group change, or promoting dev to prod. Not for cluster provisioning (infra/) or live incidents.
---

# platypod service change

Work in `stack/` on `dev`. A change is done when the rendered diff shows what you
meant and nothing else, not when the YAML looks right.

Deploying is `git push`: **`dev` deploys local, `main` deploys prod**, in about a
minute. So commit, push or promote only when the user asked for that step.

The docs own the detail. Read the one that applies; if it disagrees with the
code, trust the code and tell the user.

| Topic | Doc |
|---|---|
| Chart patterns, pitfalls, setup Jobs | `stack/docs/conventions.md` |
| Forward-auth, OIDC clients, groups | `stack/docs/authentication.md` |
| Branches, promotion, rollback | `stack/docs/branching.md` |
| Flux surprises already paid for | `stack/docs/flux-migration.md`, "Gotchas" |
| Existing service quirks | `stack/docs/<module>/<service>.md` |

## 1. Start clean

Check `git -C stack status -sb` and `git -C platypod-sops status -sb`. Both should
be on `dev`; image automation also pushes there, so pull first. Leave any
uncommitted work you did not make alone, and stage by explicit path.

## 2. Make the change

**Existing service:** edit its values in `stack/apps/base/values/<module>.yaml`,
or its templates in `stack/src/<module>/templates/<service>/`. An image line with
an `$imagepolicy` comment is bumped by automation: keep the comment, and expect a
hand-edited tag to be overwritten.

**New service:** copy the closest existing one. `dev-tools/it-tools` is the
minimal stateless case. Then cover every place a service is registered; missing
one fails quietly:

| Where | What | If forgotten |
|---|---|---|
| `src/<module>/templates/<service>/` | Deployment, Service, IngressRoute, all inside `{{- if .Values.<key>.enable }}` | |
| `apps/base/values/<module>.yaml` | pinned image, ports, resources | |
| `apps/base/values/registry.yaml` | `enable`, `label`, `host` | `enable` reads as false: nothing renders, no error |
| `apps/base/values/security.yaml` | `security.accessGroups.<key>`, or a bypass or `one_factor` entry in `authelia.rules` | Authelia's default policy is deny |
| `src/core/templates/homepage/homepage--config-map.yaml` | tile, plus the section's `if or` line | no tile |
| `apps/base/values/observability.yaml` | `uptimeKuma.monitors` entry with `enable` | no monitoring |
| `docs/services.md`, `docs/<module>/<service>.md` | catalog row, quirks page | |

Bypass makes the app reachable without Authelia, so confirm it with the user
unless they asked for it. New or unproven services default to `enable: false`
and are switched on per environment.

**Removing:** `enable: false` is the reversible step. Deleting the templates makes
Flux delete the live objects, so say which ones, and whether a PVC is among them.

## 3. Rules that bite

- `{{ tpl .Values.x.host . }}` for any value that contains a template.
- Never set pod-level `fsGroup` on a pod mounting the NFS PVCs: it chowns the
  18 TB share and wedges the node. Use `runAsUser`/`runAsGroup` and an init
  container that chowns only the service's own subPath, skipping it when the
  owner is already right.
- SQLite goes on `storage.defaultVolumes.config`, never NFS.
- A mounted ConfigMap needs a `checksum/config` pod annotation.
- IngressRoute TLS: copy the existing `if selfSigned or wildcard` block; never `tls: {}`.
- No `${...}` anywhere in `apps/base/`, comments included. Write `$${...}`.
- Helm evaluates `{{ }}` inside YAML comments.
- Prod namespaces are PodSecurity `baseline`: no hostNetwork, hostPorts or privileged pods.
- A setup Job that waits on another app must check that app's `enable` first.
- Memory-hungry pods use the module's `baremetalAffinity` / `baremetalPin` helpers.

**Secrets:** `stack` is a public repo. Real credentials and per-environment
overrides go in `platypod-sops/clusters/<env>/secrets.enc.yaml`. Its key names are
readable without decrypting. Set non-secret values in place, for example:

```bash
sops set platypod-sops/clusters/local/secrets.enc.yaml '["itTools"]["enable"]' true
```

Do not print decrypted content. For a password or token, give the user the
command to run rather than handling the value.

## 4. Verify

```bash
.claude/skills/platypod-service/scripts/render-diff.sh            # all modules vs HEAD
.claude/skills/platypod-service/scripts/render-diff.sh core media # some modules
```

Run it from the platypod root, on **all** modules at least once: values are
shared, so a change in one can alter another. It is offline and read-only. Read the whole diff and account
for each hunk; an object that disappears is the failure pod health never shows.

Expected noise: Authelia's `checksum/config` changes on every render, because its
signing key is generated at render time.

It renders base values only. Overrides in `platypod-sops` and local image pins are
not included. **A service enabled only in sops (finance, for one) shows an empty
diff**, which is not a pass. Switch it on for the render, and give a dummy value to each
placeholder the chart then refuses:

```bash
.claude/skills/platypod-service/scripts/render-diff.sh -s <key>.enable=true -s <key>.<field>=x <module>
```

## 5. Ship, only as far as asked

**Local:** commit on `dev`, push, then check:

```bash
flux reconcile helmrelease <module> -n local-platypod --with-source
flux get helmreleases -n local-platypod
```

The local cluster is often off. Then report the change as rendered but not run.

**Prod:** show the user what will go out and get a yes for this promotion:

```bash
git -C stack fetch origin
git -C stack log --oneline origin/main..origin/dev
.claude/skills/platypod-service/scripts/render-diff.sh -r origin/main
```

`dev` may carry image bumps nobody mentioned; list them. Mention that a promotion
restarts Authelia, and do not promote docs-only commits. If `platypod-sops` changed
too, it has the same `dev`/`main` split: promote it first when the charts need its values.

Follow `stack/docs/branching.md` to merge. If `--ff-only` refuses, `main` has a
commit `dev` lacks: merge `main` into `dev`, and never force. Then check
`flux get helmreleases -n prd-platypod` and the pod itself.

**Parent repo:** `stack` and `platypod-sops` are submodules. Offer to bump the
pointer with a `chore: bump stack (<what changed>)` commit.

## Report

State what changed, what the rendered diff showed, how far it shipped (rendered,
local or prod), and anything not verified.
