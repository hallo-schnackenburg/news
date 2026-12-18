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

  def test_build_writes_list_pages_and_feeds
    Dir.mktmpdir do |dir|
      source = File.join(dir, "news.json")
      File.write(source, JSON.generate(JSON_FEED))
      out = File.join(dir, "_site")
      News::Builder.new(News::Config.new("NEWS_FILE" => source, "OUT_DIR" => out, "BASE_URL" => "https://example.test/")).call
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
      News::Builder.new(News::Config.new("NEWS_FILE" => source, "OUT_DIR" => out)).call
      assert_includes File.read(File.join(out, "index.html")), "&lt;b&gt;x&lt;/b&gt; &amp; y"
    end
  end
  def test_favicon_is_green_and_grey_for_test_deployments
    Dir.mktmpdir do |dir|
      source = File.join(dir, "news.json")
      File.write(source, JSON.generate(JSON_FEED))
      { nil => "news.svg", "1" => "news-dev.svg" }.each do |flag, icon|
        out = File.join(dir, "_site-#{flag || 0}")
        News::Builder.new(News::Config.new("NEWS_FILE" => source, "OUT_DIR" => out, "NOINDEX" => flag)).call
        index = File.read(File.join(out, "index.html"))
        assert_includes index, %(href="/shared/icons/#{icon}")
        assert_equal !flag.nil?, index.include?('name="robots" content="noindex, nofollow"')
      end
      %w[news.svg news.png news-dev.svg news-dev.png].each { |f| assert File.exist?(File.join(News::ROOT, "assets", "shared", "icons", f)), f }
    end
  end

end
