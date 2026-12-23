# news

The news of Schnackenburg as a small static site: a list, a page for each item, and the feeds `atom.xml` and `rss.xml`. A client of the database `entries.sqlite`, which the CI of the data repository makes and keeps on the branch `artifacts` (editor: `core/src/sqlite-rows.ts`): the site decides itself which entries it shows (the published news: the type `content`, the kind `news`, a `published_at` that has come). A database without news gives a site without news.

```sh
bundle install
bin/serve [ref]  # ref: a branch, tag, commit or pull request (pr/12) of the data repo instead of its checkout; makes tmp/entries.sqlite from the local data, builds into _site/, serves http://localhost:4003/, rebuilds on changes; pulls the data repository every 30 s (`PULL_INTERVAL`, 0 = off)
bin/build        # build only (needs tmp/entries.sqlite or DATABASE_FILE)
bin/data [ref]   # makes tmp/entries.sqlite from the local data (or ref)
ruby test/news_test.rb
```

Settings (environment variables):

| Variable       | Default                          | Purpose |
|----------------|----------------------------------|---------|
| `DATABASE_FILE` | `tmp/entries.sqlite`            | `entries.sqlite` of the data repository |
| `OUT_DIR`      | `_site`                          | where the site is written |
| `BASE_URL`     | `https://news.schnackenburg.de`  | canonical URLs, the feeds |
| `ENVIRONMENT`  | `local`                          | `production`, `staging`, `dev` or `test`: the colour of the icon in the tab; the build workflow sets it (the preview of a submission is `dev`) |
| `SITE_NAME`    | `Schnackenburg Neuigkeiten`  | title of the site and the feeds |
| `CONTENTS_DIR` | `../database/dev`                | data for `bin/data` and `bin/serve` |
| `CONTENTS_REF` | – | the same as the argument `ref` |
| `EDITOR_DIR`   | `../editor`                      | the editor repo for `bin/data` (needs its `npm install`) |
| `ID_BASE_URL`  | `https://id.schnackenburg.de`    | the sign-in service the form `/vorschlagen/` asks who is there |
| `API_URL`      | `http://localhost:8789`          | `bin/serve`: the api Worker that `/api` is passed on to (`npm run local:api` in editor) |
| `PORT`         | `4003`                           | local server port |

An item with a moment of publication (`published_at`) still to come is not on the site until a build after that moment.

Anybody who is signed in may suggest a piece of news at `/vorschlagen/` (title and text): `functions/api` passes it to the Worker of the editor, which makes a submission (a Fassung) of it for the editors, with the person as author; `/ok/` thanks. Settings for local work can be in a file `.env`.

Layout: `lib/news.rb` (loading, addresses, build), `templates/` (ERB: `layout`, `index`, `item`, `atom`, `rss`), `assets/style.css`.
