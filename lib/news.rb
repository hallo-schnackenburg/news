require "cgi"
require "erb"
require "fileutils"
require "json"
require "kramdown"
require "kramdown-parser-gfm"
require "shellwords"
require "time"
require_relative "database"
require_relative "map"

# The news site: a client of the database of a data repository (entries.sqlite, see database.rb): it decides itself which of the entries it shows.
# It makes a list, a page for each item, and the feeds (Atom and RSS). Nothing else is read.
module News
  ROOT = File.expand_path("..", __dir__)

  # Settings for local work from a file `.env` (NAME=value per line); what the environment has already wins.
  def self.load_env_file(path = File.join(ROOT, ".env"))
    return unless File.file?(path)
    File.readlines(path, chomp: true).each do |line|
      name, value = line.strip.sub(/\Aexport\s+/, "").split("=", 2)
      next if name.nil? || name.start_with?("#") || value.nil?
      ENV[name] ||= value.strip.sub(/\A(["'])(.*)\1\z/, '\2')
    end
  end

  class Config
    attr_reader :database_file, :out_dir, :base_url, :id_base_url, :site_name, :noindex, :icon, :analytics_token, :tiles_dir, :fetch_tiles

    def initialize(env = ENV)
      @database_file = File.expand_path(env.fetch("DATABASE_FILE", File.join(ROOT, "tmp", "entries.sqlite")))
      @out_dir   = File.expand_path(env.fetch("OUT_DIR", File.join(ROOT, "_site")))
      @base_url  = env.fetch("BASE_URL", "https://news.schnackenburg.de").sub(%r{/+\z}, "")
      @id_base_url = env.fetch("ID_BASE_URL", "https://id.schnackenburg.de").chomp("/") # the sign-in service (the form to suggest news asks it who is there)
      @site_name = env.fetch("SITE_NAME", "Schnackenburg Neuigkeiten")
      @tiles_dir = File.expand_path(env.fetch("TILES_DIR", File.join(ROOT, "tmp", "tiles")))
      @fetch_tiles = env["FETCH_TILES"] != "0" # 0: only the tiles in the cache (tests, offline)
      @noindex   = env["NOINDEX"] == "1" # test deployments: not for search engines
      # Where the site runs: production, dev or test (the build workflow says it); nothing said is the own machine. It has its own colour of icon.
      environment = env.fetch("ENVIRONMENT", "local")
      abort "ENVIRONMENT is #{environment}, but must be local, dev, staging, test or production." unless %w[local dev staging test production].include?(environment)
      @icon = environment == "production" ? "news" : "news-#{environment}"
      @analytics_token = env["WEB_ANALYTICS_TOKEN"].to_s[/\A\h{32}\z/] # Cloudflare Web Analytics (no cookies); none: nothing is counted
    end
  end

  Person = Struct.new(:id, :name, :function, keyword_init: true) do
    def to_s = [name, function].compact.join(", ")
  end

  Part  = Struct.new(:title, :start, :end, keyword_init: true)
  # An event the item is about, as the calendar has it (the next date of it).
  Event = Struct.new(:id, :title, :start, :end, :note, :places, :organizers, :links, :parts, keyword_init: true)

  Item = Struct.new(:id, :title, :published_at, :text, :authors, :events, :slug, keyword_init: true) do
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
  WEEKDAYS = %w[Sonntag Montag Dienstag Mittwoch Donnerstag Freitag Samstag].freeze

  # The places of an event as one line, each with its address when it has one.
  def self.place_text(places) = places.map { |p| [p["name"], p["address"]].compact.join(", ") }.join("; ")

  # "Freitag, 17. Juli", "Freitag, 17. – Sonntag, 19. Juli", "Donnerstag, 30. Juli – Sonntag, 2. August".
  def self.days_text(event)
    first = Date.parse(event.start[0, 10])
    last = Date.parse((event.end || event.start)[0, 10])
    short = ->(d) { "#{WEEKDAYS[d.wday]}, #{d.day}." }
    return "#{short.(first)} #{MONTHS[first.month - 1]}" if first == last
    return "#{short.(first)} – #{short.(last)} #{MONTHS[last.month - 1]}" if first.month == last.month && first.year == last.year
    "#{short.(first)} #{MONTHS[first.month - 1]} – #{short.(last)} #{MONTHS[last.month - 1]}"
  end

  # "16:00 Uhr", "16:00–18:00 Uhr", or nothing (nil) for a date without a time.
  def self.time_text(start, finish = nil)
    from = start.length > 10 ? start[11, 5] : nil
    return unless from
    to = finish && finish[0, 10] == start[0, 10] && finish.length > 10 ? finish[11, 5] : nil
    "#{from}#{"–#{to}" if to} Uhr"
  end

  # The day of a moment in Berlin, whatever time zone the machine has.
  def self.berlin_day(time)
    zone = ENV["TZ"]
    ENV["TZ"] = "Europe/Berlin"
    time.localtime.to_date
  ensure
    zone ? ENV["TZ"] = zone : ENV.delete("TZ")
  end

  def self.date_de(date) = "#{date.day}. #{MONTHS[date.month - 1]} #{date.year}"

  # The published news, newest first.
  class Feed
    attr_reader :generated, :items

    # The news of the database at `now`.
    def self.from_database(path, now: Time.now) = new(Database.new(path).feed_data(now: now))

    def initialize(json)
      @generated = json["generated"].to_s
      @items = Array(json["items"]).map do |i|
        Item.new(id: i["id"], title: i["title"], published_at: i["published_at"], text: i["text"].to_s,
                 authors: Array(i["authors"]).map { |a| Person.new(id: a["id"], name: a["name"], function: a["function"]) },
                 events: Array(i["events"]).map { |e| event(e) }, slug: News.slug(i["title"], i["id"]))
      end.sort_by { |i| -i.time.to_f }
    end

    def event(e)
      Event.new(id: e["id"], title: e["title"], start: e["start"], end: e["end"], note: e["note"], places: Array(e["places"]), organizers: Array(e["organizers"]),
                links: Array(e["links"]), parts: Array(e["parts"]).map { |p| Part.new(title: p["title"], start: p["start"], end: p["end"]) })
    end

    def updated = items.first&.time || Time.iso8601(generated)

    # The day the data were made (shown as "Stand").
    def made_on = News.berlin_day(Time.iso8601(generated))
  end

  # Renders what a page needs; `h` escapes, `markdown` turns the text of an item into HTML.
  class Context
    def initialize(config, feed) = (@config, @feed = config, feed)
    attr_reader :config, :feed

    def h(text) = CGI.escapeHTML(text.to_s)
    def markdown(text) = Kramdown::Document.new(News.autolink(text), input: "GFM", hard_wrap: false).to_html.gsub(%r{<a href="(https?://)}, '<a rel="noopener" href="\1')
    def absolute(path) = "#{config.base_url}#{path}"

    # The note under every page: when it was built, from which code and which data (as far as git knows them).
    def build_stamp
      @@build_stamp ||= begin
        commit = ->(dir) { `git -C #{dir.to_s.shellescape} rev-parse --short=7 HEAD 2>/dev/null`.strip.then { |c| c.empty? ? nil : c } }
        ENV["TZ"] ||= "Europe/Berlin"
        ["Gebaut am #{Time.now.strftime("%d.%m.%Y, %H:%M")}", "Code #{commit.(ROOT) || "unbekannt"}", "Daten #{ENV["DATA_COMMIT"] || "unbekannt"}"].join(" · ")
      end
    end
    def date_de(date) = News.date_de(date)
    def place_text(places) = News.place_text(places)
    def weekday(date) = WEEKDAYS[date.wday]
    def when_text(event) = [News.days_text(event), News.time_text(event.start, event.end)].compact.join(" · ")

    # The map of the first place of an event that has coordinates, or nil. Tiles are laid into the site while it is built.
    def map(event)
      @maps ||= News::Map.new(cache: config.tiles_dir, out_dir: config.out_dir, fetch: config.fetch_tiles)
      place = event.places.find { |p| p["location"] }
      result = place && @maps.for(place["location"])
      [place, result] if result
    end

    # What a page shows of the events an item is about (templates/events.erb).
    def events_html(item)
      return "" if item.events.empty?
      binding = get_binding
      binding.local_variable_set(:item, item)
      ERB.new(File.read(File.join(ROOT, "templates", "events.erb")), trim_mode: "-").result(binding)
    end
    def stand = feed.generated.empty? ? nil : feed.made_on.strftime("%d.%m.%Y")
    def get_binding = binding
  end

  class Builder
    # `feed`: the news to build the site from, instead of those of the database of the configuration.
    def initialize(config = Config.new, feed: nil) = (@config, @feed = config, feed)

    def call
      feed = @feed || Feed.from_database(@config.database_file)
      @context = Context.new(@config, feed)
      FileUtils.rm_rf(@config.out_dir)
      FileUtils.mkdir_p(@config.out_dir)
      FileUtils.cp_r(File.join(ROOT, "assets", "."), @config.out_dir)
      write("index.html", page("index", "Neuigkeiten", "/", items: feed.items))
      feed.items.each { |item| write("#{item.slug}/index.html", page("item", item.title, item.url, item: item)) }
      write("vorschlagen/index.html", page("suggest", "Neuigkeit vorschlagen", "/vorschlagen/"))
      write("ok/index.html", page("ok", "Vielen Dank", "/ok/"))
      write("404.html", page("not_found", "Nicht gefunden", "/404.html"))
      write("atom.xml", render("atom", items: feed.items))
      write("rss.xml", render("rss", items: feed.items))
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
  end
end
