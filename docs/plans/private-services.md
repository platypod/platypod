# Private services: plan

Status: **option A chosen**, 2026-12-30. Steps 1 and 2 are built on `dev` for local
only, with the throwaway `example` service. Everything so far, including the parts
marked *tested*, was rendered offline only, never on a cluster. Prod is untouched.

> This file is in a public repo. Never name a real private service here; use
> `example`.

Goal: run a service on platypod without its name, chart or logic appearing in a
public repo, while keeping the same login, TLS and deploy flow as the others.

## Which services are private

"Private" can mean three different things, each decided separately:

| Question | Where it is decided |
|---|---|
| Who can **use** it? | Authelia rule + LLDAP groups |
| Is its **data or config** personal? | `platypod-sops` values, or files on the NAS |
| Is its **existence, name or logic** personal? | **This plan** |

The test for the third: *could a stranger reuse it once the settings are removed?*

- **Yes: public.** Chart in `stack`, private values in `platypod-sops`. This is
  the default, and covers everything deployed today.
- **No, or its name alone says too much: private.** Follow this plan.

Finance stays public. Its repo was deliberately made public, its data is already
outside git, and its chart is tied into the observability and security modules.

## Recommendation

**Put private charts in `platypod-sops`, in a new `private/` folder.** Don't create
another repo yet.

| | A. `platypod-sops/private/` (recommended) | B. New `platypod-private` repo | C. Encrypted values in `stack` |
|---|---|---|---|
| Hides name and logic | yes | yes | no, templates stay readable |
| New repo, deploy key, submodule | none | one of each, key per cluster | none |
| Repos to promote `dev` → `main` | 2, as today | 3 | 2 |
| Secrets and charts kept apart | by folder | by repo | n/a |

Move to B if someone else needs access to the charts but not the secrets, or if
image automation needs write access (it should not be able to push to the secrets
repo). The move is cheap: copy the folder, then change the `sourceRef`s.

## Design

```
platypod-sops/                     # private
  clusters/<env>/secrets.enc.yaml  # unchanged; also holds each private service's values
  private/
    apps/
      kustomization.yaml
      example.yaml                 # HelmRelease
    charts/
      example/                     # Chart.yaml, values.yaml, templates/

stack/                             # public
  clusters/<env>/private-apps.yaml # generic Flux Kustomization, names no service
```

### Flux wiring (*tested* with `flux build --dry-run`)

`private-apps` is separate from the existing `secrets` Kustomization, so a broken
private chart cannot block secrets from being applied.

```yaml
apiVersion: kustomize.toolkit.fluxcd.io/v1
kind: Kustomization
metadata:
  name: private-apps
  namespace: flux-system
spec:
  interval: 10m0s
  path: ./private/apps
  prune: true
  targetNamespace: prd-platypod
  postBuild:
    substitute:
      env: prd
  sourceRef:
    kind: GitRepository
    name: platypod-sops
  dependsOn:
    - name: secrets
    - name: infra-crds
```

One HelmRelease per service, so one failure does not affect the others:

```yaml
apiVersion: helm.toolkit.fluxcd.io/v2
kind: HelmRelease
metadata:
  name: example
spec:
  interval: 10m0s
  releaseName: ${env}--private--example
  targetNamespace: ${env}-platypod
  dependsOn:
    - name: security
  chart:
    spec:
      chart: ./private/charts/example
      reconcileStrategy: Revision
      sourceRef:
        kind: GitRepository
        name: platypod-sops
        namespace: flux-system
  valuesFrom:
    - kind: Secret
      name: platypod-secrets
      valuesKey: platypod-secrets.yaml
```

### Values

**A private chart cannot use `stack`'s shared ConfigMaps.** Their names carry a
content hash (`platypod-substrate-2269248b79`) that only resolves inside the
Kustomization that generates them. So a private chart:

- keeps its defaults in its own `values.yaml`, with `enable: false`;
- reads domain, namespace and overrides from `platypod-secrets`, whose name is stable;
- hardcodes the few shared names it needs: the `authelia` middleware, the `https`
  entrypoint, and PVC names if any.

If one of those names changes in `stack`, private charts must be updated by hand.

### Login rule (*tested*, no `stack` change needed)

Authelia's rules are generated from a map, and an entry can carry its own host. Add
this to `secrets.enc.yaml`:

```yaml
security:
  accessGroups:
    example:
      roles: [user]
      categories: []        # no media/dev group gets in implicitly
      host: "example.{{ .Values.traefik.domain }}"
```

This renders a rule for `example_user` and `admins`, and adds `example_user` to the
groups the LLDAP seed job creates. No other module's output changes. If the rule is
missing, Authelia's default policy denies access.

The IngressRoute must reference the `authelia` middleware; without it the service is
open to the internet. Keep private services in `<env>-platypod`: Traefik is not
configured to allow middleware from another namespace.

SOPS leaves key names readable, so `example` is visible to anyone who can read
`platypod-sops`, but not in public.

