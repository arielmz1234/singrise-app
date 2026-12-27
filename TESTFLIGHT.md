# Sending Singrise to friends

You do steps 1 and 2 once. After that, each new version is only step 3.

## 1. Register the app

On [App Store Connect](https://appstoreconnect.apple.com/apps) press **+**, then **New App**.
Platform iOS, name `Singrise` (if it's taken, any name works), SKU `singrise`, bundle ID `com.singrise.app`.
If that bundle ID isn't in the list, first add it under
[Identifiers](https://developer.apple.com/account/resources/identifiers/add/bundleId) (App IDs, App, Explicit).

## 2. Give GitHub your Apple details

GitHub never shows saved values again, so they have to be entered once for this project:
[add a secret](https://github.com/arielmz1234/singrise-app/settings/secrets/actions/new).

| Name | Value |
|---|---|
| `APPLE_TEAM_ID` | your Team ID, under [Membership details](https://developer.apple.com/account#MembershipDetailsCard) |
| `ASC_ISSUER_ID` | the Issuer ID, above the list under [Users and Access, Integrations](https://appstoreconnect.apple.com/access/integrations/api) |
| `ASC_KEY_ID` | the Key ID, in the same list |
| `ASC_KEY_P8` | the whole text of the `.p8` file Apple gave you, opened in Notepad |

If you can't find the `.p8` file, make a new key in that same list with **Admin** access, and use its Key ID.
Don't paste any of these in a chat.

`CI_SIGNING_P12` and `CI_SIGNING_PASSWORD` are optional: a saved signing certificate and its password.
`SONG_KEY` unlocks the added songs. `tools/lock-songs.sh` makes it.

## 3. Upload

On GitHub: Actions, **Send to TestFlight**, **Run workflow**. Or ask Claude to do it.

## 4. Invite friends

App Store Connect, the app, TestFlight. Add yourself under Internal Testing to try it first.
For friends press **+** next to External Testing, add the build, and turn on the public link.
They need an iPhone with iOS 26.1 or newer and the TestFlight app.
