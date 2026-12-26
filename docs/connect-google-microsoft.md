# Connecting DocMe with Google and Microsoft

For whoever runs DocMe. Until this is done, doctors see "not available yet" for these
three connections. Everything else works without it, also calendar links (iCal).

You need the final address of the doctors' web app first, because Google and Microsoft
send doctors back to exactly that address. It is the server's `PROVIDER_APP_URL`, such as
`https://doctors.example.com/`, with the `/` at the end. `http://localhost:8080/` works
for trying it on your own computer.

The client IDs and secrets go into the server's environment, never into the repository.
The names are in `backend/.env.example`. Restart the server and the calendar sync after.

## Google Calendar

1. Make a project at [Google Cloud](https://console.cloud.google.com/) and enable the
   **Google Calendar API** under
   [APIs & Services > Library](https://console.cloud.google.com/apis/library).
2. Fill in the [consent screen](https://console.cloud.google.com/apis/credentials/consent):
   name, logo, support email, privacy policy. Add the scopes `openid`, `email`,
   `.../auth/calendar.events` and `.../auth/calendar.calendarlist.readonly`.
3. Under [Credentials](https://console.cloud.google.com/apis/credentials) create an OAuth
   client ID of the type **Web application**, with `PROVIDER_APP_URL` as redirect URI.
4. Set `GOOGLE_CLIENT_ID` and `GOOGLE_CLIENT_SECRET`.
5. The calendar scopes are sensitive, so Google has to
   [verify the app](https://developers.google.com/identity/protocols/oauth2/production-readiness/sensitive-scope-verification).
   Until then doctors see a warning, and at most 100 can connect. While the app is in
   "Testing", only the test users you list can connect, and only for 7 days at a time.

## Google Business Profile

It uses the same project and the same client, but Google has to give access first.

1. DocMe itself needs a Google Business Profile that is verified, at least 60 days old and
   has a website. See the [prerequisites](https://developers.google.com/my-business/content/prereqs).
2. Send the [access form](https://support.google.com/business/contact/api_default),
   "Application for Basic API Access", from an email that owns or manages that profile.
   Say plainly what DocMe does, and ask for a written answer:

   > Doctors sign in with their own Google account and choose their clinic. DocMe reads
   > its details, photos and newest 50 reviews, refreshes them daily, deletes them within
   > 30 days or on disconnect, and changes nothing at Google. We ask for written
   > confirmation that we may (a) show reviews with the author's name, and Google's rating
   > marked as Google's, to patients in our app, (b) list a doctor once Google shows more
   > than 5 reviews, and (c) keep the address and phone the doctor chose to copy.

3. Once approved, enable **Google My Business API**, **My Business Account Management
   API** and **My Business Business Information API**, and add the scope
   `https://www.googleapis.com/auth/business.manage` to the consent screen.
4. If Google agreed to (a), set `GOOGLE_REVIEWS_PUBLIC=1`. Until then only the doctor sees
   their Google reviews. Why this is asked: the
   [API policies](https://developers.google.com/my-business/content/policies) limit what
   the data may be used for, and the
   [terms](https://developers.google.com/terms) forbid showing content publicly without
   the permission of its owner, who is the reviewer.

## Microsoft (Outlook, Microsoft 365)

1. In the [Entra admin center](https://entra.microsoft.com/) go to App registrations > New
   registration. Choose accounts in any organization **and** personal Microsoft accounts,
   and add `PROVIDER_APP_URL` as redirect URI of the type **Web**.
2. Under API permissions add the delegated Microsoft Graph permissions `openid`, `email`,
   `offline_access` and `Calendars.ReadWrite`.
3. Under Certificates & secrets make a client secret. It expires: note the date.
4. Set `MICROSOFT_CLIENT_ID` (the Application ID) and `MICROSOFT_CLIENT_SECRET`.

Some organizations only allow apps from a verified publisher, or approved by their
administrator.

## Try it

None of this has run against the real services yet; the tests use fakes. With a test
account check: connect, choose a calendar, an appointment there blocks its time in the
patient app, a confirmed visit appears there, moves and disappears with the visit, and
disconnecting removes what DocMe wrote.
