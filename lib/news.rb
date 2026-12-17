require "cgi"
require "erb"
require "fileutils"
require "json"
require "kramdown"
require "kramdown-parser-gfm"
require "time"

# The news site: a client of news.json (what the CI of the data repository makes from its published news, core/src/news-feed.ts).
# It makes a list, a page for each item, and the feeds (Atom and JSON Feed). Nothing else is read.
module News
  ROOT = File.expand_path("..", __dir__)

  class Config
    attr_reader :news_file, :out_dir, :base_url, :site_name, :noindex

    def initialize(env = ENV)
      @news_file = File.expand_path(env.fetch("NEWS_FILE", File.join(ROOT, "tmp", "news.json")))
      @out_dir   = File.expand_path(env.fetch("OUT_DIR", File.join(ROOT, "_site")))
      @base_url  = env.fetch("BASE_URL", "https://news.schnackenburg.de").sub(%r{/+\z}, "")
      @site_name = env.fetch("SITE_NAME", "Neuigkeiten aus Schnackenburg")
      @noindex   = env["NOINDEX"] == "1" # test deployments: not for search engines, and a grey icon
    end
  end

  Person = Struct.new(:id, :name, :function, keyword_init: true) do
    def to_s = [name, function].compact.join(", ")
  end

  Item = Struct.new(:id, :title, :published_at, :text, :authors, :slug, keyword_init: true) do
    def url = "/#{slug}/"
    def time = Time.iso8601(published_at)
    # The moment as written (Berlin time, as the data have it): the day and the time of day.
    def day = Date.parse(published_at[0, 10])
    def clock = published_at[11, 5]
  end

  TRANSLITERATION = { "ä" => "ae", "ö" => "oe", "ü" => "ue", "ß" => "ss" }.freeze

  # The part of a page address that comes from the title; the end of the id keeps two items with the same title apart.
  def self.slug(title, id)
    words = title.to_s.downcase.gsub(/[äöüß]/, TRANSLITERATION).gsub(/[^a-z0-9]+/, "-").gsub(/\A-|-\z/, "")
    [words[0, 60].to_s.sub(/-\z/, ""), id.to_s[-6, 6]].reject(&:empty?).join("-")
  end

  BARE_URL = %r{(?<!\]\()(?<![<\["'=/\w])https?://[^\s<>"]+}

  # Markdown has no links for bare addresses: they get angle brackets, as GitHub's Markdown makes them links without. Not the ones that already
  # are in a link (`[text](url)`, `<url>`); trailing punctuation and an unpaired closing bracket stay outside.
  def self.autolink(text)
    text.to_s.gsub(BARE_URL) do |url|
      tail = url[/[.,;:!?)\]]+\z/].to_s
      keep = tail.start_with?(")") && url.count("(") >= url.count(")") ? 1 : 0
      cut = tail.length - keep
      url, rest = cut.positive? ? [url[0...-cut], url[-cut..]] : [url, ""]
      "<#{url}>#{rest}"
    end
  end

  MONTHS = %w[Januar Februar März April Mai Juni Juli August September Oktober November Dezember].freeze

  def self.date_de(date) = "#{date.day}. #{MONTHS[date.month - 1]} #{date.year}"

  # The items of news.json, newest first.
  class Feed
    attr_reader :generated, :items

    def self.load(path)
      raise "#{path} does not exist: make it with bin/data (or set NEWS_FILE)" unless File.exist?(path)
      new(JSON.parse(File.read(path)))
    end

    def initialize(json)
      @generated = json["generated"].to_s
      @items = Array(json["items"]).map do |i|
        Item.new(id: i["id"], title: i["title"], published_at: i["published_at"], text: i["text"].to_s,
                 authors: Array(i["authors"]).map { |a| Person.new(id: a["id"], name: a["name"], function: a["function"]) },
                 slug: News.slug(i["title"], i["id"]))
      end.sort_by { |i| -i.time.to_f }
    end

    def updated = items.first&.time || Time.iso8601(generated)
  end

  # Renders what a page needs; `h` escapes, `markdown` turns the text of an item into HTML.
  class Context
    def initialize(config, feed) = (@config, @feed = config, feed)
    attr_reader :config, :feed

    def h(text) = CGI.escapeHTML(text.to_s)
    def markdown(text) = Kramdown::Document.new(News.autolink(text), input: "GFM", hard_wrap: false).to_html.gsub(%r{<a href="(https?://)}, '<a rel="noopener" href="\1')
    def absolute(path) = "#{config.base_url}#{path}"
    def date_de(date) = News.date_de(date)
    def get_binding = binding
  end

  class Builder
    def initialize(config = Config.new) = @config = config

    def call
      feed = Feed.load(@config.news_file)
      @context = Context.new(@config, feed)
      FileUtils.rm_rf(@config.out_dir)
      FileUtils.mkdir_p(@config.out_dir)
      FileUtils.cp_r(File.join(ROOT, "assets", "."), @config.out_dir)
      write("index.html", page("index", "Neuigkeiten", "/", items: feed.items))
      feed.items.each { |item| write("#{item.slug}/index.html", page("item", item.title, item.url, item: item)) }
      write("404.html", page("not_found", "Nicht gefunden", "/404.html"))
      write("atom.xml", render("atom", items: feed.items))
      write("feed.json", JSON.pretty_generate(json_feed(feed)))
      puts "#{feed.items.size} items built into #{@config.out_dir}"
    end

    private

    def render(template, locals = {})
      source = File.read(File.join(ROOT, "templates", "#{template}.erb"))
      binding = @context.get_binding
      locals.each { |name, value| binding.local_variable_set(name, value) }
      ERB.new(source, trim_mode: "-").result(binding)
    end

    def page(template, title, url, locals = {})
      body = render(template, locals)
      render("layout", locals.merge(body: body, page_title: title, page_url: url))
    end

    def write(path, content)
      target = File.join(@config.out_dir, path)
      FileUtils.mkdir_p(File.dirname(target))
      File.write(target, content)
    end

    def json_feed(feed)
      {
        version: "https://jsonfeed.org/version/1.1",
        title: @config.site_name,
        home_page_url: "#{@config.base_url}/",
        feed_url: "#{@config.base_url}/feed.json",
        language: "de",
        items: feed.items.map do |i|
          { id: i.id, url: "#{@config.base_url}#{i.url}", title: i.title, content_html: @context.markdown(i.text),
            date_published: i.published_at, authors: i.authors.map { |a| { name: a.to_s } } }
        end
      }
    end
  end
end