### Homepage tile (built, *tested*)

Private services sit among the others, not in a group of their own.
`homepage.extraServices` maps a category to extra tiles, in Homepage's own format.
Set it in `secrets.enc.yaml`:

```yaml
homepage:
  extraServices:
    Dev Tools:
      - Example:
          icon: mdi-flask
          href: "https://example.{{ .Values.traefik.domain }}"
```

Tiles go at the end of the category. A category shows even if only extra tiles fill
it, and an unknown name creates a new one. Left unused, the output is unchanged.
**Homepage shows the same tiles to everyone who can log in**, so skip the tile if
other users should not know about the service.

### How integrated a private service is

Only the chart's location is separate. Everything a user sees is shared:

| Aspect | Integrated? |
|---|---|
| Domain, certificate, single sign-on | yes |
| Homepage category | yes, `homepage.extraServices` |
| Access through the media, download or dev groups | yes, list them in `accessGroups.<service>.categories` |
| Uptime Kuma monitor | yes, `uptimeKuma.extraMonitors` |
| Grafana folder | yes, `observability.dashboard.extraDashboards` |

### Monitoring (built, *tested* against a real Uptime Kuma 1.23.17 container)

`uptimeKuma.extraMonitors` takes the same entries as the public `monitors` list and
is added to it. Set it in `secrets.enc.yaml`:

```yaml
uptimeKuma:
  extraMonitors:
    - name: Example
      url: http://example:80
      enable: "{{ .Values.example.enable }}"
```

To retire a monitor, set `enable: "false"` for one deploy, then drop the entry.
Dropping it straight away leaves the monitor in Uptime Kuma.

The monitor also appears on the "all" status page, so anyone allowed into Uptime Kuma
sees the service's name.

A new Uptime Kuma needs its own `uptimeKuma.credentials.password` in
`secrets.enc.yaml`: it rejects the stack's default as too weak and the setup job
fails. Local has none set today.

### Images

- **Public upstream image:** nothing to do.
- **Own image that reveals something:** private repo and private GHCR package. The
  chart renders a `dockerconfigjson` Secret from a SOPS value and sets
  `imagePullSecrets` (render *tested*, pull not). No pull secret exists in the stack
  today. Use a token limited to reading packages and note its expiry: once it
  expires, a pod that needs a fresh pull will not start.

Pin versions by hand at first, as finance does.

### Dashboards (built, *tested* in a real Grafana 13.0.2 container)

The private chart ships its dashboards as a ConfigMap. `secrets.enc.yaml` says which
Grafana folder it belongs to:

```yaml
observability:
  dashboard:
    extraDashboards:
      Platform: [example-dashboards]
```

An existing folder is reused, any other name creates one. Grafana starts even if the
ConfigMap is missing, and loads the dashboard once it appears.

**A dashboard is not hidden from other Grafana users**: the stack assigns everyone
the org Admin role.

## Where a private name can still leak

| Channel | Handling |
|---|---|
| Commit messages in the public `platypod` repo | Submodule bumps often name services. Use a neutral message: `chore: bump platypod-sops` |
| TLS certificate logs | Covered: prod uses one `*.platypod.ovh` certificate |
| Public DNS | Covered by the wildcard record; never add a dedicated one |
| GHCR | Check the package is private after the first push |
| Homepage, Grafana, logs | Visible to other logged-in users with access to those tools |
| Docs, plans, skills, issues | Document the service in its own chart's `README.md` |

## Shipping

Same flow as today: `dev` deploys local, `main` deploys prod, in both repos. One
rule is new: **push or merge `platypod-sops` before `stack` when introducing
`private-apps`**, or Flux will look for a folder that does not exist yet. After
that, a private service only touches `platypod-sops`, unless it needs a new hook.

To remove a service, delete its HelmRelease and Flux uninstalls it. Remove its
access entry and tile too. Check first what happens to its data volume.

## Steps

1. **Hooks (built):** Homepage tiles, Uptime Kuma monitors and Grafana dashboards in
   `stack`; render diff empty when unused.
2. **Wiring (built, local only):** create `private/` in `platypod-sops` with a throwaway `example`
   service (a `whoami` image), then add `private-apps.yaml` for local.
3. **Check on local** (observability and Uptime Kuma are off there, so switch them on
   to check the monitor and dashboard): logged-out users are redirected to login, a user without the
   group is refused, a member gets in, and deleting the HelmRelease cleans up.
4. **Prod:** add the prod `private-apps.yaml`, promote both repos, repeat the checks.
5. **First real service:** replace `example`. Test the private image pull here if it
   needs one.
6. **Docs:** add a generic section to `stack/docs/conventions.md`, and teach the
   `platypod-service` skill and `render-diff.sh` about private charts. The script
   only renders `stack/src` today.

## Open decisions

1. ~~Option A or B?~~ **A**, decided 2026-12-30.
2. Should private services appear on the Homepage? Recommended: off by default,
   chosen per service.
3. Which service goes first? Ideally one with no database and a public image.
