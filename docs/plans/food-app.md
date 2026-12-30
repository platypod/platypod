# Miam: food app design

Status: **all 8 steps are live on prod**, 2026-12-30, at `miam.<domain>`. Code:
[platypod/miam](https://github.com/platypod/miam). Deployment:
`stack/docs/dev-tools/miam.md`.

Still open in step 1: the phone page (Settings, "Check this phone") on real phones.

Voters without an account reach the vote page on prod: Authelia leaves only its few paths open
(decided on 2026-12-30, see the README of miam).

Still open in step 2: timers, sound and the screen lock on real phones. Recipe photos come
with the photo folder, in step 3.

Goal: one place to decide what to eat, at home or outside, for several households.
Cooking and eating out have equal weight in every screen and every release.

## Decisions

| Topic | Decision |
|---|---|
| Users | Several households. A person can belong to more than one. |
| Sharing | Private to a household by default; share a chosen recipe, place or list. |
| Device | Phone first, as an installable web app; works on desktop. |
| Recipes | Built by us, not on Mealie ([why](#why-not-mealie)). |
| Stock | Low effort: approximate, corrected in one tap. |
| AI | None. Rules only, so no recipe import from photos or videos. |
| Login | Any OpenID Connect provider. Authelia on platypod. |
| Independence | Open source, and runs without the platypod stack. |
| Languages | French and English. Ingredient reading handles French first. |
| Release | Step by step, each one deployed and tested directly on prod. |
| Finance link | Later ([below](#later)). |

**Confirmed 2026-12-30:** restaurant data comes from OpenStreetMap only. Google's rules for EU
customers do not allow our use (see [Why not Google](#why-not-google)).

## Features

### Eating out
- Map and list of places: to try, visited, favourites; notes, tags, ratings.
- Visits: date, who came, dishes with photo, rating and price.
- Discover unsaved places by distance, cuisine, diet and opening hours.
- Import from Google Takeout and Mapstr; add a place from a pasted or shared link.
- Alerts: a saved place has closed for good; a place has waited too long.

### Cooking
- Import a recipe from a link; write one by hand; tags, search, portion scaling.
- Step-by-step mode: large text, timers, screen stays on.
- Nutrition per portion and seasonal produce.
- "Cook that dish": link a dish eaten outside to a recipe to try at home.

### Week, shopping and stock
- One weekly plan for recipes, leftovers and restaurants.
- Shopping list built from the plan: merged, sorted by aisle, live, usable offline.
- Stock fed by ticked shopping items and reduced by cooked recipes.
- Suggestions that use what expires soon.

### Deciding
- **Tonight?** A few options across recipes, leftovers and places, with reasons.
- Taste profiles: allergies, diets and dislikes, for members and guests.
- Group vote with vetoes, open to people without an account through a link.
- Random picker: wheel or one-on-one tournament.

## Why not Mealie

Tested on v3.33.0 with two groups, three added households and one user in each.

- Households in the same group read each other's recipes, even non-public ones.
  Different groups see nothing of each other. Only share links sit in between.
- 31 security advisories were published in October and November 2026, 6 of them
  high. About half concern access across users, households or groups.
- Only 2 of 8 common French ingredient lines matched a known food.
- It has no allergies, dislikes, expiry dates or restaurants.

We keep its best part: [recipe-scrapers](https://github.com/hhursev/recipe-scrapers)
(MIT). On its own it read 5 of 5 French recipes tested, from 4 sites.

## Restaurant data

### Why not Google

Google applies separate terms to customers billed in the European Economic Area:

- Places content other than coordinates and place IDs may not be shown
  [with any map](https://cloud.google.com/terms/maps-platform/eea/maps-service-terms).
- It may only serve [nine listed uses](https://cloud.google.com/terms/maps-platform/eea-places-api-permitted-uses).
  Showing a restaurant's rating and hours is not one of them.

This is our reading, not legal advice. Each place gets an "Open in Google Maps"
link instead, which needs no API.

### What we use

| Need | Source | Checked on 2026-12-30 |
|---|---|---|
| Places, cuisine, hours | OpenStreetMap | See coverage below |
| Address search in France | [Géoplateforme](https://data.geopf.fr/geocodage/) | Answers without a key |
| Permanent closure | [French company register](https://recherche-entreprises.api.gouv.fr) | Gives open/closed state and closing date |
| Hygiene inspections | [Alim'confiance](https://dgal.opendatasoft.com) | About 72,000 records, with company number |
| Nutrition | [Ciqual, Anses](https://www.anses.fr/fr/content/la-table-de-composition-nutritionnelle-du-ciqual) | 2020 table, 3,185 foods; Licence Ouverte, confirmed on data.gouv.fr. The 2025 table's licence is not confirmed |
| Seasons | [Impact CO2](https://impactco2.fr) | Months per product; taken from its MIT-licensed source code, with credit. The website's own terms are stricter |

OpenStreetMap coverage, restaurants only:

| Field | Central Lyon (1,416) | Limoges (217) |
|---|---|---|
| Cuisine | 68% | 55% |
| Opening hours | 69% | 32% |
| Company number (SIRET) | 76% | 59% |
| Vegetarian or vegan | 21% | 4% |

The company number links a place to the closure and hygiene sources. Without one we
propose a match by name and address, and the user confirms it.

What this means in practice:

- **No public ratings or price levels.** Discovery ranks by distance, your tastes and
  shared opinions. Prices come from your own visits.
- **Hours can be missing or stale**, especially in smaller towns. The app shows
  "hours unknown", never a guess.
- **Closures arrive late.** The register follows paperwork, and a business can change
  owner under the same sign. The alert says "may have closed".
- **France first.** Elsewhere, OpenStreetMap works but closure and hygiene do not.

### Usage rules to respect

- The public Overpass server is not meant to be an app's backend. We load places from
  an open France-wide OpenStreetMap export into our database, and refresh it weekly.
- OpenStreetMap's Nominatim search forbids autocomplete. Search runs on our own copy.
- Its map tiles forbid offline download, so the map needs a connection. The tile
  address is a setting.
- "© OpenStreetMap contributors" stays visible on every map.

## Architecture

Same shape as `mediarvester`, so there is little new to learn or operate.

| Part | Choice | Reason |
|---|---|---|
| Backend | Python, FastAPI | Same as mediarvester; recipe-scrapers is Python |
| Frontend | Vue 3, TypeScript, Vite | Same as mediarvester |
| Database | PostgreSQL only | Lets the database itself separate households |
| Jobs | Scheduler inside the app | Imports, closure checks, reminders; no extra service |
| Live updates | Server-sent events | Enough for lists and votes; simple behind a proxy |
| Photos | Folder on disk | Resized on upload, location data removed |

One container plus PostgreSQL. The repo ships a `docker compose` file for people
without platypod.

### Household separation

This is where Mealie was weakest, so it gets two independent barriers:

1. The code always works inside one active household.
2. PostgreSQL row-level security refuses other households' rows, even if the code
   forgets. The app connects with a role that cannot bypass it.

A test creates two households and tries every endpoint across them. A new endpoint
without that test fails the build.

Two households first **link** through an invitation, which shows nothing by itself.
Sharing then creates an explicit grant on one item: read-only and revocable. The other
household can copy a shared recipe into its own library. Plans, stock, shopping lists
and taste profiles can never be shared.

### Login

- **OpenID Connect** through standard discovery, with nothing specific to Authelia.
- **Local accounts** for installations without a provider: created by an admin or an
  invitation, reset by an admin, disabled when OpenID Connect is configured. The two
  kinds are never matched by email, so nobody can take over an account that way.
- Joining a household always goes through an invitation inside the app.
- A vote link gives access to that one vote, and expires.

### Main data

| Area | Holds |
|---|---|
| People | user, household, membership, taste profile (also for guests) |
| Cooking | recipe, ingredient line, step, food, unit, aisle |
| Eating out | place, household's view of a place, visit, dish |
| Week | plan entry: recipe, leftover, place or free text |
| Shopping and stock | list item, stock item with estimated expiry |
| Deciding | vote session, options, ballots, vetoes |
| Sharing | grant: which item, to which household |

Reference data (OpenStreetMap places, foods, seasons) is common to everyone and
read-only. A household's notes and ratings are kept apart from it, so a weekly
refresh never erases them.

## How the difficult parts work

### Reading French ingredients

"2 cuillères à soupe d'huile d'olive" must become 2, tablespoon, olive oil. Shopping,
stock, nutrition and allergies all depend on it.

- Rules handle quantities, fractions, units, "de / d'" and preparation words.
- Foods match our own list of about 390 foods, with synonyms. Ciqual comes in step 7.
- An unrecognised line is kept as written and flagged. A correction is remembered for
  the household.
- Target before release: 90% of lines correct on 300 lines from real recipes.
- Result on lines never seen before, a flagged line counting as wrong: 268 of the first 300
  (89%), then 94 of 102 others (92%) after fixing the mistakes found. Silently wrong lines,
  the harmful kind: 13, then 5.

### Allergies

A wrong "safe" is dangerous, so the app only ever says **contains**, **not found in the
ingredients** or **unknown**.

- A recipe with one unread ingredient is "unknown".
- Places are always "unknown" for allergies, with a reminder to ask. OpenStreetMap does
  not hold that information.

### Tonight?

1. **Remove** what cannot work: allergies and vetoes, closed places, too long, too far,
   over budget.
2. **Score** the rest: expiring stock, missing ingredients, tastes, time since last
   eaten, season, distance.
3. **Show** three to five options, always mixing home and outside when both exist,
   each with its reasons: "uses the leeks, 25 min, not eaten since November".

The weights are fixed and shown on the page. Season counts for little: one point at most two times. Desserts are left out: by
tag when there is one, else by a guess from the ingredients.

### Low-effort stock

- An amount is kept only if a person wrote it: what a recipe needs is not what people buy.
- Ticking a shopping item adds it, with a cautious shelf life for that food.
- Cooking a recipe proposes what is finished, and asks whether there are leftovers.
- Staples such as salt or oil are "have / do not have", without quantities.
- An item past its estimate asks "still there?" instead of disappearing.

### Nutrition and seasons

- An estimate: raw foods, usual weights ("1 oignon" is 100 g). Lines that cannot be weighed are
  named, and past a third of them there is no figure.
- Foods sold all year, imported, dried or tinned have no season.

### Closures

- The register is asked once a week for each establishment, by number, without saying who asks.
- Alerts say "may have closed". The place leaves the suggestions until someone answers.
- A place without a company number is matched by hand among the establishments around it.

### Offline

Shopping lists, the week and its recipes are available offline. Changes made offline
are sent when the app is open and the network is back; each has an identifier, so sending
twice is harmless. Each change touches one thing, so a tick and an edit of the same item are
both kept.

### Phone limits

Sharing a link straight to an installed web app works on Android but not on iPhone.
There, a small Shortcut opens `/share?url=...`, as `mediarvester` already does. iPhone
notifications need the app added to the home screen.

## Build order

Each step goes to prod when it is ready, and is tested there. Nothing runs on dev.

| Step | Content | Done when |
|---|---|---|
| 1 | Skeleton, login, households, invitations, sharing | Separation test passes; phone limits checked |
| 2 | Recipes, French ingredients, step-by-step | 90% target reached |
| 3 | Places, map, visits, dishes, imports, discovery | A real Takeout file imports (still to try: tested on made-up files only) |
| 4 | Week, shopping list, offline | Two phones stay in sync after a network cut (done with two simulated phones) |
| 5 | Stock, leftovers, expiry | A week of real use needs few corrections |
| 6 | Taste profiles, Tonight?, votes, random picker | Both sides appear; a guest can vote |
| 7 | Nutrition, seasons, closure alerts, cook that dish | Licences confirmed (done). Nutrition gave a figure for 84 of 91 real recipes; its accuracy was only checked by eye |
| 8 | Backups with a tested restore, security review, docs | Runs from `docker compose` alone (done: installed from the README, backed up, destroyed, restored identical on a fresh copy) |

Steps 2 and 3 are independent and can swap.

### After the 8 steps

- Closed days typed by people replace any guess about public holidays. They are the one thing
  that every household sees: they hang on the public place, and do not say who wrote them.
- Preferences per person: theme, colour, text size, opening page.
- Labels are neutral ("Idées de repas"), not chatty.

## Platypod integration

- New public repo `platypod/miam`, added here as a submodule; ARM and Intel images on
  GHCR, like `mediarvester`.
- Service in the `stack` repo's `dev-tools` chart, enabled on prod only, with its own
  PostgreSQL like Outline and an Authelia client.
- Secrets in `platypod-sops`. Nightly database dump, plus the photo folder once there
  are photos.

## Later

- **Food budget.** The app would read monthly totals from a small generic interface, and
  `finance-pipelines` would be one provider. The app never sees bank transactions.
  It can already show what recipes and visits cost from its own data.
- Meal vouchers, AI import, barcode scanning, supermarket baskets.
