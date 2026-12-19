# news

The news of Schnackenburg as a small static site: a list, a page for each item, and the feeds `atom.xml` and `rss.xml`. A client of `news.json`, which the CI of the data repository makes from its published news (editor: `core/src/news-feed.ts`) and keeps on the branch `artifacts`.

```sh
bundle install
bin/serve [ref]  # ref: a branch, tag, commit or pull request (pr/12) of the data repo instead of its checkout; makes tmp/news.json from the local data, builds into _site/, serves http://localhost:4003/, rebuilds on changes; pulls the data repository every 30 s (`PULL_INTERVAL`, 0 = off)
bin/build        # build only (needs tmp/news.json or NEWS_FILE)
bin/data [ref]   # makes tmp/news.json from the local data (or ref)
ruby test/news_test.rb
```

Settings (environment variables):

| Variable       | Default                          | Purpose |
|----------------|----------------------------------|---------|
| `NEWS_FILE`    | `tmp/news.json`                  | `news.json` of the data repository |
| `OUT_DIR`      | `_site`                          | where the site is written |
| `BASE_URL`     | `https://news.schnackenburg.de`  | canonical URLs, the feeds |
| `SITE_NAME`    | `Schnackenburg Neuigkeiten`  | title of the site and the feeds |
| `CONTENTS_DIR` | `../database/dev`                | data for `bin/data` and `bin/serve` |
| `CONTENTS_REF` | – | the same as the argument `ref` |
| `EDITOR_DIR`   | `../editor`                      | the editor repo for `bin/data` (needs its `npm install`) |
| `ID_BASE_URL`  | `https://id.schnackenburg.de`    | the sign-in service the form `/vorschlagen/` asks who is there |
| `API_URL`      | `http://localhost:8788`          | `bin/serve`: the Worker of the editor that `/api` is passed on to (`npm run local:worker` in editor/worker) |
| `PORT`         | `4003`                           | local server port |

An item with a moment of publication (`published_at`) still to come is not in `news.json`, so the site shows it only after the next run of the artifacts job after that moment.

Anybody who is signed in may suggest a piece of news at `/vorschlagen/` (title and text): `functions/api` passes it to the Worker of the editor, which makes a submission (a Fassung) of it for the editors, with the person as author; `/ok/` thanks. Settings for local work can be in a file `.env`.

Layout: `lib/news.rb` (loading, addresses, build), `templates/` (ERB: `layout`, `index`, `item`, `atom`, `rss`), `assets/style.css`.
