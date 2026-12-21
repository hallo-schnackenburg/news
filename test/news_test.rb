require "minitest/autorun"
require "tmpdir"
require_relative "../lib/news"

class NewsTest < Minitest::Test
  JSON_FEED = {
    "version" => 1, "generated" => "2026-12-09T21:00:00.000Z",
    "items" => [
      { "id" => "01m9dxygk3qpmrrk22wpvjzhs7", "title" => "Am Montag wird das Wasser abgestellt", "published_at" => "2026-12-09T16:00:00+01:00",
        "text" => "Die Leitung wird *repariert*.", "authors" => [{ "id" => "p", "name" => "Christian Järnecke", "function" => "Samtgemeindebürgermeister" }], "mentions" => [] },
      { "id" => "01m9dm7h0jveyte6qbchn420c9", "title" => "Neuer Termin: Frühjahrsputz", "published_at" => "2026-12-09T20:24:00+01:00",
        "text" => "Am 3. April.", "authors" => [], "mentions" => [] }
    ]
  }.freeze

  def test_slug_is_made_from_the_title_and_the_end_of_the_id
    assert_equal "neuer-termin-fruehjahrsputz-n420c9", News.slug("Neuer Termin: Frühjahrsputz", "01m9dm7h0jveyte6qbchn420c9")
    assert_equal "1234ab", News.slug("!!!", "xx1234ab")
  end

  def test_bare_addresses_become_links_but_links_stay
    assert_equal "Hier: <https://www.ejz.de/a-b.html>.", News.autolink("Hier: https://www.ejz.de/a-b.html.")
    assert_equal "(<https://x.de/a>)", News.autolink("(https://x.de/a)")
    assert_equal "<https://x.de/a_(b)>", News.autolink("https://x.de/a_(b)")
    assert_equal "[Text](https://x.de) und <https://y.de>", News.autolink("[Text](https://x.de) und <https://y.de>")
    assert_equal "[https://x.de](https://x.de)", News.autolink("[https://x.de](https://x.de)")
  end

  def test_items_are_newest_first
    feed = News::Feed.new(JSON_FEED)
    assert_equal ["Neuer Termin: Frühjahrsputz", "Am Montag wird das Wasser abgestellt"], feed.items.map(&:title)
  end

  def test_author_reads_with_the_function
    assert_equal "Christian Järnecke, Samtgemeindebürgermeister", News::Feed.new(JSON_FEED).items.last.authors.first.to_s
  end

  def test_build_writes_the_form_to_suggest_news_and_the_page_that_thanks
    Dir.mktmpdir do |dir|
      source = File.join(dir, "news.json")
      File.write(source, JSON.generate(JSON_FEED))
      out = File.join(dir, "_site")
      News::Builder.new(News::Config.new("OUT_DIR" => out, "ID_BASE_URL" => "https://id.example.test/"), feed: News::Feed.new(JSON.parse(File.read(source)))).call
      form = File.read(File.join(out, "vorschlagen", "index.html"))
      assert_includes form, "<h1>Neuigkeit vorschlagen</h1>"
      assert_includes form, 'data-id="https://id.example.test"'
      assert_includes form, 'name="title"'
      assert_includes form, 'name="text"'
      assert_includes form, '<script src="/suggest.js" defer></script>'
      assert_includes File.read(File.join(out, "index.html")), 'href="/vorschlagen/"'
      ok = File.read(File.join(out, "ok", "index.html"))
      assert_includes ok, "data-flash-title"
      assert_includes ok, '<meta name="robots" content="noindex, nofollow">'
      assert_includes ok, '<script src="/ok.js" defer></script>'
      assert File.exist?(File.join(out, "suggest.js"))
    end
  end

  def test_build_writes_list_pages_and_feeds
    Dir.mktmpdir do |dir|
      source = File.join(dir, "news.json")
      File.write(source, JSON.generate(JSON_FEED))
      out = File.join(dir, "_site")
      News::Builder.new(News::Config.new("OUT_DIR" => out, "BASE_URL" => "https://example.test/"), feed: News::Feed.new(JSON.parse(File.read(source)))).call
      index = File.read(File.join(out, "index.html"))
      assert_includes index, "Am Montag wird das Wasser abgestellt"
      assert_includes index, "9. Dezember 2026, 16:00 Uhr"
      assert_includes index, "Christian Järnecke, Samtgemeindebürgermeister"
      assert_operator index.index("Frühjahrsputz"), :<, index.index("Wasser")
      slug = News::Feed.new(JSON_FEED).items.first.slug
      assert File.exist?(File.join(out, slug, "index.html"))
      atom = File.read(File.join(out, "atom.xml"))
      assert_includes atom, "<id>tag:schnackenburg.de,2026:news:01m9dm7h0jveyte6qbchn420c9</id>"
      assert_includes atom, "https://example.test/#{slug}/"
      rss = File.read(File.join(out, "rss.xml"))
      assert_includes rss, "<rss version=\"2.0\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\">"
      assert_includes rss, "<guid isPermaLink=\"false\">tag:schnackenburg.de,2026:news:01m9dm7h0jveyte6qbchn420c9</guid>"
      assert_includes index, "<h1>Neuigkeiten</h1>"
      assert_includes index, 'href="/rss.xml"'
      refute File.exist?(File.join(out, "feed.json"))
      assert_includes index, "Stand 09.12.2026"
      assert_includes index, 'href="/atom.xml">Abonnieren'
    end
  end

  def test_escapes_what_a_title_holds
    json = JSON_FEED.merge("items" => [JSON_FEED["items"].first.merge("title" => "<b>x</b> & y")])
    Dir.mktmpdir do |dir|
      source = File.join(dir, "news.json")
      File.write(source, JSON.generate(json))
      out = File.join(dir, "_site")
      News::Builder.new(News::Config.new("OUT_DIR" => out), feed: News::Feed.new(JSON.parse(File.read(source)))).call
      assert_includes File.read(File.join(out, "index.html")), "&lt;b&gt;x&lt;/b&gt; &amp; y"
    end
  end
  def test_favicon_has_the_colour_of_the_environment
    Dir.mktmpdir do |dir|
      source = File.join(dir, "news.json")
      File.write(source, JSON.generate(JSON_FEED))
      { nil => "news-local.svg", "dev" => "news-dev.svg", "production" => "news.svg" }.each do |environment, icon|
        out = File.join(dir, "_site-#{environment}")
        News::Builder.new(News::Config.new("OUT_DIR" => out, "NOINDEX" => ("1" if environment == "dev"), **{ "ENVIRONMENT" => environment }.compact), feed: News::Feed.new(JSON.parse(File.read(source)))).call
        index = File.read(File.join(out, "index.html"))
        assert_includes index, %(href="/shared/icons/#{icon}")
        assert_equal environment == "dev", index.include?('name="robots" content="noindex, nofollow"')
      end
      %w[news news-local news-dev news-test].flat_map { |i| ["#{i}.svg", "#{i}.png"] }.each { |f| assert File.exist?(File.join(News::ROOT, "assets", "shared", "icons", f)), f }
    end
  end


  EVENT = {
    "id" => "e1", "title" => "Frühjahrsputz", "start" => "2027-04-03T10:00", "note" => "Handschuhe mitbringen",
    "places" => [{ "id" => "pl", "name" => "Marktplatz", "address" => "Am Markt, 29493 Schnackenburg", "location" => { "lat" => 53.0370404, "lon" => 11.5670553 } }],
    "organizers" => [{ "id" => "o", "name" => "Stadt Schnackenburg" }], "links" => [{ "label" => "Mehr", "url" => "https://example.test/mehr" }],
    "parts" => [{ "title" => "Treffpunkt", "start" => "2027-04-03T10:00" }]
  }.freeze

  def build_events(event, env = {})
    item = JSON_FEED["items"].last.merge("events" => [event])
    result = nil
    Dir.mktmpdir do |dir|
      source = File.join(dir, "news.json")
      File.write(source, JSON.generate(JSON_FEED.merge("items" => [item])))
      out = File.join(dir, "_site")
      capture_io { News::Builder.new(News::Config.new({ "OUT_DIR" => out }.merge(env)), feed: News::Feed.new(JSON.parse(File.read(source)))).call }
      result = { "index" => File.read(File.join(out, "index.html")), "item" => File.read(Dir[File.join(out, "neuer-termin-*", "index.html")].first),
                 "tiles" => Dir[File.join(out, "karten", "**", "*.png")].size }
    end
    result
  end

  def test_item_shows_the_events_it_is_about_like_the_calendar
    Dir.mktmpdir do |cache|
      x, y = News::Map.position(53.0370404, 11.5670553)
      (x.floor - 2..x.floor + 2).each { |tx| (y.floor - 1..y.floor + 1).each { |ty| FileUtils.mkdir_p(File.join(cache, "16", tx.to_s)); File.write(File.join(cache, "16", tx.to_s, "#{ty}.png"), "png") } }
      pages = build_events(EVENT, "TILES_DIR" => cache, "FETCH_TILES" => "0")
      %w[index item].each do |name|
        page = pages[name]
        assert_includes page, "Samstag, 3. April · 10:00 Uhr"
        assert_includes page, "<dt>Veranstalter</dt><dd>Stadt Schnackenburg</dd>"
        assert_includes page, "<dt>Ort</dt><dd>Marktplatz, Am Markt, 29493 Schnackenburg</dd>"
        assert_includes page, "<dt>Hinweis</dt><dd>Handschuhe mitbringen</dd>"
        assert_includes page, "mlat=53.0370404"
        assert_equal 15, page.scan(%r{<img src="/karten/16/}).size
        assert_includes page, "Treffpunkt"
        assert_includes page, '<a href="https://example.test/mehr">Mehr</a>'
        refute_includes page, "<h3>" # the title of the item names the event
      end
      assert_equal 15, pages["tiles"]
    end
  end

  def test_no_map_without_tiles_and_no_box_without_events
    pages = build_events(EVENT, "TILES_DIR" => Dir.mktmpdir, "FETCH_TILES" => "0")
    refute_includes pages["item"], "map-box"
    assert_includes pages["item"], "Samstag, 3. April"
    Dir.mktmpdir do |dir|
      source = File.join(dir, "news.json")
      File.write(source, JSON.generate(JSON_FEED))
      News::Builder.new(News::Config.new("OUT_DIR" => File.join(dir, "_site")), feed: News::Feed.new(JSON.parse(File.read(source)))).call
      refute_includes File.read(File.join(dir, "_site", "index.html")), 'class="event"'
    end
  end

  def test_build_stamp_only_where_the_site_is_not_for_search_engines
    Dir.mktmpdir do |dir|
      source = File.join(dir, "news.json")
      File.write(source, JSON.generate(JSON_FEED))
      { nil => false, "1" => true }.each do |flag, shown|
        out = File.join(dir, "_site-#{flag || 0}")
        capture_io { News::Builder.new(News::Config.new({ "OUT_DIR" => out }.merge(flag ? { "NOINDEX" => flag } : {})), feed: News::Feed.new(JSON.parse(File.read(source)))).call }
        %w[index.html neuer-termin-fruehjahrsputz-n420c9/index.html].each do |file|
          page = File.read(File.join(out, file))
          assert_equal shown, page.include?("build-toggle"), file
          assert_match(/Gebaut am \d\d\.\d\d\.\d{4}, \d\d:\d\d · Code \S+ · Daten unbekannt/, page) if shown
        end
      end
    end
  end

  # A database as editor/core/scripts/sqlite-write.ts makes it, with the columns the site reads.
  def make_database(dir, entries: [], texts: {}, refs: [], dates: [])
    require "sqlite3"
    path = File.join(dir, "entries.sqlite")
    db = SQLite3::Database.new(path)
    db.execute("PRAGMA user_version = 2")
    db.execute_batch(<<~SQL)
      CREATE TABLE entries (id TEXT PRIMARY KEY, type TEXT NOT NULL, title TEXT NOT NULL, kind TEXT, data TEXT NOT NULL);
      CREATE TABLE texts (entry TEXT NOT NULL, role TEXT NOT NULL, markdown TEXT NOT NULL);
      CREATE TABLE refs (from_id TEXT NOT NULL, field TEXT NOT NULL, to_id TEXT NOT NULL, position INTEGER NOT NULL, function TEXT);
      CREATE TABLE dates (entry TEXT NOT NULL, title TEXT NOT NULL, start TEXT NOT NULL, "end" TEXT, note TEXT, data TEXT NOT NULL);
      CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
      INSERT INTO meta VALUES ('generated', '2026-12-09T21:00:00.000Z');
    SQL
    entries.each { |id, type, title, kind, data| db.execute("INSERT INTO entries VALUES (?, ?, ?, ?, ?)", [id, type, title, kind, JSON.generate(data)]) }
    texts.each { |id, markdown| db.execute("INSERT INTO texts VALUES (?, 'body', ?)", [id, markdown]) }
    refs.each { |from, field, to, function| db.execute("INSERT INTO refs VALUES (?, ?, ?, 0, ?)", [from, field, to, function]) }
    dates.each { |entry, start, finish| db.execute("INSERT INTO dates VALUES (?, 'Fest', ?, ?, NULL, ?)", [entry, start, finish, JSON.generate("id" => entry, "title" => "Fest", "start" => start, "end" => finish)]) }
    db.close
    path
  end

  def test_the_feed_is_made_from_the_published_news_of_the_database
    Dir.mktmpdir do |dir|
      path = make_database(dir,
        entries: [
          ["01p1aaaaaaaaaaaaaaaaaaaaaa", "entity", "Christian Järnecke", nil, { "type" => "person" }],
          ["01n1aaaaaaaaaaaaaaaaaaaaaa", "content", "Am Montag wird das Wasser abgestellt", "news", { "published_at" => "2026-12-09T16:00:00+01:00", "authors" => ["01p1aaaaaaaaaaaaaaaaaaaaaa"] }],
          ["01n2aaaaaaaaaaaaaaaaaaaaaa", "content", "Noch nicht", "news", { "published_at" => "2999-01-01T10:00:00+01:00" }],
          ["01n3aaaaaaaaaaaaaaaaaaaaaa", "content", "Kein Zeitpunkt", "news", {}],
          ["01n4aaaaaaaaaaaaaaaaaaaaaa", "content", "Eine Seite", "page", { "published_at" => "2026-12-01T10:00:00+01:00" }]
        ],
        texts: { "01n1aaaaaaaaaaaaaaaaaaaaaa" => "Die Leitung wird *repariert*.\n" },
        refs: [["01n1aaaaaaaaaaaaaaaaaaaaaa", "authors", "01p1aaaaaaaaaaaaaaaaaaaaaa", "Samtgemeindebürgermeister"]])
      feed = News::Feed.from_database(path, now: Time.utc(2026, 12, 19))
      assert_equal ["Am Montag wird das Wasser abgestellt"], feed.items.map(&:title)
      assert_equal "Die Leitung wird *repariert*.", feed.items.first.text
      assert_equal "Christian Järnecke, Samtgemeindebürgermeister", feed.items.first.authors.first.to_s
      assert_equal "2026-12-09T21:00:00.000Z", feed.generated
    end
  end

  def test_an_item_shows_the_next_date_of_the_events_it_is_about
    fest = "01e1aaaaaaaaaaaaaaaaaaaaaa"
    Dir.mktmpdir do |dir|
      path = make_database(dir,
        entries: [["01n1aaaaaaaaaaaaaaaaaaaaaa", "content", "Frühjahrsputz", "news", { "published_at" => "2026-12-09T16:00:00+01:00", "about" => [fest] }]],
        dates: [[fest, "2026-04-03T10:00", nil], [fest, "2027-04-03T10:00", nil], [fest, "2028-04-03T10:00", nil]])
      assert_equal ["2027-04-03T10:00"], News::Feed.from_database(path, now: Time.utc(2026, 12, 19)).items.first.events.map(&:start)
      assert_equal ["2028-04-03T10:00"], News::Feed.from_database(path, now: Time.utc(2029, 1, 1)).items.first.events.map(&:start)
    end
  end

  def test_a_database_without_news_gives_a_site_without_news
    Dir.mktmpdir do |dir|
      path = make_database(dir)
      out = File.join(dir, "_site")
      capture_io { News::Builder.new(News::Config.new("DATABASE_FILE" => path, "OUT_DIR" => out)).call }
      assert_includes File.read(File.join(out, "index.html")), "Keine Neuigkeiten."
      assert File.exist?(File.join(out, "atom.xml"))
      assert File.exist?(File.join(out, "rss.xml"))
    end
  end

  def test_a_missing_database_is_an_error
    error = assert_raises(RuntimeError) { News::Feed.from_database("/nonexistent/entries.sqlite") }
    assert_includes error.message, "does not exist"
  end

  def test_a_database_of_another_version_is_an_error
    Dir.mktmpdir do |dir|
      path = make_database(dir)
      SQLite3::Database.new(path) { |db| db.execute("PRAGMA user_version = 1") }
      error = assert_raises(RuntimeError) { News::Feed.from_database(path) }
      assert_includes error.message, "has version 1"
    end
  end
  def test_page_views_are_counted_only_with_a_valid_token
    Dir.mktmpdir do |dir|
      { "0123456789abcdef0123456789abcdef" => true, nil => false, "x\"><script>" => false }.each_with_index do |(token, counted), i|
        out = File.join(dir, "_site-#{i}")
        capture_io { News::Builder.new(News::Config.new("OUT_DIR" => out, "WEB_ANALYTICS_TOKEN" => token), feed: News::Feed.new(JSON.parse(JSON.generate(JSON_FEED)))).call }
        index = File.read(File.join(out, "index.html"))
        assert_equal counted, index.include?(%(src="https://static.cloudflareinsights.com/beacon.min.js" data-cf-beacon='{"token": "0123456789abcdef0123456789abcdef"}')), token.inspect
        refute_includes index, "cloudflareinsights" unless counted
      end
    end
  end
end
