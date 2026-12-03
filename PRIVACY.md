# Privacy policy — Zaptiva

_Last updated: December 4, 2026_

Zaptiva is a video player for iPhone, iPad, Mac and Apple TV. It doesn't provide any channels or content: it plays the
subscription you get from your own provider. It has no account, no ads, no analytics and no tracking, and its
developer doesn't collect, receive or sell any data about you.

## What stays on your devices

- **Your providers** (name, server address, username, MAC address) are saved on your device and synced to your other
  devices through your iCloud account (iCloud Key-Value Store). **Passwords and your TMDB key** are kept in your iCloud
  Keychain, encrypted end to end.
- **Your settings, favorites, home lists and watch progress** are saved on your device and synced through iCloud.
- **Caches** (lists, programme guide, artwork, TMDB / TVmaze / iTunes answers) stay on the device and can be emptied in
  Settings.

The developer has no access to your iCloud data. Deleting the app removes what it saved on the device; iCloud data can
be removed in your Apple Account's iCloud settings.

## What the app sends over the network

The app only talks to the services needed for what you ask it to do:

- **Your IPTV provider**, at the address you entered, with your credentials, to list and play its channels, films and
  series.
- **TMDB, TVmaze and the iTunes Search API**, with the title of a film, series or programme, to show artwork,
  summaries, episode titles, trailers and cast. TMDB is only used with your own key.
- **YouTube or Vimeo**, when you open a trailer.
- **The public programme guide** chosen in Settings (xmltvfr.fr by default), to fill in what's on now.
- **The encrypted DNS resolver** chosen in Settings, if any (Cloudflare, Quad9, Google or your own).
- **Apple's sample video stream**, in the demo.

These services receive your IP address like any website you visit, under their own privacy policies.

## Children

The app isn't directed at children and collects no data from anyone.

## Contact

Questions: open an issue on [github.com/juju35/iptv-apple](https://github.com/juju35/iptv-apple/issues).
