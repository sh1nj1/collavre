# Google Authentication Setup

This application supports signing in with Google using OpenID Connect.

## Configure Google credentials

1. Visit [Google Cloud Console](https://console.cloud.google.com/apis/credentials).
2. Create an OAuth client ID for a **Web application**.
3. Add the authorized redirect URI:
   `https://YOUR_DOMAIN/auth/google_oauth2/callback`
4. Note the **Client ID** and **Client Secret**.

Set them in the admin integration settings, or as the `GOOGLE_CLIENT_ID` and
`GOOGLE_CLIENT_SECRET` environment variables. They can also live in
`config/credentials.yml.enc`:

```yaml
google:
  client_id: YOUR_CLIENT_ID
  client_secret: YOUR_CLIENT_SECRET
```

Run `bin/rails credentials:edit` to add them.

## Usage

On the sign in or sign up pages click **Sign in with Google**. If an account
with the returned email does not exist, a new user is created automatically with
the email and name from Google.

## Scopes

`config/initializers/omniauth.rb` requests:

- `https://www.googleapis.com/auth/userinfo.email`
- `https://www.googleapis.com/auth/calendar.app.created` — lets the app create and
  manage its own calendar. Unlike the broader `auth/calendar` scope, it needs no
  Google verification for production.
