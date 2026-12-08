# Maintainer guide

How Quire is built, signed, released and configured. Builds run on GitHub Actions; no local Mac is required.

## Repository settings
**Settings → Secrets and variables → Actions**

| Kind | Name | Purpose |
|---|---|---|
| Secret | `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` | App Store Connect API key (Admin access): signing, upload and TestFlight crash reports |
| Secret | `PRO_OWNERS` | iCloud user IDs (comma-separated) that always have Pro. Shown in the app under iCloud & Groups → Sync Details |
| Secret | `CLOUDKIT_MANAGEMENT_TOKEN` | CloudKit management token, used only by the CloudKit Schema workflow |
| Variable | `APP_BUNDLE_ID`, `APPLE_TEAM_ID` | App identity |
| Variable | `APP_DISPLAY_NAME`, `CLOUDKIT_CONTAINER`, `ICLOUD_SYNC` | Optional overrides (defaults: `Quire`, `iCloud.<bundle id>`, `on`) |

## Workflows
| Workflow | Trigger | What it does |
|---|---|---|
| **CI** | Push, pull request | Builds the Swift Playgrounds package and the Xcode project, runs the unit tests |
| **TestFlight** | Manual; monthly (skipped if a build is under 60 days old) | Checks the build includes everything already on TestFlight, then archives, signs (with iCloud and push entitlements, verified before upload) and uploads to App Store Connect |
| **CloudKit Schema** | Manual | Validates and imports `CloudKit/schema.ckdb` into the Development environment |
| **Screenshots** | Manual | Captures App Store screenshots on iPhone and iPad simulators, optionally with public-domain scores |
| **TestFlight Crashes** | Manual | Prints the technical part of recent TestFlight crash reports (no tester details) |

### TestFlight safety check
TestFlight installs the build with the highest number, so a build made from older code would quietly take features away from testers. Before every TestFlight build, a quick check compares it with the last successful upload:
- If the last upload contains changes this build lacks, the run **stops** and lists the missing commits. Merge that work in first, or tick **Allow a build that lacks changes already on TestFlight** if that really is intended.
- The **monthly** run (which only stops builds expiring after 90 days) is **skipped** when the last upload is under 60 days old.

Build from the main branch once work is merged; build from a pull request's branch only to test it before merging.

### TestFlight options
- **Give every tester Pro:** off by default. When off, only `PRO_OWNERS` have Pro, and purchases are blocked in TestFlight builds.
- **Build to submit to the App Store:** allows sandbox purchases so App Review can test the in-app purchase. Do not distribute these builds to testers.

Build numbers are the workflow run number plus 100.

## iCloud (CloudKit)
- Container `iCloud.<bundle id>`, with the iCloud (CloudKit) and Push Notifications capabilities enabled on the App ID.
- Record types are defined in `CloudKit/schema.ckdb`. After changing it, run **CloudKit Schema**, then **Deploy Schema Changes** to Production in the CloudKit Console before releasing a build that uses them. Production schema changes are additive only.
- Design: the on-device SwiftData store is the source of truth. `CKSyncEngine` mirrors it to a private `Library` zone, and each shared group is a separate zone shared with a zone-wide `CKShare` (anyone with the link, read-only). The owner's annotations on group music are stored in the group zone; members' annotations stay in their private zone.

## Reference catalogue
`MusicLibrary.swiftpm/Sources/Resources/ReferenceCatalog.tsv` lists composers and well-known works, used to help and check Apple Intelligence labelling. It comes from Wikidata (CC0) and is rebuilt with `python3 scripts/build_reference_catalog.py` (about 15 minutes; keep it under 5 MB with `--max-bytes`). Commit the regenerated file.

## Release process
1. Merge changes to the default branch (CI must pass).
2. Run **TestFlight** and test the build internally and with external testers.
3. Raise `MARKETING_VERSION` in `Config/App.xcconfig` and `displayVersion` in `MusicLibrary.swiftpm/Package.swift` for each App Store version.
4. Run **TestFlight** with **Build to submit to the App Store** ticked, select that build on the version page in App Store Connect, attach any new in-app purchases, and submit for review.
5. If the CloudKit schema changed, deploy it to Production before releasing.

App Store metadata (description, keywords, review notes, privacy answers) is kept in [app-store-listing.md](app-store-listing.md).

## In-app purchase
Non-consumable `pro_unlock`, Family Sharing on. Pro includes Apple Intelligence labelling, labelling with an AI assistant (export, then import the reply), hosting shared groups and Find Duplicates.

### Giving Pro away (offer codes)
Offer codes give `pro_unlock` free to people you choose. They work once the purchase is approved and the app is live on the App Store (not in TestFlight).
1. App Store Connect → **Apps** → Quire → **In-App Purchases** → **Pro Unlock** → **Offer Codes** → **Create Offer Code**. Name it, set the price to **free**, and choose who can redeem (new, existing or all customers).
2. Choose the codes:
   - **One-time-use codes:** a batch of unique codes (up to 25,000 per quarter), downloaded as a file. Give each person one code.
   - **Custom code:** one memorable code (e.g. `STPETERSCHOIR`) with a redemption limit, for a group.
3. People redeem in the app (Pro screen → **Redeem Code**), through a link (`https://apps.apple.com/redeem?ctx=offercodes&id=APP_ID&code=CODE`), or in the App Store app (account → Redeem Gift Card or Code).

Codes can have an expiry date and can be deactivated in App Store Connect. Owners listed in the `PRO_OWNERS` secret always have Pro without a code; TestFlight builds can give every tester Pro with the **Give every tester Pro** option.

## Website

The website is the static site in `website/`, hosted on Cloudflare Pages. There is no build step.

- **First set-up:** Cloudflare dashboard → Workers & Pages → Create → Import a repository → this repository. Leave the build command empty and the deploy command as `npx wrangler deploy`; `wrangler.jsonc` at the top of the repository tells it to publish `website/` to the Worker called `quire`. Then the Worker → Settings → Domains & Routes → add the domain.
- **Changes:** push to the production branch and Cloudflare publishes within a minute. Other branches get preview links.
- **Privacy and support pages** are made from `docs/privacy-policy.md` and `docs/group-guide.md`. After changing either, run `python3 scripts/build_website_docs.py` and commit the result.
- **App Store link:** `https://apps.apple.com/app/quire-sheet-music-scores/id6835655070` (Apple ID 6835655070). It has no country code, so Apple sends each visitor to their own country's store. The same ID is in the `apple-itunes-app` tag, which shows Safari's "Open in app" banner on iPhone and iPad.
- **Screenshots** on the site come from the Screenshots workflow (dark appearance), saved in `Screenshots/app-store/`. Resize to 620/1240 px wide (iPad) and 300/600 px (iPhone) as WebP in `website/img/`.
- `website/_headers` sets security headers and caching. The site loads nothing from other domains (fonts are in `website/fonts/`).

## Troubleshooting
| Symptom | Cause |
|---|---|
| "Not set up yet. Missing: …" | A secret or variable above is missing or misspelt |
| "No profiles" / "No signing certificate" | API key lacks Admin access, or `APP_BUNDLE_ID` doesn't match the App ID |
| "The signed app has no iCloud entitlement" | iCloud capability or container not enabled on the App ID |
| Jobs stay queued, then cancel after 15 minutes | No macOS runner available; re-run the workflow |
| Sync doesn't start on a new install | Check iCloud & Groups → Sync Details → Sync Log |
