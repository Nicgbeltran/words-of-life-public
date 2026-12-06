# Background NFC release requirement

`PrayerUniversalLink` and `StudyWindow` accept only generic Open/Add/Update HTTPS
links from the host in the signed app's `PrayerUniversalLinkHost` Info.plist key.
Cold-start browsing-web activities queue until the window's model exists.
No names, request IDs, selected words, or save parameters are accepted in these links.

**Not activated:** no controlled web domain was supplied to lane WX, and its
PREAMBLE prohibits network access, signing, installing, launching, or hardware
verification. The Shortcuts NFC automation is available as a separate local route;
it does not establish background-tag universal-link support.

The orchestrator must choose a controlled HTTPS host, then add both of these to
the iOS `WordsOfLife` target in `native/project.yml` and regenerate:

```yaml
info:
  properties:
    PrayerUniversalLinkHost: <controlled-host>
entitlements:
  properties:
    com.apple.developer.associated-domains: [applinks:<controlled-host>]
```

Serve this generic association file without redirects at
`https://<controlled-host>/.well-known/apple-app-site-association`. Replace only
the host configuration above; the app ID below is the existing team and bundle ID.
This file contains no private data and requires no request-sharing service.

```json
{
  "applinks": {
    "details": [{
      "appIDs": ["<your team ID>.com.example.WordsOfLife"],
      "components": [
        {"/": "/prayer/open"},
        {"/": "/prayer/add"},
        {"/": "/prayer/update"}
      ]
    }]
  }
}
```

Provision/sign the Associated Domains capability. On a supported physical
iPhone, write each HTTPS link into a tag's NDEF URL record; check app closed and
app active, tapping the system notification. Verify Open routes to Prayer and
Add/Update preserve any active unsaved capture, with no PrayerEvent or request
written until an explicit Save. Record the installed version/build, domain,
device, and results in `docs/verification.md`. A parser test or simulator build
does not establish the OS association or background NFC activation.
