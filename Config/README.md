# Config

`google-client.json` is the Google OAuth client (type **Desktop app**) downloaded from
Google Cloud Console › Credentials. `scripts/build-app.sh` copies it into the app bundle so
**Sign in with Google** works with no setup. It is git-ignored; never commit it.

It isn't in the repository, so a fresh build has no Google sign-in until you add your own: create a
Google Cloud project, enable the Gmail, Calendar, Tasks and Drive APIs, create a **Desktop app** OAuth
client, and save its JSON here under that name. Until Google verifies the project, only the test users
you list there can sign in.
